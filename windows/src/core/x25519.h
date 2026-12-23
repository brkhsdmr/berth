// X25519 anahtar anlaşması (RFC 7748). Klavye-fare paylaşımında Mac ile ortak sır için.
// TweetNaCl'in (kamu malı) crypto_scalarmult'undan; Windows'un BCrypt X25519'u bayt sırasında
// belgelenmemiş farklar taşıdığı için bağımsız ve testli bir uygulama tercih edildi.
#pragma once
#include <cstdint>

namespace x25519 {
/// out = scalar · point (32 bayt, küçük sonlu, RFC 7748 kodlaması).
void scalarmult(uint8_t out[32], const uint8_t scalar[32], const uint8_t point[32]);
/// Açık anahtar: scalar · 9.
void publicKey(uint8_t out[32], const uint8_t secret[32]);
}
