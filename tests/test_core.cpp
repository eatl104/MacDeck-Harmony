#include "apple_hp_client.h"
#include "crypto_primitives.h"
#include "media_offer.h"
#include "rtp_depacketizer.h"
#include "srtp_enc1103.h"

#include <cassert>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iostream>
#include <vector>

using namespace macshare;

static std::string to_hex(const uint8_t* p, size_t n) {
    static const char* h = "0123456789abcdef";
    std::string s;
    s.reserve(n * 2);
    for (size_t i = 0; i < n; ++i) {
        s.push_back(h[p[i] >> 4]);
        s.push_back(h[p[i] & 0xF]);
    }
    return s;
}

static void test_crypto_vectors() {
    // 1. MD5("abc") = 900150983cd24fb0d6963f7d28e17f72
    uint8_t m[16];
    md5(reinterpret_cast<const uint8_t*>("abc"), 3, m);
    assert(to_hex(m, 16) == "900150983cd24fb0d6963f7d28e17f72");

    // 2. SHA-1("abc") = a9993e364706816aba3e25717850c26c9cd0d89d
    uint8_t s[20];
    sha1(reinterpret_cast<const uint8_t*>("abc"), 3, s);
    assert(to_hex(s, 20) == "a9993e364706816aba3e25717850c26c9cd0d89d");

    // 3. HMAC-SHA1 RFC 2202 test case 2
    const char* key = "Jefe";
    const char* msg = "what do ya want for nothing?";
    uint8_t hm[20];
    hmac_sha1(reinterpret_cast<const uint8_t*>(key), 4,
              reinterpret_cast<const uint8_t*>(msg), std::strlen(msg), hm);
    assert(to_hex(hm, 20) == "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79");

    // 4. AES-128 NIST FIPS 197 Appendix B
    const uint8_t k128[16] = {
        0x2b,0x7e,0x15,0x16,0x28,0xae,0xd2,0xa6,
        0xab,0xf7,0x15,0x88,0x09,0xcf,0x4f,0x3c
    };
    const uint8_t pt[16] = {
        0x32,0x43,0xf6,0xa8,0x88,0x5a,0x30,0x8d,
        0x31,0x31,0x98,0xa2,0xe0,0x37,0x07,0x34
    };
    uint8_t ct[16], dec[16];
    assert(aes_ecb_encrypt(k128, 16, pt, 16, ct));
    assert(to_hex(ct, 16) == "3925841d02dc09fbdc118597196a0b32");
    assert(aes_ecb_decrypt(k128, 16, ct, 16, dec));
    assert(std::memcmp(dec, pt, 16) == 0);

    // 5. AES-256 NIST FIPS 197 Appendix C.3
    const uint8_t k256[32] = {
        0x00,0x01,0x02,0x03,0x04,0x05,0x06,0x07,0x08,0x09,0x0a,0x0b,0x0c,0x0d,0x0e,0x0f,
        0x10,0x11,0x12,0x13,0x14,0x15,0x16,0x17,0x18,0x19,0x1a,0x1b,0x1c,0x1d,0x1e,0x1f
    };
    const uint8_t pt256[16] = {
        0x00,0x11,0x22,0x33,0x44,0x55,0x66,0x77,0x88,0x99,0xaa,0xbb,0xcc,0xdd,0xee,0xff
    };
    assert(aes_ecb_encrypt(k256, 32, pt256, 16, ct));
    assert(to_hex(ct, 16) == "8ea2b7ca516745bfeafc49904b496089");

    // 6. BigInt modpow (simulating macOS DH generator=5)
    std::vector<uint8_t> g = {0x00, 0x05};
    std::vector<uint8_t> a = {0x03};
    std::vector<uint8_t> b = {0x07};
    std::vector<uint8_t> p = {0x00, 0xFB}; // 251 (prime)
    auto pub_a = bigint_modpow(g, a, p);
    auto pub_b = bigint_modpow(g, b, p);
    auto sec_a = bigint_modpow(pub_b, a, p);
    auto sec_b = bigint_modpow(pub_a, b, p);
    assert(sec_a == sec_b);

    std::cout << "[PASS] Crypto primitives (MD5 / SHA-1 / HMAC-SHA1 / AES-128 / AES-256 / DH)\n";
}

