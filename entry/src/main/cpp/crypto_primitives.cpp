#include "crypto_primitives.h"

#include <algorithm>
#include <cstring>
#include <fcntl.h>
#include <unistd.h>

namespace macshare {

// ===================== Random =====================
bool random_bytes(uint8_t* out, size_t len) {
    int fd = ::open("/dev/urandom", O_RDONLY);
    if (fd < 0) return false;
    size_t got = 0;
    while (got < len) {
        ssize_t r = ::read(fd, out + got, len - got);
        if (r <= 0) {
            ::close(fd);
            return false;
        }
        got += static_cast<size_t>(r);
    }
    ::close(fd);
    return true;
}

// ===================== MD5 =====================
namespace {
constexpr uint32_t kMd5K[64] = {
    0xd76aa478,0xe8c7b756,0x242070db,0xc1bdceee,0xf57c0faf,0x4787c62a,0xa8304613,0xfd469501,
    0x698098d8,0x8b44f7af,0xffff5bb1,0x895cd7be,0x6b901122,0xfd987193,0xa679438e,0x49b40821,
    0xf61e2562,0xc040b340,0x265e5a51,0xe9b6c7aa,0xd62f105d,0x02441453,0xd8a1e681,0xe7d3fbc8,
    0x21e1cde6,0xc33707d6,0xf4d50d87,0x455a14ed,0xa9e3e905,0xfcefa3f8,0x676f02d9,0x8d2a4c8a,
    0xfffa3942,0x8771f681,0x6d9d6122,0xfde5380c,0xa4beea44,0x4bdecfa9,0xf6bb4b60,0xbebfbc70,
    0x289b7ec6,0xeaa127fa,0xd4ef3085,0x04881d05,0xd9d4d039,0xe6db99e5,0x1fa27cf8,0xc4ac5665,
    0xf4292244,0x432aff97,0xab9423a7,0xfc93a039,0x655b59c3,0x8f0ccc92,0xffeff47d,0x85845dd1,
    0x6fa87e4f,0xfe2ce6e0,0xa3014314,0x4e0811a1,0xf7537e82,0xbd3af235,0x2ad7d2bb,0xeb86d391
};
constexpr uint32_t kMd5S[64] = {
    7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
    5, 9,14,20,5, 9,14,20,5, 9,14,20,5, 9,14,20,
    4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
    6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21
};
inline uint32_t rotl32(uint32_t x, uint32_t n) { return (x << n) | (x >> (32 - n)); }
} // namespace

void md5(const uint8_t* data, size_t len, uint8_t out[16]) {
    uint32_t a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476;
    uint64_t bit_len = static_cast<uint64_t>(len) * 8;
    std::vector<uint8_t> msg(data, data + len);
    msg.push_back(0x80);
    while (msg.size() % 64 != 56) msg.push_back(0);
    for (int i = 0; i < 8; ++i) msg.push_back(static_cast<uint8_t>((bit_len >> (8 * i)) & 0xFF));

    for (size_t off = 0; off < msg.size(); off += 64) {
        uint32_t M[16];
        for (int i = 0; i < 16; ++i) {
            M[i] = static_cast<uint32_t>(msg[off + 4 * i]) |
                   (static_cast<uint32_t>(msg[off + 4 * i + 1]) << 8) |
                   (static_cast<uint32_t>(msg[off + 4 * i + 2]) << 16) |
                   (static_cast<uint32_t>(msg[off + 4 * i + 3]) << 24);
        }
        uint32_t A = a0, B = b0, C = c0, D = d0;
        for (uint32_t i = 0; i < 64; ++i) {
            uint32_t F, g;
            if (i < 16) { F = (B & C) | ((~B) & D); g = i; }
            else if (i < 32) { F = (D & B) | ((~D) & C); g = (5 * i + 1) % 16; }
            else if (i < 48) { F = B ^ C ^ D; g = (3 * i + 5) % 16; }
            else { F = C ^ (B | (~D)); g = (7 * i) % 16; }
            F = F + A + kMd5K[i] + M[g];
            A = D; D = C; C = B;
            B = B + rotl32(F, kMd5S[i]);
        }
        a0 += A; b0 += B; c0 += C; d0 += D;
    }
    uint32_t st[4] = {a0, b0, c0, d0};
    for (int i = 0; i < 4; ++i) {
        out[4 * i + 0] = static_cast<uint8_t>(st[i] & 0xFF);
        out[4 * i + 1] = static_cast<uint8_t>((st[i] >> 8) & 0xFF);
        out[4 * i + 2] = static_cast<uint8_t>((st[i] >> 16) & 0xFF);
        out[4 * i + 3] = static_cast<uint8_t>((st[i] >> 24) & 0xFF);
    }
}

// ===================== SHA-1 & HMAC-SHA1 =====================
void sha1(const uint8_t* data, size_t len, uint8_t out[20]) {
    uint32_t h0 = 0x67452301, h1 = 0xEFCDAB89, h2 = 0x98BADCFE, h3 = 0x10325476, h4 = 0xC3D2E1F0;
    uint64_t bit_len = static_cast<uint64_t>(len) * 8;
    std::vector<uint8_t> msg(data, data + len);
    msg.push_back(0x80);
    while (msg.size() % 64 != 56) msg.push_back(0);
    for (int i = 7; i >= 0; --i) msg.push_back(static_cast<uint8_t>((bit_len >> (8 * i)) & 0xFF));

    for (size_t off = 0; off < msg.size(); off += 64) {
        uint32_t w[80];
        for (int i = 0; i < 16; ++i) {
            w[i] = (static_cast<uint32_t>(msg[off + 4 * i]) << 24) |
                   (static_cast<uint32_t>(msg[off + 4 * i + 1]) << 16) |
                   (static_cast<uint32_t>(msg[off + 4 * i + 2]) << 8) |
                   static_cast<uint32_t>(msg[off + 4 * i + 3]);
        }
        for (int i = 16; i < 80; ++i) {
            w[i] = rotl32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        }
        uint32_t a = h0, b = h1, c = h2, d = h3, e = h4;
        for (int i = 0; i < 80; ++i) {
            uint32_t f, k;
            if (i < 20) { f = (b & c) | ((~b) & d); k = 0x5A827999; }
            else if (i < 40) { f = b ^ c ^ d; k = 0x6ED9EBA1; }
            else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
            else { f = b ^ c ^ d; k = 0xCA62C1D6; }
            uint32_t tmp = rotl32(a, 5) + f + e + k + w[i];
            e = d; d = c; c = rotl32(b, 30); b = a; a = tmp;
        }
        h0 += a; h1 += b; h2 += c; h3 += d; h4 += e;
    }
    uint32_t h[5] = {h0, h1, h2, h3, h4};
    for (int i = 0; i < 5; ++i) {
        out[4 * i + 0] = static_cast<uint8_t>((h[i] >> 24) & 0xFF);
        out[4 * i + 1] = static_cast<uint8_t>((h[i] >> 16) & 0xFF);
        out[4 * i + 2] = static_cast<uint8_t>((h[i] >> 8) & 0xFF);
        out[4 * i + 3] = static_cast<uint8_t>(h[i] & 0xFF);
    }
}

void hmac_sha1(const uint8_t* key, size_t key_len,
               const uint8_t* data, size_t data_len,
               uint8_t out[20]) {
    uint8_t k_block[64]{};
    if (key_len > 64) {
        sha1(key, key_len, k_block);
    } else {
        std::memcpy(k_block, key, key_len);
    }
    std::vector<uint8_t> inner(64 + data_len);
    for (int i = 0; i < 64; ++i) inner[i] = k_block[i] ^ 0x36;
    if (data_len > 0) std::memcpy(inner.data() + 64, data, data_len);
    uint8_t inner_hash[20];
    sha1(inner.data(), inner.size(), inner_hash);

    uint8_t outer[64 + 20];
    for (int i = 0; i < 64; ++i) outer[i] = k_block[i] ^ 0x5c;
    std::memcpy(outer + 64, inner_hash, 20);
    sha1(outer, sizeof(outer), out);
}

// ===================== AES-128 / AES-256 =====================
namespace {
constexpr uint8_t kSbox[256] = {
    0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
    0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
    0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
    0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
    0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
    0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
    0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
    0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
    0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
    0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
    0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
    0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
    0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
    0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
    0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
    0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16
};

constexpr uint8_t kInvSbox[256] = {
    0x52,0x09,0x6a,0xd5,0x30,0x36,0xa5,0x38,0xbf,0x40,0xa3,0x9e,0x81,0xf3,0xd7,0xfb,
    0x7c,0xe3,0x39,0x82,0x9b,0x2f,0xff,0x87,0x34,0x8e,0x43,0x44,0xc4,0xde,0xe9,0xcb,
    0x54,0x7b,0x94,0x32,0xa6,0xc2,0x23,0x3d,0xee,0x4c,0x95,0x0b,0x42,0xfa,0xc3,0x4e,
    0x08,0x2e,0xa1,0x66,0x28,0xd9,0x24,0xb2,0x76,0x5b,0xa2,0x49,0x6d,0x8b,0xd1,0x25,
    0x72,0xf8,0xf6,0x64,0x86,0x68,0x98,0x16,0xd4,0xa4,0x5c,0xcc,0x5d,0x65,0xb6,0x92,
    0x6c,0x70,0x48,0x50,0xfd,0xed,0xb9,0xda,0x5e,0x15,0x46,0x57,0xa7,0x8d,0x9d,0x84,
    0x90,0xd8,0xab,0x00,0x8c,0xbc,0xd3,0x0a,0xf7,0xe4,0x58,0x05,0xb8,0xb3,0x45,0x06,
    0xd0,0x2c,0x1e,0x8f,0xca,0x3f,0x0f,0x02,0xc1,0xaf,0xbd,0x03,0x01,0x13,0x8a,0x6b,
    0x3a,0x91,0x11,0x41,0x4f,0x67,0xdc,0xea,0x97,0xf2,0xcf,0xce,0xf0,0xb4,0xe6,0x73,
    0x96,0xac,0x74,0x22,0xe7,0xad,0x35,0x85,0xe2,0xf9,0x37,0xe8,0x1c,0x75,0xdf,0x6e,
    0x47,0xf1,0x1a,0x71,0x1d,0x29,0xc5,0x89,0x6f,0xb7,0x62,0x0e,0xaa,0x18,0xbe,0x1b,
    0xfc,0x56,0x3e,0x4b,0xc6,0xd2,0x79,0x20,0x9a,0xdb,0xc0,0xfe,0x78,0xcd,0x5a,0xf4,
    0x1f,0xdd,0xa8,0x33,0x88,0x07,0xc7,0x31,0xb1,0x12,0x10,0x59,0x27,0x80,0xec,0x5f,
    0x60,0x51,0x7f,0xa9,0x19,0xb5,0x4a,0x0d,0x2d,0xe5,0x7a,0x9f,0x93,0xc9,0x9c,0xef,
    0xa0,0xe0,0x3b,0x4d,0xae,0x2a,0xf5,0xb0,0xc8,0xeb,0xbb,0x3c,0x83,0x53,0x99,0x61,
    0x17,0x2b,0x04,0x7e,0xba,0x77,0xd6,0x26,0xe1,0x69,0x14,0x63,0x55,0x21,0x0c,0x7d
};

constexpr uint8_t kRcon[11] = {0x00,0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80,0x1b,0x36};

inline uint8_t xtime(uint8_t x) { return static_cast<uint8_t>((x << 1) ^ ((x & 0x80) ? 0x1b : 0x00)); }
inline uint8_t mul2(uint8_t x) { return xtime(x); }
inline uint8_t mul3(uint8_t x) { return static_cast<uint8_t>(xtime(x) ^ x); }
inline uint8_t gf_mul(uint8_t a, uint8_t b) {
    uint8_t p = 0;
    for (int i = 0; i < 8; ++i) {
        if (b & 1) p ^= a;
        a = xtime(a);
        b >>= 1;
    }
    return p;
}

inline uint32_t sub_word(uint32_t w) {
    return (static_cast<uint32_t>(kSbox[(w >> 24) & 0xFF]) << 24) |
           (static_cast<uint32_t>(kSbox[(w >> 16) & 0xFF]) << 16) |
           (static_cast<uint32_t>(kSbox[(w >> 8) & 0xFF]) << 8) |
           static_cast<uint32_t>(kSbox[w & 0xFF]);
}
inline uint32_t rot_word(uint32_t w) { return (w << 8) | (w >> 24); }

inline void add_round_key(uint8_t s[16], const uint32_t rk[4]) {
    for (int c = 0; c < 4; ++c) {
        s[4 * c + 0] ^= static_cast<uint8_t>((rk[c] >> 24) & 0xFF);
        s[4 * c + 1] ^= static_cast<uint8_t>((rk[c] >> 16) & 0xFF);
        s[4 * c + 2] ^= static_cast<uint8_t>((rk[c] >> 8) & 0xFF);
        s[4 * c + 3] ^= static_cast<uint8_t>(rk[c] & 0xFF);
    }
}
} // namespace

bool AesKey::init(const uint8_t* key, size_t key_len) {
    if (key_len != 16 && key_len != 32) return false;
    int nk = static_cast<int>(key_len / 4);
    nr_ = (nk == 4) ? 10 : 14;
    for (int i = 0; i < nk; ++i) {
        enc_rk_[i] = (static_cast<uint32_t>(key[4 * i]) << 24) |
                     (static_cast<uint32_t>(key[4 * i + 1]) << 16) |
                     (static_cast<uint32_t>(key[4 * i + 2]) << 8) |
                     static_cast<uint32_t>(key[4 * i + 3]);
    }
    int total = 4 * (nr_ + 1);
    for (int i = nk; i < total; ++i) {
        uint32_t temp = enc_rk_[i - 1];
        if (i % nk == 0) {
            temp = sub_word(rot_word(temp)) ^ (static_cast<uint32_t>(kRcon[i / nk]) << 24);
        } else if (nk > 6 && (i % nk == 4)) {
            temp = sub_word(temp);
        }
        enc_rk_[i] = enc_rk_[i - nk] ^ temp;
    }
    // Mirror for decrypt
    for (int i = 0; i < total; ++i) dec_rk_[i] = enc_rk_[i];
    return true;
}

void AesKey::encrypt_block(const uint8_t in[16], uint8_t out[16]) const {
    uint8_t s[16];
    std::memcpy(s, in, 16);
    add_round_key(s, enc_rk_);
    for (int r = 1; r <= nr_; ++r) {
        for (int i = 0; i < 16; ++i) s[i] = kSbox[s[i]];
        // ShiftRows
        uint8_t t;
        t = s[1]; s[1] = s[5]; s[5] = s[9]; s[9] = s[13]; s[13] = t;
        std::swap(s[2], s[10]); std::swap(s[6], s[14]);
        t = s[15]; s[15] = s[11]; s[11] = s[7]; s[7] = s[3]; s[3] = t;
        if (r < nr_) {
            for (int c = 0; c < 4; ++c) {
                uint8_t a0 = s[4 * c], a1 = s[4 * c + 1], a2 = s[4 * c + 2], a3 = s[4 * c + 3];
                s[4 * c + 0] = mul2(a0) ^ mul3(a1) ^ a2 ^ a3;
                s[4 * c + 1] = a0 ^ mul2(a1) ^ mul3(a2) ^ a3;
                s[4 * c + 2] = a0 ^ a1 ^ mul2(a2) ^ mul3(a3);
                s[4 * c + 3] = mul3(a0) ^ a1 ^ a2 ^ mul2(a3);
            }
        }
        add_round_key(s, enc_rk_ + 4 * r);
    }
    std::memcpy(out, s, 16);
}

void AesKey::decrypt_block(const uint8_t in[16], uint8_t out[16]) const {
    uint8_t s[16];
    std::memcpy(s, in, 16);
    add_round_key(s, dec_rk_ + 4 * nr_);
    for (int r = nr_ - 1; r >= 0; --r) {
        // InvShiftRows
        uint8_t t;
        t = s[13]; s[13] = s[9]; s[9] = s[5]; s[5] = s[1]; s[1] = t;
        std::swap(s[2], s[10]); std::swap(s[6], s[14]);
        t = s[3]; s[3] = s[7]; s[7] = s[11]; s[11] = s[15]; s[15] = t;
        for (int i = 0; i < 16; ++i) s[i] = kInvSbox[s[i]];
        add_round_key(s, dec_rk_ + 4 * r);
        if (r > 0) {
            for (int c = 0; c < 4; ++c) {
                uint8_t a0 = s[4 * c], a1 = s[4 * c + 1], a2 = s[4 * c + 2], a3 = s[4 * c + 3];
                s[4 * c + 0] = gf_mul(a0, 14) ^ gf_mul(a1, 11) ^ gf_mul(a2, 13) ^ gf_mul(a3, 9);
                s[4 * c + 1] = gf_mul(a0, 9)  ^ gf_mul(a1, 14) ^ gf_mul(a2, 11) ^ gf_mul(a3, 13);
                s[4 * c + 2] = gf_mul(a0, 13) ^ gf_mul(a1, 9)  ^ gf_mul(a2, 14) ^ gf_mul(a3, 11);
                s[4 * c + 3] = gf_mul(a0, 11) ^ gf_mul(a1, 13) ^ gf_mul(a2, 9)  ^ gf_mul(a3, 14);
            }
        }
    }
    std::memcpy(out, s, 16);
}

bool aes_ecb_encrypt(const uint8_t* key, size_t key_len,
                     const uint8_t* in, size_t len, uint8_t* out) {
    if (len % 16 != 0) return false;
    AesKey ak;
    if (!ak.init(key, key_len)) return false;
    for (size_t i = 0; i < len; i += 16) ak.encrypt_block(in + i, out + i);
    return true;
}

bool aes_ecb_decrypt(const uint8_t* key, size_t key_len,
                     const uint8_t* in, size_t len, uint8_t* out) {
    if (len % 16 != 0) return false;
    AesKey ak;
    if (!ak.init(key, key_len)) return false;
    for (size_t i = 0; i < len; i += 16) ak.decrypt_block(in + i, out + i);
    return true;
}

bool aes_cbc_encrypt_stream(const AesKey& key, uint8_t iv[16],
                            const uint8_t* in, size_t len, uint8_t* out) {
    if (len % 16 != 0) return false;
    uint8_t blk[16];
    for (size_t i = 0; i < len; i += 16) {
        for (int j = 0; j < 16; ++j) blk[j] = in[i + j] ^ iv[j];
        key.encrypt_block(blk, out + i);
        std::memcpy(iv, out + i, 16);
    }
    return true;
}

bool aes_cbc_decrypt_stream(const AesKey& key, uint8_t iv[16],
                            const uint8_t* in, size_t len, uint8_t* out) {
    if (len % 16 != 0) return false;
    uint8_t dec[16];
    uint8_t next_iv[16];
    for (size_t i = 0; i < len; i += 16) {
        std::memcpy(next_iv, in + i, 16);
        key.decrypt_block(in + i, dec);
        for (int j = 0; j < 16; ++j) out[i + j] = dec[j] ^ iv[j];
        std::memcpy(iv, next_iv, 16);
    }
    return true;
}

void aes_ctr_crypt(const AesKey& key, const uint8_t iv[16],
                   const uint8_t* in, size_t len, uint8_t* out) {
    uint8_t ctr[16];
    std::memcpy(ctr, iv, 16);
    uint8_t ks[16];
    for (size_t off = 0; off < len; off += 16) {
        key.encrypt_block(ctr, ks);
        size_t chunk = std::min<size_t>(16, len - off);
        for (size_t j = 0; j < chunk; ++j) out[off + j] = in[off + j] ^ ks[j];
        // Big-endian increment
        for (int k = 15; k >= 0; --k) {
            if (++ctr[k] != 0) break;
        }
    }
}

void aes_ctr_crypt_stream(const AesKey& key, uint8_t iv[16],
                          const uint8_t* in, size_t len, uint8_t* out) {
    uint8_t ks[16];
    for (size_t off = 0; off < len; off += 16) {
        key.encrypt_block(iv, ks);
        size_t chunk = std::min<size_t>(16, len - off);
        for (size_t j = 0; j < chunk; ++j) out[off + j] = in[off + j] ^ ks[j];
        for (int k = 15; k >= 0; --k) {
            if (++iv[k] != 0) break;
        }
    }
}

// ===================== BigInt (little-endian 32-bit limbs) =====================
namespace {
struct BigUInt {
    std::vector<uint32_t> d; // little-endian limbs

