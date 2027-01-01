// RSA keys, PKCS #12 files and the older block ciphers, all of them libcrypto's (keys.c). What comes back in `out` is the caller's to free;
// 1 is success. All input may be hostile: lengths, sizes of keys and rounds of key derivation have limits.
#pragma once
#include "../sdk/include/CryptoKit/Bridge.h"
#include <stdint.h>
typedef struct { uint8_t *bytes; size_t len; } ApxOut;

int apx_rsa_random(int bits, ApxOut *out);             // a new private key, PKCS #1
int apx_rsa_public(ApxBytes private_key, ApxOut *out);  // its public key, PKCS #1
enum { APX_RSA_SIGN, APX_RSA_VERIFY, APX_RSA_ENCRYPT, APX_RSA_DECRYPT };
enum { APX_RSA_RAW, APX_RSA_PKCS1, APX_RSA_PSS, APX_RSA_OAEP };
// `data` is a digest to sign or verify, or the text. `hash`: SHA1 and so on, NULL for PKCS #1 without the name of one. `signature` is for VERIFY alone.
int apx_rsa(int what, int padding, const char *hash, ApxBytes key, ApxBytes data, ApxBytes signature, ApxOut *out);

// Tells of each certificate (DER) and private key of a PKCS #12 file: `id` and `label` are those of the file, or empty.
enum { APX_P12_CERTIFICATE, APX_P12_RSA, APX_P12_EC };  // RSA: PKCS #1; EC: as in Bridge.h
enum { APX_P12_OK, APX_P12_UNREADABLE, APX_P12_PASSWORD };
typedef void (*apx_p12_item)(void *ctx, int kind, const uint8_t *bytes, size_t n, const uint8_t *id, size_t id_len, const char *label);
int apx_p12_read(ApxBytes file, const char *password, apx_p12_item item, void *ctx);

enum { APX_CIPHER_CAST, APX_CIPHER_RC2, APX_CIPHER_BLOWFISH };  // blocks of 8 bytes
void *apx_cipher_new(int kind, ApxBytes key, int bits);  // NULL: out of memory. bits: the effective ones of an RC2 key, 0 for all
void apx_cipher_block(const void *cipher, int decrypt, const uint8_t *in, uint8_t *out);
void apx_cipher_free(void *cipher);
