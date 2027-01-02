// Keys on elliptic curves for CryptoKit and the passkeys: making, reading and writing them, signatures and key agreement. The curves'
// arithmetic is libcrypto's. All input is an app's or a server's, so each length and each point is checked before use.
#include "../sdk/include/CryptoKit/Bridge.h"
#include <limits.h>
#include <string.h>
#include <openssl/core_names.h>
#include <openssl/ec.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/obj_mac.h>
#include <openssl/param_build.h>
#include <openssl/x509.h>

enum { MOST = 1 + 3 * 66 };

static int curve(int size) { return size == 32 ? NID_X9_62_prime256v1 : size == 48 ? NID_secp384r1 : size == 66 ? NID_secp521r1 : 0; }

int apx_ec_point(int size, ApxBytes from, void *out) {
  unsigned char text[MOST];
  const unsigned char *p = from.bytes;
  size_t n = from.len;
  int by_x = size && n == (size_t)size;
  if (!curve(size) || !p) return 0;
  if (by_x || n == 2 * (size_t)size) {  // without the byte that says which form it is
    *text = by_x ? 2 : 4;
    memcpy(text + 1, p, n);
    p = text;
    n++;
  }
  if (!((*p == 4 && n == 1 + 2 * (size_t)size) || ((*p == 2 || *p == 3) && n == 1 + (size_t)size))) return 0;
  EC_GROUP *g = EC_GROUP_new_by_curve_name(curve(size));
  EC_POINT *point = g ? EC_POINT_new(g) : NULL;
  int ok = point && EC_POINT_oct2point(g, point, p, n, NULL) == 1 && !EC_POINT_is_at_infinity(g, point) && EC_POINT_is_on_curve(g, point, NULL) == 1 &&
           EC_POINT_point2oct(g, point, POINT_CONVERSION_UNCOMPRESSED, out, 1 + 2 * size, NULL) == 1 + 2 * (size_t)size;
  if (ok && by_x && !apx_ec_is_compact(size, (ApxBytes){out, 1 + 2 * size}))  // of the two points the one with the smaller y
    ok = EC_POINT_invert(g, point, NULL) == 1 &&
         EC_POINT_point2oct(g, point, POINT_CONVERSION_UNCOMPRESSED, out, 1 + 2 * size, NULL) == 1 + 2 * (size_t)size;
  EC_POINT_free(point);
  EC_GROUP_free(g);
  ERR_clear_error();
  return ok;
}

int apx_ec_compressed(int size, ApxBytes point, void *out) {
  const unsigned char *p = point.bytes;
  if (!curve(size) || point.len < 1 + 2 * (size_t)size) return 0;
  memcpy((char *)out + 1, p + 1, size);
  *(char *)out = 2 + (p[2 * size] & 1);
  return 1;
}

// y <= p - y, that is 2y <= p: "Compact representation of an elliptic curve point", draft-jivsov-ecc-compact.
int apx_ec_is_compact(int size, ApxBytes point) {
  if (!curve(size) || point.len < 1 + 2 * (size_t)size) return 0;
  EC_GROUP *g = EC_GROUP_new_by_curve_name(curve(size));
  BIGNUM *y = BN_bin2bn((const unsigned char *)point.bytes + 1 + size, size, NULL);
  int ok = g && y && BN_lshift1(y, y) == 1 && BN_cmp(y, EC_GROUP_get0_field(g)) <= 0;
  BN_free(y);
  EC_GROUP_free(g);
  return ok;
}

int apx_ec_random(int size, int compact, void *out) {
  if (!curve(size)) return 0;
  EC_GROUP *g = EC_GROUP_new_by_curve_name(curve(size));
  EC_POINT *p = g ? EC_POINT_new(g) : NULL;
  BIGNUM *d = BN_new();
  const BIGNUM *order = g ? EC_GROUP_get0_order(g) : NULL;
  int ok = p && d;
  size_t n = 1 + 2 * size;
  do ok = ok && BN_priv_rand_range(d, order) == 1; while (ok && BN_is_zero(d));
  ok = ok && EC_POINT_mul(g, p, d, NULL, NULL, NULL) == 1 && EC_POINT_point2oct(g, p, POINT_CONVERSION_UNCOMPRESSED, out, n, NULL) == n;
  if (ok && compact && !apx_ec_is_compact(size, (ApxBytes){out, n}))  // the other y belongs to the negated number
    ok = BN_sub(d, order, d) == 1 && EC_POINT_invert(g, p, NULL) == 1 && EC_POINT_point2oct(g, p, POINT_CONVERSION_UNCOMPRESSED, out, n, NULL) == n;
  ok = ok && BN_bn2binpad(d, (unsigned char *)out + n, size) == size;
  BN_clear_free(d);
  EC_POINT_free(p);
  EC_GROUP_free(g);
  return ok;
}