    void trim() {
        while (!d.empty() && d.back() == 0) d.pop_back();
    }

    static BigUInt from_be(const std::vector<uint8_t>& be) {
        BigUInt r;
        size_t n = be.size();
        r.d.assign((n + 3) / 4, 0);
        for (size_t i = 0; i < n; ++i) {
            size_t bi = n - 1 - i;
            r.d[bi / 4] |= static_cast<uint32_t>(be[i]) << (8 * (bi % 4));
        }
        r.trim();
        return r;
    }

    std::vector<uint8_t> to_be(size_t width) const {
        std::vector<uint8_t> out(width, 0);
        for (size_t i = 0; i < width; ++i) {
            size_t limb = i / 4;
            if (limb < d.size()) {
                out[width - 1 - i] = static_cast<uint8_t>((d[limb] >> (8 * (i % 4))) & 0xFF);
            }
        }
        return out;
    }

    int cmp(const BigUInt& o) const {
        if (d.size() != o.d.size()) return d.size() < o.d.size() ? -1 : 1;
        for (size_t i = d.size(); i-- > 0;) {
            if (d[i] != o.d[i]) return d[i] < o.d[i] ? -1 : 1;
        }
        return 0;
    }

    void sub_inplace(const BigUInt& o) {
        uint64_t borrow = 0;
        for (size_t i = 0; i < d.size(); ++i) {
            uint64_t av = d[i];
            uint64_t bv = (i < o.d.size() ? o.d[i] : 0) + borrow;
            if (av < bv) {
                d[i] = static_cast<uint32_t>((1ULL << 32) + av - bv);
                borrow = 1;
            } else {
                d[i] = static_cast<uint32_t>(av - bv);
                borrow = 0;
            }
        }
        trim();
    }

