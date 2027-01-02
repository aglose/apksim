// The Linux host owns the OpenSSL objects. No OpenSSL headers or ABI on the Mach-O side.
#pragma once
#include <stddef.h>
typedef struct { const void *bytes; size_t len; } ApxBytes;
void *apx_hash_new(const char *name);
void *apx_hash_copy(void *ctx);
void apx_hash_free(void *ctx);
int apx_hash_update(void *ctx, ApxBytes data);
int apx_hash_final(void *ctx, void *out, size_t len);
int apx_hmac(const char *name, ApxBytes key, ApxBytes data, void *out, size_t len);
int apx_hkdf(const char *name, ApxBytes key, ApxBytes salt, ApxBytes info, void *out, size_t len);
int apx_random_bytes(void *out, size_t len);
int apx_equal_bytes(ApxBytes a, ApxBytes b);
int apx_aead(int seal, int chacha, ApxBytes key, ApxBytes nonce, ApxBytes aad, ApxBytes data, void *out, void *tag);
int apx_ed25519_verify(ApxBytes key, ApxBytes signature, ApxBytes data);
int apx_ed25519_sign(ApxBytes key, ApxBytes data, void *signature);
int apx_ed25519_public(ApxBytes key, void *out);
int apx_ec_public(ApxBytes key, void *out);
int apx_p256_validate(ApxBytes point);
int apx_p256_sign(ApxBytes key, ApxBytes message, void *signature);
int apx_p256_verify(ApxBytes point, ApxBytes message, ApxBytes signature);
// Keys of P-256, P-384 and P-521 (`size` 32, 48 or 66: the bytes of a coordinate) and of Curve25519: runtime/crypto_keys.c. A public
// key is the X9.63 point 4 | x | y, a private one that with the number behind it. 1 is success.
int apx_ec_random(int size, int compact, void *out);  // a new private key; compact: one whose public key is known by its x alone
int apx_ec_point(int size, ApxBytes from, void *out);  // from: any form of a point (x | y, x, compressed, X9.63), checked to be on the curve
int apx_ec_compressed(int size, ApxBytes point, void *out);
int apx_ec_is_compact(int size, ApxBytes point);
int apx_ec_sign(int size, ApxBytes key, ApxBytes digest, void *signature);
int apx_ec_verify(int size, ApxBytes point, ApxBytes digest, ApxBytes signature);
int apx_ec_agree(int size, ApxBytes key, ApxBytes point, void *secret);
int apx_x25519_public(ApxBytes key, void *out);
int apx_x25519(ApxBytes key, ApxBytes point, void *secret);
// These write at most `cap` bytes and return their number, 0 for what cannot be read.
size_t apx_ec_signature_der(ApxBytes signature, int to_der, int size, void *out, size_t cap);
size_t apx_ec_key_der(int size, ApxBytes key, int private_key, void *out, size_t cap);
int apx_ec_key_from_der(int size, ApxBytes der, int private_key, void *out);
int apx_aes_wrap(int wrap, ApxBytes key, ApxBytes data, void *out);  // RFC 3394
