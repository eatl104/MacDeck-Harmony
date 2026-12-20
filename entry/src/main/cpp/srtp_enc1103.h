#pragma once

#include "crypto_primitives.h"

#include <cstddef>
#include <cstdint>
#include <unordered_map>
#include <vector>

namespace macshare {

// =========================================================================
// Apple enc1103 Control-Channel Cipher (RFB encoding 0x44f)
// AES-128-CBC streaming + counter-keyed plain SHA-1-160 trailer.
// =========================================================================
class Enc1103Cipher {
public:
    // Unwrap 36-byte 1103 blob using the 16-byte ECB key from ARD auth.
    bool init(const uint8_t blob36[36], const uint8_t ecb_key[16]);

    // Encrypt one RFB control message into wire frame: [u16 BE ct_len][ciphertext]
    std::vector<uint8_t> encrypt_message(const uint8_t* msg, size_t len);

    // Feed raw TCP bytes from server; returns 0 or more decrypted RFB messages.
    // Returns false if MAC verification fails consecutively.
    bool feed_ciphertext(const uint8_t* data, size_t len,
                         std::vector<std::vector<uint8_t>>& out_messages);

    bool initialized() const { return initialized_; }
    const AesKey& cbc_key() const { return enc_key_; }

private:
    bool initialized_ = false;
    AesKey enc_key_;
    AesKey dec_key_;
    uint8_t enc_iv_[16]{};
    uint8_t dec_iv_[16]{};
    uint32_t tx_counter_ = 0;
    uint32_t rx_counter_ = 0;
    int consecutive_mac_failures_ = 0;
    std::vector<uint8_t> rx_buf_;
};

// =========================================================================
// RFC 3711 SRTP Decryptor (AES_CM_256_HMAC_SHA1_80)
// Matches AVCMediaStreamNegotiator 46-byte key blob (32B key + 14B salt).
// =========================================================================
struct DecryptedRtp {
    uint8_t payload_type = 0;
    bool marker = false;
    uint16_t seq = 0;
    uint32_t timestamp = 0;
    uint32_t ssrc = 0;
    std::vector<uint8_t> payload;
};

class SrtpDecryptor {
public:
    static constexpr size_t kKeyBlobLen = 46;
    static constexpr size_t kAuthTagLen = 10;

    bool init(const uint8_t blob46[46]);
    bool decrypt(const uint8_t* pkt, size_t len, DecryptedRtp& out);
    bool initialized() const { return initialized_; }

    uint64_t ok_packets() const { return ok_packets_; }
    uint64_t bad_packets() const { return bad_packets_; }

private:
    struct SsrcState {
        uint32_t roc = 0;
        uint16_t max_seq = 0;
        bool initialized = false;
    };

    bool try_decrypt(const uint8_t* pkt, size_t body_len,
                     uint16_t seq, uint32_t ssrc, uint32_t roc,
                     DecryptedRtp& out);

    bool initialized_ = false;
    AesKey cipher_key_;
    uint8_t auth_key_[20]{};
    uint8_t session_salt_[14]{};
    std::unordered_map<uint32_t, SsrcState> states_;
    std::vector<uint8_t> auth_in_buf_;
    uint64_t ok_packets_ = 0;
    uint64_t bad_packets_ = 0;
};

} // namespace macshare