    void shl1() {
        uint32_t carry = 0;
        for (size_t i = 0; i < d.size(); ++i) {
            uint32_t nc = d[i] >> 31;
            d[i] = (d[i] << 1) | carry;
            carry = nc;
        }
        if (carry) d.push_back(carry);
    }

    static BigUInt mul(const BigUInt& a, const BigUInt& b) {
        if (a.d.empty() || b.d.empty()) return {};
        BigUInt r;
        r.d.assign(a.d.size() + b.d.size(), 0);
        for (size_t i = 0; i < a.d.size(); ++i) {
            uint64_t carry = 0;
            uint64_t ai = a.d[i];
            for (size_t j = 0; j < b.d.size(); ++j) {
                uint64_t cur = r.d[i + j] + ai * b.d[j] + carry;
                r.d[i + j] = static_cast<uint32_t>(cur & 0xFFFFFFFFULL);
                carry = cur >> 32;
            }
            if (carry) r.d[i + b.d.size()] += static_cast<uint32_t>(carry);
        }
        r.trim();
        return r;
    }

    static BigUInt mod_reduce(const BigUInt& a, const BigUInt& m) {
        if (a.cmp(m) < 0) return a;
        BigUInt rem;
        for (size_t i = a.d.size(); i-- > 0;) {
            uint32_t word = a.d[i];
            for (int bit = 31; bit >= 0; --bit) {
                rem.shl1();
                if ((word >> bit) & 1U) {
                    if (rem.d.empty()) rem.d.push_back(1);
                    else rem.d[0] |= 1U;
                }
                if (rem.cmp(m) >= 0) rem.sub_inplace(m);
            }
        }
        return rem;
    }
};
} // namespace

std::vector<uint8_t> bigint_modpow(const std::vector<uint8_t>& base_be,
                                   const std::vector<uint8_t>& exp_be,
                                   const std::vector<uint8_t>& mod_be) {
    BigUInt mod = BigUInt::from_be(mod_be);
    if (mod.d.empty()) return std::vector<uint8_t>(mod_be.size(), 0);

    BigUInt base = BigUInt::mod_reduce(BigUInt::from_be(base_be), mod);
    BigUInt res;
    res.d.push_back(1);

    // Binary square-and-multiply from MSB to LSB
    for (uint8_t byte : exp_be) {
        for (int bit = 7; bit >= 0; --bit) {
            res = BigUInt::mod_reduce(BigUInt::mul(res, res), mod);
            if ((byte >> bit) & 1U) {
                res = BigUInt::mod_reduce(BigUInt::mul(res, base), mod);
            }
        }
    }
    return res.to_be(mod_be.size());
}

// ===================== SHA-256 & HMAC-SHA256 =====================
static inline uint32_t rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32 - n));
}