static void test_enc1103_roundtrip() {
    uint8_t ecb_key[16];
    uint8_t cbc_key[16], cbc_iv[16];
    random_bytes(ecb_key, 16);
    random_bytes(cbc_key, 16);
    random_bytes(cbc_iv, 16);

    uint8_t blob36[36]{};
    aes_ecb_encrypt(ecb_key, 16, cbc_key, 16, blob36 + 4);
    aes_ecb_encrypt(ecb_key, 16, cbc_iv, 16, blob36 + 20);

    Enc1103Cipher tx, rx;
    assert(tx.init(blob36, ecb_key));
    assert(rx.init(blob36, ecb_key));

    const char* msg1 = "hello-apple-hp-420";
    const char* msg2 = "pointer-event-payload-test-1234567890";
    auto f1 = tx.encrypt_message(reinterpret_cast<const uint8_t*>(msg1), std::strlen(msg1));
    auto f2 = tx.encrypt_message(reinterpret_cast<const uint8_t*>(msg2), std::strlen(msg2));

    std::vector<uint8_t> combined = f1;
    combined.insert(combined.end(), f2.begin(), f2.end());

    std::vector<std::vector<uint8_t>> out;
    assert(rx.feed_ciphertext(combined.data(), combined.size(), out));
    assert(out.size() == 2);
    assert(std::string(out[0].begin(), out[0].end()) == msg1);
    assert(std::string(out[1].begin(), out[1].end()) == msg2);
    std::cout << "[PASS] Apple enc1103 AES-128-CBC + SHA-1 record layer\n";
}

static void test_rtp_depacketizer_hevc_and_avc() {
    // HEVC PT=100: AP(VPS+SPS+PPS) + FU(IDR)
    RtpVideoDepacketizer dep(VideoCodec::kHevc);
    std::vector<AccessUnit> aus;

    // Build AP (nal_type=48 -> hdr0 = (48<<1)=0x60, hdr1=0x01)
    DecryptedRtp ap;
    ap.payload_type = 100;
    ap.seq = 1;
    ap.timestamp = 9000;
    ap.ssrc = 0x12345678;
    ap.marker = false;
    ap.payload = {
        0x60, 0x01,
        0x00, 0x04, 0x40, 0x01, 0xAA, 0xBB, // VPS (type 32: 32<<1 = 0x40)
        0x00, 0x04, 0x42, 0x01, 0xCC, 0xDD, // SPS (type 33: 33<<1 = 0x42)
        0x00, 0x04, 0x44, 0x01, 0xEE, 0xFF  // PPS (type 34: 34<<1 = 0x44)
    };
    dep.push(ap, aus);

    // Build FU start + end for IDR_W_RADL (type 19)
    DecryptedRtp fu1;
    fu1.payload_type = 100;
    fu1.seq = 2;
    fu1.timestamp = 9000;
    fu1.ssrc = 0x12345678;
    fu1.marker = false;
    fu1.payload = {0x62, 0x01, static_cast<uint8_t>(0x80 | 19), 0x11, 0x22};
    dep.push(fu1, aus);

    DecryptedRtp fu2;
    fu2.payload_type = 100;
    fu2.seq = 3;
    fu2.timestamp = 9000;
    fu2.ssrc = 0x12345678;
    fu2.marker = true;
    fu2.payload = {0x62, 0x01, static_cast<uint8_t>(0x40 | 19), 0x33, 0x44};
    dep.push(fu2, aus);

    assert(aus.size() == 2); // 1 codec_config + 1 IDR frame
    assert(aus[0].is_codec_config);
    assert(aus[1].is_keyframe);
    assert(aus[1].codec == VideoCodec::kHevc);

    // H.264 PT=123: STAP-A (SPS+PPS) + FU-A (IDR)
    dep.reset(VideoCodec::kAvc);
    aus.clear();
    DecryptedRtp stapa;
    stapa.payload_type = 123;
    stapa.seq = 10;
    stapa.timestamp = 18000;
    stapa.ssrc = 0xAABBCCDD;
    stapa.marker = false;
    stapa.payload = {
        24,
        0x00, 0x03, 0x67, 0x42, 0x00, // SPS (type 7)
        0x00, 0x03, 0x68, 0xCE, 0x38  // PPS (type 8)
    };
    dep.push(stapa, aus);

    DecryptedRtp fua;
    fua.payload_type = 123;
    fua.seq = 11;
    fua.timestamp = 18000;
    fua.ssrc = 0xAABBCCDD;
    fua.marker = true;
    fua.payload = {0x7C, static_cast<uint8_t>(0xC0 | 5), 0x99, 0x88}; // S=1,E=1,type=5
    dep.push(fua, aus);

    assert(aus.size() == 2);
    assert(aus[0].is_codec_config);
    assert(aus[1].is_keyframe);
    assert(aus[1].codec == VideoCodec::kAvc);

    // Out-of-order Wi-Fi RTP reorder recovery (seq 1, 3, 2 -> 0 gaps, complete IDR)
    dep.reset(VideoCodec::kHevc);
    aus.clear();
    dep.push(ap, aus);   // seq=1
    dep.push(fu2, aus);  // seq=3 arrives early
    assert(aus.empty());
    dep.push(fu1, aus);  // seq=2 arrives late -> drains 2 & 3 in order
    assert(dep.packet_gaps() == 0);
    assert(aus.size() == 2);
    assert(aus[1].is_keyframe);

    std::cout << "[PASS] RTP HEVC (PT=100) & H.264 (PT=123) 4:2:0 Annex-B depacketizer + reorder\n";
}

