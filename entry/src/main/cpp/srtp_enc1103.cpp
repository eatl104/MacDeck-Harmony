#include "srtp_enc1103.h"

#include <algorithm>
#include <cstring>

namespace macshare {

namespace {
constexpr size_t kMacLen = 20;
constexpr size_t kBlock = 16;
constexpr uint32_t kDecryptCounterWindow = 6;
constexpr int kMaxConsecutiveMacFailures = 8;

inline uint16_t read_be16(const uint8_t* p) {
    return static_cast<uint16_t>((static_cast<uint16_t>(p[0]) << 8) | p[1]);
}
inline uint32_t read_be32(const uint8_t* p) {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
           static_cast<uint32_t>(p[3]);
}
inline void write_be16(uint8_t* p, uint16_t v) {
    p[0] = static_cast<uint8_t>((v >> 8) & 0xFF);
    p[1] = static_cast<uint8_t>(v & 0xFF);
}
inline void write_be32(uint8_t* p, uint32_t v) {
    p[0] = static_cast<uint8_t>((v >> 24) & 0xFF);
    p[1] = static_cast<uint8_t>((v >> 16) & 0xFF);
    p[2] = static_cast<uint8_t>((v >> 8) & 0xFF);
    p[3] = static_cast<uint8_t>(v & 0xFF);
}

// RFC 3711 §4.3.1 AES-CM KDF
void srtp_kdf(const uint8_t master_key[32], const uint8_t master_salt[14],
              uint8_t label, uint8_t* out, size_t out_len) {
    AesKey ak;
    ak.init(master_key, 32);
    uint8_t iv0[16]{};
    for (int i = 0; i < 14; ++i) iv0[i] = master_salt[i];
    iv0[7] ^= label;

    size_t produced = 0;
    uint32_t counter = 0;
    while (produced < out_len) {
        uint8_t blk[16];
        std::memcpy(blk, iv0, 16);
        uint32_t c = counter;
        for (int i = 15; i >= 0 && c > 0; --i) {
            c += blk[i];
            blk[i] = static_cast<uint8_t>(c & 0xFF);
            c >>= 8;
        }
        uint8_t enc[16];
        ak.encrypt_block(blk, enc);
        size_t take = std::min<size_t>(16, out_len - produced);
        std::memcpy(out + produced, enc, take);
        produced += take;
        ++counter;
    }
}

bool ct_equal(const uint8_t* a, const uint8_t* b, size_t n) {
    uint8_t diff = 0;
    for (size_t i = 0; i < n; ++i) diff |= (a[i] ^ b[i]);
    return diff == 0;
}
} // namespace

// ===================== Enc1103Cipher =====================
bool Enc1103Cipher::init(const uint8_t blob36[36], const uint8_t ecb_key[16]) {
    uint8_t cbc_key[16];
    uint8_t cbc_iv[16];
    if (!aes_ecb_decrypt(ecb_key, 16, blob36 + 4, 16, cbc_key)) return false;
    if (!aes_ecb_decrypt(ecb_key, 16, blob36 + 20, 16, cbc_iv)) return false;
    if (!enc_key_.init(cbc_key, 16)) return false;
    if (!dec_key_.init(cbc_key, 16)) return false;
    std::memcpy(enc_iv_, cbc_iv, 16);
    std::memcpy(dec_iv_, cbc_iv, 16);
    tx_counter_ = 0;
    rx_counter_ = 0;
    consecutive_mac_failures_ = 0;
    rx_buf_.clear();
    initialized_ = true;
    return true;
}

std::vector<uint8_t> Enc1103Cipher::encrypt_message(const uint8_t* msg, size_t len) {
    // Plaintext layout: [u16 BE len][msg][zero pad][20B SHA1(u32_be(counter) || prefix)]
    size_t body_plus_mac = 2 + len + kMacLen;
    size_t rem = body_plus_mac % kBlock;
    size_t pad = (rem == 0) ? 0 : (kBlock - rem);
    size_t total_pt = body_plus_mac + pad;

    std::vector<uint8_t> pt(total_pt, 0);
    write_be16(pt.data(), static_cast<uint16_t>(len));
    if (len > 0) std::memcpy(pt.data() + 2, msg, len);

    size_t prefix_len = 2 + len + pad;
    std::vector<uint8_t> hash_in(4 + prefix_len);
    write_be32(hash_in.data(), tx_counter_);
    std::memcpy(hash_in.data() + 4, pt.data(), prefix_len);
    sha1(hash_in.data(), hash_in.size(), pt.data() + prefix_len);

    std::vector<uint8_t> frame(2 + total_pt);
    write_be16(frame.data(), static_cast<uint16_t>(total_pt));
    aes_cbc_encrypt_stream(enc_key_, enc_iv_, pt.data(), total_pt, frame.data() + 2);
    ++tx_counter_;
    return frame;
}

bool Enc1103Cipher::feed_ciphertext(const uint8_t* data, size_t len,
                                    std::vector<std::vector<uint8_t>>& out_messages) {
    if (!initialized_) return false;
    rx_buf_.insert(rx_buf_.end(), data, data + len);

    while (rx_buf_.size() >= 2) {
        uint16_t ct_len = read_be16(rx_buf_.data());
        if (ct_len < 32 || (ct_len % kBlock) != 0) {
            return false;
        }
        if (rx_buf_.size() < static_cast<size_t>(2 + ct_len)) {
            break;
        }

        std::vector<uint8_t> pt(ct_len);
        aes_cbc_decrypt_stream(dec_key_, dec_iv_, rx_buf_.data() + 2, ct_len, pt.data());
        rx_buf_.erase(rx_buf_.begin(), rx_buf_.begin() + 2 + ct_len);

        size_t prefix_len = ct_len - kMacLen;
        const uint8_t* wire_mac = pt.data() + prefix_len;

        bool mac_ok = false;
        std::vector<uint8_t> hash_in(4 + prefix_len);
        std::memcpy(hash_in.data() + 4, pt.data(), prefix_len);
        uint8_t calc[20];
        for (uint32_t delta = 0; delta <= kDecryptCounterWindow; ++delta) {
            write_be32(hash_in.data(), rx_counter_ + delta);
            sha1(hash_in.data(), hash_in.size(), calc);
            if (ct_equal(calc, wire_mac, kMacLen)) {
                rx_counter_ += delta + 1;
                mac_ok = true;
                break;
            }
        }

        if (!mac_ok) {
            ++consecutive_mac_failures_;
            if (consecutive_mac_failures_ >= kMaxConsecutiveMacFailures) {
                return false;
            }
            continue;
        }
        consecutive_mac_failures_ = 0;

        uint16_t msg_len = read_be16(pt.data());
        if (static_cast<size_t>(2 + msg_len) > prefix_len) {
            return false;
        }
        out_messages.emplace_back(pt.begin() + 2, pt.begin() + 2 + msg_len);
    }
    return true;
}

// ===================== SrtpDecryptor =====================
bool SrtpDecryptor::init(const uint8_t blob46[46]) {
    const uint8_t* master_key = blob46;
    const uint8_t* master_salt = blob46 + 32;

    uint8_t sess_key[32];
    srtp_kdf(master_key, master_salt, 0, sess_key, 32);
    srtp_kdf(master_key, master_salt, 1, auth_key_, 20);
    srtp_kdf(master_key, master_salt, 2, session_salt_, 14);

    if (!cipher_key_.init(sess_key, 32)) return false;
    states_.clear();
    auth_in_buf_.reserve(2048);
    ok_packets_ = 0;
    bad_packets_ = 0;
    initialized_ = true;
    return true;
}

bool SrtpDecryptor::decrypt(const uint8_t* pkt, size_t len, DecryptedRtp& out) {
    if (!initialized_ || len < 12 + kAuthTagLen) {
        ++bad_packets_;
        return false;
    }

    size_t body_len = len - kAuthTagLen;
    uint16_t seq = read_be16(pkt + 2);
    uint32_t ssrc = read_be32(pkt + 8);

    auto it = states_.find(ssrc);
    uint32_t cur_roc = (it != states_.end() && it->second.initialized) ? it->second.roc : 0;
    uint32_t roc_guess = 0;
    if (it != states_.end() && it->second.initialized) {
        int32_t diff = static_cast<int32_t>(seq) - static_cast<int32_t>(it->second.max_seq);
        if (diff > 0x7FFF) {
            roc_guess = (cur_roc > 0) ? (cur_roc - 1) : 0;
        } else if (diff < -0x7FFF) {
            roc_guess = cur_roc + 1;
        } else {
            roc_guess = cur_roc;
        }
    }

    uint32_t candidates[4] = {
        roc_guess,
        cur_roc,
        roc_guess + 1,
        (roc_guess > 0) ? (roc_guess - 1) : 0
    };

    for (int i = 0; i < 4; ++i) {
        bool dup = false;
        for (int j = 0; j < i; ++j) {
            if (candidates[j] == candidates[i]) { dup = true; break; }
        }
        if (dup) continue;
        if (try_decrypt(pkt, body_len, seq, ssrc, candidates[i], out)) {
            auto& st = states_[ssrc];
            if (!st.initialized) {
                st.roc = candidates[i];
                st.max_seq = seq;
                st.initialized = true;
            } else if (candidates[i] > st.roc) {
                st.roc = candidates[i];
                st.max_seq = seq;
            } else if (candidates[i] == st.roc && seq > st.max_seq) {
                st.max_seq = seq;
            }
            ++ok_packets_;
            return true;
        }
    }

    ++bad_packets_;
    return false;
}

bool SrtpDecryptor::try_decrypt(const uint8_t* pkt, size_t body_len,
                                uint16_t seq, uint32_t ssrc, uint32_t roc,
                                DecryptedRtp& out) {
    // HMAC-SHA1-80(auth_key, pkt[0..body_len] || be32(roc)) — zero-alloc buffer reuse
    auth_in_buf_.resize(body_len + 4);
    std::memcpy(auth_in_buf_.data(), pkt, body_len);
    write_be32(auth_in_buf_.data() + body_len, roc);
    uint8_t tag[20];
    hmac_sha1(auth_key_, 20, auth_in_buf_.data(), auth_in_buf_.size(), tag);
    if (!ct_equal(tag, pkt + body_len, kAuthTagLen)) {
        return false;
    }

    uint8_t b0 = pkt[0];
    uint8_t cc = b0 & 0x0F;
    size_t hdr_len = 12 + static_cast<size_t>(cc) * 4;
    if ((b0 >> 4) & 1U) {
        if (hdr_len + 4 > body_len) return false;
        uint16_t ext_words = read_be16(pkt + hdr_len + 2);
        hdr_len += 4 + static_cast<size_t>(ext_words) * 4;
    }
    if (hdr_len > body_len) return false;

    out.payload_type = pkt[1] & 0x7F;
    out.marker = ((pkt[1] >> 7) & 1U) != 0;
    out.seq = seq;
    out.timestamp = read_be32(pkt + 4);
    out.ssrc = ssrc;

    size_t payload_len = body_len - hdr_len;
    out.payload.resize(payload_len);
    if (payload_len == 0) return true;

    // RFC 3711 §4.1.1 IV = (salt << 16) XOR (ssrc << 64) XOR (index << 16)
    uint8_t iv[16]{};
    std::memcpy(iv, session_salt_, 14);
    uint8_t ssrc_be[4];
    write_be32(ssrc_be, ssrc);
    for (int i = 0; i < 4; ++i) iv[4 + i] ^= ssrc_be[i];

    uint64_t index = (static_cast<uint64_t>(roc) << 16) | static_cast<uint64_t>(seq);
    for (int i = 0; i < 6; ++i) {
        iv[13 - i] ^= static_cast<uint8_t>((index >> (8 * i)) & 0xFF);
    }

    aes_ctr_crypt(cipher_key_, iv, pkt + hdr_len, payload_len, out.payload.data());
    return true;
}

} // namespace macshare