static const uint32_t kSha256K[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
};

void sha256(const uint8_t* data, size_t len, uint8_t out[32]) {
    uint32_t h[8] = {
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    };
    uint64_t bit_len = static_cast<uint64_t>(len) * 8ULL;
    size_t padded = ((len + 9 + 63) / 64) * 64;
    std::vector<uint8_t> buf(padded, 0);
    if (len > 0) std::memcpy(buf.data(), data, len);
    buf[len] = 0x80;
    for (int i = 0; i < 8; ++i) {
        buf[padded - 1 - i] = static_cast<uint8_t>((bit_len >> (i * 8)) & 0xFF);
    }

    uint32_t w[64];
    for (size_t off = 0; off < padded; off += 64) {
        const uint8_t* b = buf.data() + off;
        for (int i = 0; i < 16; ++i) {
            w[i] = (static_cast<uint32_t>(b[4 * i]) << 24) |
                   (static_cast<uint32_t>(b[4 * i + 1]) << 16) |
                   (static_cast<uint32_t>(b[4 * i + 2]) << 8) |
                   static_cast<uint32_t>(b[4 * i + 3]);
        }
        for (int i = 16; i < 64; ++i) {
            uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
            uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        uint32_t a = h[0], bb = h[1], c = h[2], d = h[3];
        uint32_t e = h[4], f = h[5], g = h[6], hh = h[7];
        for (int i = 0; i < 64; ++i) {
            uint32_t S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
            uint32_t ch = (e & f) ^ ((~e) & g);
            uint32_t temp1 = hh + S1 + ch + kSha256K[i] + w[i];
            uint32_t S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
            uint32_t maj = (a & bb) ^ (a & c) ^ (bb & c);
            uint32_t temp2 = S0 + maj;

            hh = g; g = f; f = e; e = d + temp1;
            d = c; c = bb; bb = a; a = temp1 + temp2;
        }
        h[0] += a; h[1] += bb; h[2] += c; h[3] += d;
        h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }
    for (int i = 0; i < 8; ++i) {
        out[4 * i]     = static_cast<uint8_t>((h[i] >> 24) & 0xFF);
        out[4 * i + 1] = static_cast<uint8_t>((h[i] >> 16) & 0xFF);
        out[4 * i + 2] = static_cast<uint8_t>((h[i] >> 8) & 0xFF);
        out[4 * i + 3] = static_cast<uint8_t>(h[i] & 0xFF);
    }
}

void hmac_sha256(const uint8_t* key, size_t key_len,
                 const uint8_t* data, size_t data_len,
                 uint8_t out[32]) {
    uint8_t kblock[64];
    std::memset(kblock, 0, sizeof(kblock));
    if (key_len > 64) {
        sha256(key, key_len, kblock);
    } else if (key_len > 0) {
        std::memcpy(kblock, key, key_len);
    }
    std::vector<uint8_t> inner(64 + data_len);
    for (int i = 0; i < 64; ++i) inner[i] = kblock[i] ^ 0x36;
    if (data_len > 0) std::memcpy(inner.data() + 64, data, data_len);
    uint8_t ihash[32];
    sha256(inner.data(), inner.size(), ihash);

    uint8_t outer[64 + 32];
    for (int i = 0; i < 64; ++i) outer[i] = kblock[i] ^ 0x5c;
    std::memcpy(outer + 64, ihash, 32);
    sha256(outer, sizeof(outer), out);
}

// ===================== X25519 (RFC 7748 / TweetNaCl field arithmetic) =====================
namespace {
using gf = int64_t[16];

static void fe_car25519(gf o) {
    for (int i = 0; i < 16; ++i) {
        o[i] += (1LL << 16);
        int64_t c = o[i] >> 16;
        o[(i + 1) * (i < 15)] += c - 1 + 37 * (c - 1) * (i == 15);
        o[i] -= c << 16;
    }
}

static void fe_sel25519(gf p, gf q, int b) {
    int64_t c = ~(static_cast<int64_t>(b) - 1);
    for (int i = 0; i < 16; ++i) {
        int64_t t = c & (p[i] ^ q[i]);
        p[i] ^= t;
        q[i] ^= t;
    }
}

static void fe_unpack(gf o, const uint8_t n[32]) {
    for (int i = 0; i < 16; ++i) {
        o[i] = static_cast<int64_t>(n[2 * i]) + (static_cast<int64_t>(n[2 * i + 1]) << 8);
    }
    o[15] &= 0x7fff;
}

static void fe_pack(uint8_t o[32], const gf n) {
    gf m, t;
    for (int i = 0; i < 16; ++i) t[i] = n[i];
    fe_car25519(t);
    fe_car25519(t);
    fe_car25519(t);
    for (int j = 0; j < 2; ++j) {
        m[0] = t[0] - 0xffed;
        for (int i = 1; i < 15; ++i) {
            m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
            m[i - 1] &= 0xffff;
        }
        m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
        int b = static_cast<int>((m[15] >> 16) & 1);
        m[14] &= 0xffff;
        fe_sel25519(t, m, 1 - b);
    }
    for (int i = 0; i < 16; ++i) {
        o[2 * i]     = static_cast<uint8_t>(t[i] & 0xff);
        o[2 * i + 1] = static_cast<uint8_t>((t[i] >> 8) & 0xff);
    }
}

static void fe_A(gf o, const gf a, const gf b) {
    for (int i = 0; i < 16; ++i) o[i] = a[i] + b[i];
}
static void fe_Z(gf o, const gf a, const gf b) {
    for (int i = 0; i < 16; ++i) o[i] = a[i] - b[i];
}
static void fe_M(gf o, const gf a, const gf b) {
    int64_t t[31];
    for (int i = 0; i < 31; ++i) t[i] = 0;
    for (int i = 0; i < 16; ++i) {
        for (int j = 0; j < 16; ++j) t[i + j] += a[i] * b[j];
    }
    for (int i = 0; i < 15; ++i) t[i] += 38 * t[i + 16];
    for (int i = 0; i < 16; ++i) o[i] = t[i];
    fe_car25519(o);
    fe_car25519(o);
}
static void fe_S(gf o, const gf a) { fe_M(o, a, a); }
static void fe_inv(gf o, const gf i) {
    gf c;
    for (int a = 0; a < 16; ++a) c[a] = i[a];
    for (int a = 253; a >= 0; --a) {
        fe_S(c, c);
        if (a != 2 && a != 4) fe_M(c, c, i);
    }
    for (int a = 0; a < 16; ++a) o[a] = c[a];
}
} // namespace

void x25519(uint8_t out[32], const uint8_t scalar[32], const uint8_t point[32]) {
    uint8_t z[32];
    std::memcpy(z, scalar, 32);
    z[31] = static_cast<uint8_t>((z[31] & 127) | 64);
    z[0]  = static_cast<uint8_t>(z[0] & 248);

    gf x, a, b, c, d, e, f;
    static const gf k121665 = { 0xdb41, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    fe_unpack(x, point);
    for (int i = 0; i < 16; ++i) {
        b[i] = x[i];
        d[i] = a[i] = c[i] = 0;
    }
    a[0] = d[0] = 1;

    for (int i = 254; i >= 0; --i) {
        int r = (z[i >> 3] >> (i & 7)) & 1;
        fe_sel25519(a, b, r);
        fe_sel25519(c, d, r);
        fe_A(e, a, c);
        fe_Z(a, a, c);
        fe_A(c, b, d);
        fe_Z(b, b, d);
        fe_S(d, e);
        fe_S(f, a);
        fe_M(a, c, a);
        fe_M(c, b, e);
        fe_A(e, a, c);
        fe_Z(a, a, c);
        fe_S(b, a);
        fe_Z(c, d, f);
        fe_M(a, c, k121665);
        fe_A(a, a, d);
        fe_M(c, c, a);
        fe_M(a, d, f);
        fe_M(d, b, x);
        fe_S(b, e);
        fe_sel25519(a, b, r);
        fe_sel25519(c, d, r);
    }
    fe_inv(c, c);
    fe_M(a, a, c);
    fe_pack(out, a);
}

void x25519_public_key(uint8_t pub[32], const uint8_t priv[32]) {
    uint8_t basepoint[32];
    std::memset(basepoint, 0, 32);
    basepoint[0] = 9;
    x25519(pub, priv, basepoint);
}

} // namespace macshare