static void test_420_media_offers() {
    auto hevc_off = build_420_media_offers(VideoCodec::kHevc, 20000000);
    auto avc_off = build_420_media_offers(VideoCodec::kAvc, 20000000);
    assert(hevc_off.video_offer_bplist.size() > 64);
    assert(std::memcmp(hevc_off.video_offer_bplist.data(), "bplist00", 8) == 0);
    assert(avc_off.video_offer_bplist.size() > 64);

    auto keys = generate_negotiation_keys();
    auto msg_1c = build_0x1c_offer_message(hevc_off.audio_offer_bplist, hevc_off.video_offer_bplist, keys);
    assert(msg_1c[0] == 0x1C);

    // Dump video_offer_bplist to /tmp for Python plistlib + zlib cross-check
    std::ofstream f("/tmp/test_hevc420_offer.bplist", std::ios::binary);
    f.write(reinterpret_cast<const char*>(hevc_off.video_offer_bplist.data()),
            static_cast<std::streamsize>(hevc_off.video_offer_bplist.size()));
    std::ofstream f2("/tmp/test_avc420_offer.bplist", std::ios::binary);
    f2.write(reinterpret_cast<const char*>(avc_off.video_offer_bplist.data()),
             static_cast<std::streamsize>(avc_off.video_offer_bplist.size()));

    std::cout << "[PASS] 4:2:0 MediaOffer (bplist00 + zlib + protobuf) & 0x1c builder\n";
}

static void test_ssh_crypto() {
    // SHA-256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
    uint8_t digest[32];
    sha256(reinterpret_cast<const uint8_t*>("abc"), 3, digest);
    assert(digest[0] == 0xba && digest[1] == 0x78 && digest[30] == 0x15 && digest[31] == 0xad);

    // RFC 4231 Test Case 2: HMAC-SHA256("Jefe", "what do ya want for nothing?")
    // = 5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843
    uint8_t mac[32];
    const char* k = "Jefe";
    const char* m = "what do ya want for nothing?";
    hmac_sha256(reinterpret_cast<const uint8_t*>(k), std::strlen(k),
                reinterpret_cast<const uint8_t*>(m), std::strlen(m), mac);
    assert(mac[0] == 0x5b && mac[1] == 0xdc && mac[30] == 0x38 && mac[31] == 0x43);

    // X25519 ECDH symmetry: X25519(a, pub(b)) == X25519(b, pub(a))
    uint8_t priv_a[32], priv_b[32], pub_a[32], pub_b[32], sec_ab[32], sec_ba[32];
    assert(random_bytes(priv_a, 32));
    assert(random_bytes(priv_b, 32));
    x25519_public_key(pub_a, priv_a);
    x25519_public_key(pub_b, priv_b);
    x25519(sec_ab, priv_a, pub_b);
    x25519(sec_ba, priv_b, pub_a);
    assert(std::memcmp(sec_ab, sec_ba, 32) == 0);

    // Streaming AES-256-CTR roundtrip across two chunks
    uint8_t key[32];
    uint8_t iv_enc[16], iv_dec[16];
    assert(random_bytes(key, 32));
    assert(random_bytes(iv_enc, 16));
    std::memcpy(iv_dec, iv_enc, 16);
    AesKey ak;
    assert(ak.init(key, 32));
    uint8_t plain[48], ct[48], dec[48];
    assert(random_bytes(plain, 48));
    aes_ctr_crypt_stream(ak, iv_enc, plain, 16, ct);
    aes_ctr_crypt_stream(ak, iv_enc, plain + 16, 32, ct + 16);
    aes_ctr_crypt_stream(ak, iv_dec, ct, 32, dec);
    aes_ctr_crypt_stream(ak, iv_dec, ct + 32, 16, dec + 32);
    assert(std::memcmp(plain, dec, 48) == 0);

    std::cout << "[PASS] SSH crypto (SHA-256, X25519 ECDH, streaming AES-256-CTR)\n";
}

int main() {
    test_crypto_vectors();
    test_enc1103_roundtrip();
    test_rtp_depacketizer_hevc_and_avc();
    test_420_media_offers();
    test_ssh_crypto();
    std::cout << "ALL CORE C++ TESTS PASSED!\n";
    return 0;
}