static EVP_PKEY *make_key(int size, ApxBytes key, int private_key) {
  if (!curve(size) || key.len != 1 + (private_key ? 3 : 2) * (size_t)size || *(const unsigned char *)key.bytes != 4) return NULL;
  OSSL_PARAM_BLD *b = OSSL_PARAM_BLD_new();
  EVP_PKEY_CTX *ctx = EVP_PKEY_CTX_new_from_name(NULL, "EC", NULL);
  BIGNUM *d = private_key ? BN_secure_new() : NULL;
  OSSL_PARAM *params = NULL;
  EVP_PKEY *p = NULL;
  if (d) BN_bin2bn((const unsigned char *)key.bytes + 1 + 2 * size, size, d);
  if (b && ctx && OSSL_PARAM_BLD_push_utf8_string(b, OSSL_PKEY_PARAM_GROUP_NAME, OBJ_nid2sn(curve(size)), 0) &&
      OSSL_PARAM_BLD_push_octet_string(b, OSSL_PKEY_PARAM_PUB_KEY, key.bytes, 1 + 2 * size) &&
      (!private_key || (d && OSSL_PARAM_BLD_push_BN_pad(b, OSSL_PKEY_PARAM_PRIV_KEY, d, size))) && (params = OSSL_PARAM_BLD_to_param(b)) &&
      EVP_PKEY_fromdata_init(ctx) == 1 && EVP_PKEY_fromdata(ctx, &p, private_key ? EVP_PKEY_KEYPAIR : EVP_PKEY_PUBLIC_KEY, params) != 1)
    p = NULL;
  OSSL_PARAM_free(params);
  OSSL_PARAM_BLD_free(b);
  EVP_PKEY_CTX_free(ctx);
  BN_clear_free(d);
  return p;
}

size_t apx_ec_signature_der(ApxBytes signature, int to_der, int size, void *out, size_t cap) {
  size_t n = 0;
  if (!curve(size)) return 0;
  if (to_der) {
    ECDSA_SIG *s = ECDSA_SIG_new();
    const unsigned char *p = signature.bytes;
    unsigned char *der = NULL;
    BIGNUM *r = signature.len == 2 * (size_t)size ? BN_bin2bn(p, size, NULL) : NULL, *t = r ? BN_bin2bn(p + size, size, NULL) : NULL;
    if (s && r && t && ECDSA_SIG_set0(s, r, t)) {
      int length = i2d_ECDSA_SIG(s, &der);
      if (length > 0 && (size_t)length <= cap) memcpy(out, der, n = length);
      OPENSSL_free(der);
    } else {
      BN_free(r);
      BN_free(t);
    }
    ECDSA_SIG_free(s);
  } else if (signature.len && signature.len <= LONG_MAX && cap >= 2 * (size_t)size) {
    const unsigned char *p = signature.bytes;
    ECDSA_SIG *s = d2i_ECDSA_SIG(NULL, &p, signature.len);
    if (s && p == (const unsigned char *)signature.bytes + signature.len && !BN_is_negative(ECDSA_SIG_get0_r(s)) && !BN_is_negative(ECDSA_SIG_get0_s(s)) &&
        BN_bn2binpad(ECDSA_SIG_get0_r(s), out, size) == size && BN_bn2binpad(ECDSA_SIG_get0_s(s), (unsigned char *)out + size, size) == size)
      n = 2 * size;
    ECDSA_SIG_free(s);
  }
  ERR_clear_error();
  return n;
}

int apx_ec_sign(int size, ApxBytes key, ApxBytes digest, void *signature) {
  EVP_PKEY *p = make_key(size, key, 1);
  EVP_PKEY_CTX *ctx = p ? EVP_PKEY_CTX_new(p, NULL) : NULL;
  unsigned char der[160];
  size_t n = sizeof der;
  int ok = ctx && EVP_PKEY_sign_init(ctx) == 1 && EVP_PKEY_sign(ctx, der, &n, digest.bytes, digest.len) == 1 &&
           apx_ec_signature_der((ApxBytes){der, n}, 0, size, signature, 2 * size);
  EVP_PKEY_CTX_free(ctx);
  EVP_PKEY_free(p);
  ERR_clear_error();
  return ok;
}

int apx_ec_verify(int size, ApxBytes point, ApxBytes digest, ApxBytes signature) {
  unsigned char der[160];
  size_t n = apx_ec_signature_der(signature, 1, size, der, sizeof der);
  EVP_PKEY *p = n ? make_key(size, point, 0) : NULL;
  EVP_PKEY_CTX *ctx = p ? EVP_PKEY_CTX_new(p, NULL) : NULL;
  int ok = ctx && EVP_PKEY_verify_init(ctx) == 1 && EVP_PKEY_verify(ctx, der, n, digest.bytes, digest.len) == 1;
  EVP_PKEY_CTX_free(ctx);
  EVP_PKEY_free(p);
  ERR_clear_error();
  return ok;
}

