#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace macshare {

// ---- MD5 (RFC 1321) ----
void md5(const uint8_t* data, size_t len, uint8_t out[16]);

// ---- SHA-1 (FIPS 180-4) & HMAC-SHA1 ----
void sha1(const uint8_t* data, size_t len, uint8_t out[20]);
void hmac_sha1(const uint8_t* key, size_t key_len,
               const uint8_t* data, size_t data_len,
               uint8_t out[20]);

// ---- SHA-256 (FIPS 180-4) & HMAC-SHA256 ----
void sha256(const uint8_t* data, size_t len, uint8_t out[32]);
void hmac_sha256(const uint8_t* key, size_t key_len,
                 const uint8_t* data, size_t data_len,
                 uint8_t out[32]);

// ---- AES-128 / AES-256 (FIPS 197) ----
class AesKey {
public:
    bool init(const uint8_t* key, size_t key_len); // 16 or 32 bytes
    void encrypt_block(const uint8_t in[16], uint8_t out[16]) const;
    void decrypt_block(const uint8_t in[16], uint8_t out[16]) const;

private:
    int nr_ = 0; // 10 for AES-128, 14 for AES-256
    uint32_t enc_rk_[60]{};
    uint32_t dec_rk_[60]{};
};

// AES-128-ECB (len must be multiple of 16)
bool aes_ecb_encrypt(const uint8_t* key, size_t key_len,
                     const uint8_t* in, size_t len, uint8_t* out);
bool aes_ecb_decrypt(const uint8_t* key, size_t key_len,
                     const uint8_t* in, size_t len, uint8_t* out);

// AES-128-CBC (len must be multiple of 16; iv is updated in-place for streaming)
bool aes_cbc_encrypt_stream(const AesKey& key, uint8_t iv[16],
                            const uint8_t* in, size_t len, uint8_t* out);
bool aes_cbc_decrypt_stream(const AesKey& key, uint8_t iv[16],
                            const uint8_t* in, size_t len, uint8_t* out);

// AES-CTR (big-endian 128-bit counter increment)
void aes_ctr_crypt(const AesKey& key, const uint8_t iv[16],
                   const uint8_t* in, size_t len, uint8_t* out);
// Streaming AES-CTR (len must be multiple of 16; iv is incremented in-place)
void aes_ctr_crypt_stream(const AesKey& key, uint8_t iv[16],
                          const uint8_t* in, size_t len, uint8_t* out);

// ---- X25519 (RFC 7748 Curve25519 ECDH) ----
void x25519(uint8_t out[32], const uint8_t scalar[32], const uint8_t point[32]);
void x25519_public_key(uint8_t pub[32], const uint8_t priv[32]);

// ---- BigInt modular exponentiation (supports 4096-bit / 512-byte DH) ----
// Computes (base^exp) mod mod, all unsigned big-endian byte arrays.
// Output is zero-padded on the left to mod.size() bytes.
std::vector<uint8_t> bigint_modpow(const std::vector<uint8_t>& base,
                                   const std::vector<uint8_t>& exp,
                                   const std::vector<uint8_t>& mod);

// Cryptographically secure random bytes (reads /dev/urandom)
bool random_bytes(uint8_t* out, size_t len);

} // namespace macshare