static int derive(EVP_PKEY *own, EVP_PKEY *peer, void *secret, size_t size) {
  EVP_PKEY_CTX *ctx = own && peer ? EVP_PKEY_CTX_new(own, NULL) : NULL;
  size_t n = size;
  int ok = ctx && EVP_PKEY_derive_init(ctx) == 1 && EVP_PKEY_derive_set_peer(ctx, peer) == 1 && EVP_PKEY_derive(ctx, secret, &n) == 1 && n == size;
  EVP_PKEY_CTX_free(ctx);
  EVP_PKEY_free(own);
  EVP_PKEY_free(peer);
  ERR_clear_error();
  return ok;
}
int apx_ec_agree(int size, ApxBytes key, ApxBytes point, void *secret) { return derive(make_key(size, key, 1), make_key(size, point, 0), secret, size); }
int apx_x25519(ApxBytes key, ApxBytes point, void *secret) {  // libcrypto refuses the points that give nothing but zeros
  return derive(EVP_PKEY_new_raw_private_key(EVP_PKEY_X25519, NULL, key.bytes, key.len),
                EVP_PKEY_new_raw_public_key(EVP_PKEY_X25519, NULL, point.bytes, point.len), secret, 32);
}
int apx_x25519_public(ApxBytes key, void *out) {
  EVP_PKEY *p = EVP_PKEY_new_raw_private_key(EVP_PKEY_X25519, NULL, key.bytes, key.len);
  size_t n = 32;
  int ok = p && EVP_PKEY_get_raw_public_key(p, out, &n) == 1 && n == 32;
  EVP_PKEY_free(p);
  return ok;
}

// SubjectPublicKeyInfo (RFC 5480) and PKCS #8 (RFC 5958), the latter with the public key inside.
size_t apx_ec_key_der(int size, ApxBytes key, int private_key, void *out, size_t cap) {
  EVP_PKEY *p = make_key(size, key, private_key);
  PKCS8_PRIV_KEY_INFO *info = p && private_key ? EVP_PKEY2PKCS8(p) : NULL;
  unsigned char *der = NULL;
  int n = !p ? 0 : private_key ? info ? i2d_PKCS8_PRIV_KEY_INFO(info, &der) : 0 : i2d_PUBKEY(p, &der);
  size_t length = n > 0 && (size_t)n <= cap ? n : 0;
  if (length) memcpy(out, der, length);
  if (n > 0) OPENSSL_clear_free(der, n);
  PKCS8_PRIV_KEY_INFO_free(info);
  EVP_PKEY_free(p);
  ERR_clear_error();
  return length;
}

// The same, and for a private key also SEC 1's ECPrivateKey (RFC 5915). The curve has to be the one that is asked for.
int apx_ec_key_from_der(int size, ApxBytes der, int private_key, void *out) {
  const unsigned char *p = der.bytes, *end = p + der.len;
  if (!curve(size) || !der.len || der.len > 1 << 16) return 0;
  EVP_PKEY *k = private_key ? d2i_AutoPrivateKey(NULL, &p, der.len) : d2i_PUBKEY(NULL, &p, der.len);
  char group[64] = "";
  size_t n = 0;
  BIGNUM *d = NULL;
  unsigned char number[66], point[MOST];
  int ok = k && p == end && EVP_PKEY_is_a(k, "EC") && EVP_PKEY_get_utf8_string_param(k, OSSL_PKEY_PARAM_GROUP_NAME, group, sizeof group, &n) == 1 &&
           OBJ_txt2nid(group) == curve(size);
  if (ok && private_key) {  // the point is computed: what the file says of it is not to be trusted
    ok = EVP_PKEY_get_bn_param(k, OSSL_PKEY_PARAM_PRIV_KEY, &d) == 1 && BN_bn2binpad(d, number, size) == size &&
         apx_ec_public((ApxBytes){number, size}, out);
    if (ok) memcpy((char *)out + 1 + 2 * size, number, size);
  } else if (ok) {
    ok = EVP_PKEY_get_octet_string_param(k, OSSL_PKEY_PARAM_PUB_KEY, point, sizeof point, &n) == 1 && apx_ec_point(size, (ApxBytes){point, n}, out);
  }
  BN_clear_free(d);
  OPENSSL_cleanse(number, sizeof number);
  EVP_PKEY_free(k);
  ERR_clear_error();
  return ok;
}

int apx_aes_wrap(int wrap, ApxBytes key, ApxBytes data, void *out) {
  const EVP_CIPHER *c = key.len == 16 ? EVP_aes_128_wrap() : key.len == 24 ? EVP_aes_192_wrap() : key.len == 32 ? EVP_aes_256_wrap() : NULL;
  EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
  int n = 0, most = data.len < 1 << 20 ? (int)data.len : 0, ok = 0;
  if (c && ctx && most >= (wrap ? 16 : 24) && most % 8 == 0) {
    EVP_CIPHER_CTX_set_flags(ctx, EVP_CIPHER_CTX_FLAG_WRAP_ALLOW);
    ok = EVP_CipherInit_ex(ctx, c, NULL, key.bytes, NULL, wrap) == 1 && EVP_CipherUpdate(ctx, out, &n, data.bytes, most) == 1 && n == (wrap ? most + 8 : most - 8);
  }
  EVP_CIPHER_CTX_free(ctx);
  ERR_clear_error();
  return ok;
}
