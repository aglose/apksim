// RSA keys, PKCS #12 files and the older block ciphers for frameworks/System/Security and CommonCrypto.
#define OPENSSL_SUPPRESS_DEPRECATED  // the ciphers' own functions: those of EVP need a provider that may not be installed
#include "keys.h"
#include <limits.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <openssl/blowfish.h>
#include <openssl/cast.h>
#include <openssl/core_names.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/obj_mac.h>
#include <openssl/pkcs12.h>
#include <openssl/provider.h>
#include <openssl/rc2.h>
#include <openssl/rsa.h>
#include <openssl/x509.h>

enum { MOST_KEY = 1 << 14, MOST_FILE = 16 << 20, MOST_BITS = 8192, MOST_ROUNDS = 10000000, MOST_ITEMS = 1000 };

// ---- RSA ----
static EVP_PKEY *rsa_key(ApxBytes key, int private_key) {
  const unsigned char *p = key.bytes, *end = p + key.len;
  if (!p || !key.len || key.len > MOST_KEY) return NULL;
  EVP_PKEY *k = private_key ? d2i_PrivateKey(EVP_PKEY_RSA, NULL, &p, (long)key.len) : d2i_PublicKey(EVP_PKEY_RSA, NULL, &p, (long)key.len);
  if (k && (p != end || !EVP_PKEY_is_a(k, "RSA") || EVP_PKEY_get_bits(k) > MOST_BITS)) {
    EVP_PKEY_free(k);
    k = NULL;
  }
  return k;
}
static int give(const unsigned char *bytes, size_t n, ApxOut *out) {
  out->len = 0;
  if (!(out->bytes = malloc(n ? n : 1))) return 0;
  memcpy(out->bytes, bytes, n);
  out->len = n;
  return 1;
}
static int written(EVP_PKEY *k, int private_key, ApxOut *out) {
  unsigned char *der = NULL;
  int n = !k ? 0 : private_key ? i2d_PrivateKey(k, &der) : i2d_PublicKey(k, &der), ok = n > 0 && give(der, n, out);
  if (n > 0) OPENSSL_clear_free(der, n);
  return ok;
}

int apx_rsa_random(int bits, ApxOut *out) {
  *out = (ApxOut){0};
  if (bits < 512 || bits > MOST_BITS) return 0;
  EVP_PKEY_CTX *ctx = EVP_PKEY_CTX_new_from_name(NULL, "RSA", NULL);
  EVP_PKEY *k = NULL;
  int ok = ctx && EVP_PKEY_keygen_init(ctx) == 1 && EVP_PKEY_CTX_set_rsa_keygen_bits(ctx, bits) == 1 && EVP_PKEY_generate(ctx, &k) == 1 && written(k, 1, out);
  EVP_PKEY_free(k);
  EVP_PKEY_CTX_free(ctx);
  ERR_clear_error();
  return ok;
}
int apx_rsa_public(ApxBytes private_key, ApxOut *out) {
  *out = (ApxOut){0};
  EVP_PKEY *k = rsa_key(private_key, 1);
  int ok = written(k, 0, out);
  EVP_PKEY_free(k);
  ERR_clear_error();
  return ok;
}

int apx_rsa(int what, int padding, const char *hash, ApxBytes key, ApxBytes data, ApxBytes signature, ApxOut *out) {
  static const int paddings[] = {RSA_NO_PADDING, RSA_PKCS1_PADDING, RSA_PKCS1_PSS_PADDING, RSA_PKCS1_OAEP_PADDING};
  static int (*const begin[])(EVP_PKEY_CTX *) = {EVP_PKEY_sign_init, EVP_PKEY_verify_init, EVP_PKEY_encrypt_init, EVP_PKEY_decrypt_init};
  if (out) *out = (ApxOut){0};
  if (what < 0 || what > APX_RSA_DECRYPT || padding < 0 || padding > APX_RSA_OAEP || data.len > MOST_KEY) return 0;
  EVP_PKEY *k = rsa_key(key, what == APX_RSA_SIGN || what == APX_RSA_DECRYPT);
  EVP_PKEY_CTX *ctx = k ? EVP_PKEY_CTX_new(k, NULL) : NULL;
  const EVP_MD *md = hash ? EVP_get_digestbyname(hash) : NULL;
  const unsigned char *in = data.len ? data.bytes : (const unsigned char *)"";
  size_t size = k ? (size_t)EVP_PKEY_get_size(k) : 0;
  unsigned char *whole = NULL;
  if (padding == APX_RSA_RAW && data.len < size && (whole = OPENSSL_zalloc(size))) {  // a number with fewer digits
    memcpy(whole + size - data.len, in, data.len);
    in = whole;
    data.len = size;
  }
  int ok = ctx && (!hash || md) && begin[what](ctx) == 1 && EVP_PKEY_CTX_set_rsa_padding(ctx, paddings[padding]) == 1;
  if (ok && padding == APX_RSA_OAEP) ok = md && EVP_PKEY_CTX_set_rsa_oaep_md(ctx, md) == 1 && EVP_PKEY_CTX_set_rsa_mgf1_md(ctx, md) == 1;
  else if (ok && md) ok = EVP_PKEY_CTX_set_signature_md(ctx, md) == 1;
  if (ok && padding == APX_RSA_PSS) ok = md && EVP_PKEY_CTX_set_rsa_pss_saltlen(ctx, RSA_PSS_SALTLEN_DIGEST) == 1 && EVP_PKEY_CTX_set_rsa_mgf1_md(ctx, md) == 1;
  if (ok && what == APX_RSA_VERIFY) {
    ok = signature.len && signature.len <= MOST_KEY && EVP_PKEY_verify(ctx, signature.bytes, signature.len, in, data.len) == 1;
  } else if (ok) {
    size_t n = size;
    unsigned char *room = OPENSSL_zalloc(size);
    int (*run)(EVP_PKEY_CTX *, unsigned char *, size_t *, const unsigned char *, size_t) =
        what == APX_RSA_SIGN ? EVP_PKEY_sign : what == APX_RSA_ENCRYPT ? EVP_PKEY_encrypt : EVP_PKEY_decrypt;
    ok = room && out && run(ctx, room, &n, in, data.len) == 1 && n <= size && give(room, n, out);
    OPENSSL_clear_free(room, size);
  }
  OPENSSL_clear_free(whole, whole ? size : 0);
  EVP_PKEY_CTX_free(ctx);
  EVP_PKEY_free(k);
  ERR_clear_error();
  return ok;
}

// ---- PKCS #12 (RFC 7292) ----
// Files of older tools are enciphered with RC2, which is in a module of its own: it is loaded for these files alone.
static OSSL_LIB_CTX *files;
static void open_files(void) {
  files = OSSL_LIB_CTX_new();
  if (!files) return;
  OSSL_PROVIDER_load(files, "default");
  OSSL_PROVIDER_load(files, "legacy");
  ERR_clear_error();
}
typedef struct { const char *password; int length, count, failed; long rounds; apx_p12_item item; void *ctx; } Reading;

// How often a password is hashed is what the file says: all of it together stays below a limit.
static int allowed(Reading *r, const ASN1_INTEGER *rounds) {
  int64_t n = 0;
  if (!rounds || ASN1_INTEGER_get_int64(&n, rounds) != 1 || n < 1 || n > MOST_ROUNDS - r->rounds) return 0;
  r->rounds += (long)n;
  return 1;
}
static int allowed_algorithm(Reading *r, const X509_ALGOR *a) {
  const ASN1_OBJECT *kind;
  const void *value;
  int type, ok = 0;
  if (!a) return 0;
  X509_ALGOR_get0(&kind, &type, &value, a);
  if (type != V_ASN1_SEQUENCE) return 0;
  if (OBJ_obj2nid(kind) == NID_pbes2) {
    PBE2PARAM *p = ASN1_item_unpack(value, ASN1_ITEM_rptr(PBE2PARAM));
    const ASN1_OBJECT *derive = NULL;
    if (p) X509_ALGOR_get0(&derive, &type, &value, p->keyfunc);
    if (derive && OBJ_obj2nid(derive) == NID_id_pbkdf2 && type == V_ASN1_SEQUENCE) {  // not scrypt, which takes memory as the file says
      PBKDF2PARAM *k = ASN1_item_unpack(value, ASN1_ITEM_rptr(PBKDF2PARAM));
      ok = k && allowed(r, k->iter);
      PBKDF2PARAM_free(k);
    }
    PBE2PARAM_free(p);
  } else {
    PBEPARAM *p = ASN1_item_unpack(value, ASN1_ITEM_rptr(PBEPARAM));
    ok = p && allowed(r, p->iter);
    PBEPARAM_free(p);
  }
  return ok;
}

static void tell(Reading *r, int kind, const uint8_t *bytes, size_t n, const PKCS12_SAFEBAG *bag) {
  const ASN1_TYPE *id = PKCS12_SAFEBAG_get0_attr(bag, NID_localKeyID);
  char *label = PKCS12_get_friendlyname((PKCS12_SAFEBAG *)bag);
  const ASN1_OCTET_STRING *s = id && id->type == V_ASN1_OCTET_STRING ? id->value.octet_string : NULL;
  r->item(r->ctx, kind, bytes, n, s ? ASN1_STRING_get0_data(s) : NULL, s ? (size_t)ASN1_STRING_length(s) : 0, label ? label : "");
  OPENSSL_free(label);
}
static void tell_key(Reading *r, const PKCS8_PRIV_KEY_INFO *info, const PKCS12_SAFEBAG *bag) {
  EVP_PKEY *k = EVP_PKCS82PKEY(info);
  ApxOut out = {0};
  uint8_t ec[1 + 3 * 66];
  if (k && EVP_PKEY_is_a(k, "RSA") && EVP_PKEY_get_bits(k) <= MOST_BITS && written(k, 1, &out)) {
    tell(r, APX_P12_RSA, out.bytes, out.len, bag);
    OPENSSL_cleanse(out.bytes, out.len);
  } else if (k && EVP_PKEY_is_a(k, "EC") && written(k, 1, &out)) {
    for (int size = 32; size <= 66; size += size == 32 ? 16 : 18)
      if (apx_ec_key_from_der(size, (ApxBytes){out.bytes, out.len}, 1, ec)) {
        tell(r, APX_P12_EC, ec, 1 + 3 * (size_t)size, bag);
        break;
      }
    OPENSSL_cleanse(ec, sizeof ec);
    OPENSSL_cleanse(out.bytes, out.len);
  }
  free(out.bytes);
  EVP_PKEY_free(k);
}
static void walk(Reading *r, const STACK_OF(PKCS12_SAFEBAG) *bags, int depth) {
  for (int i = 0; !r->failed && i < sk_PKCS12_SAFEBAG_num(bags); i++) {
    const PKCS12_SAFEBAG *bag = sk_PKCS12_SAFEBAG_value(bags, i);
    int kind = PKCS12_SAFEBAG_get_nid(bag);
    if (++r->count > MOST_ITEMS) r->failed = APX_P12_UNREADABLE;
    else if (kind == NID_keyBag) tell_key(r, PKCS12_SAFEBAG_get0_p8inf(bag), bag);
    else if (kind == NID_pkcs8ShroudedKeyBag) {
      const X509_ALGOR *a = NULL;
      X509_SIG_get0(PKCS12_SAFEBAG_get0_pkcs8(bag), &a, NULL);
      PKCS8_PRIV_KEY_INFO *info = allowed_algorithm(r, a) ? PKCS12_decrypt_skey_ex(bag, r->password, r->length, files, NULL) : NULL;
      if (info) tell_key(r, info, bag);
      else r->failed = APX_P12_UNREADABLE;  // the password was right before
      PKCS8_PRIV_KEY_INFO_free(info);
    } else if (kind == NID_certBag && PKCS12_SAFEBAG_get_bag_nid(bag) == NID_x509Certificate) {
      X509 *c = PKCS12_SAFEBAG_get1_cert(bag);
      unsigned char *der = NULL;
      int n = c ? i2d_X509(c, &der) : 0;
      if (n > 0) tell(r, APX_P12_CERTIFICATE, der, n, bag);
      else r->failed = APX_P12_UNREADABLE;
      OPENSSL_free(der);
      X509_free(c);
    } else if (kind == NID_safeContentsBag && depth < 4) {
      walk(r, PKCS12_SAFEBAG_get0_safes(bag), depth + 1);
    }
  }
}
int apx_p12_read(ApxBytes file, const char *password, apx_p12_item item, void *ctx) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, open_files);
  const unsigned char *p = file.bytes;
  if (!files || !file.len || file.len > MOST_FILE) return APX_P12_UNREADABLE;
  PKCS12 *f = PKCS12_init_ex(NID_pkcs7_data, files, NULL);
  STACK_OF(PKCS7) *safes = NULL;
  Reading r = {.password = password, .length = password ? (int)strnlen(password, 1 << 16) : 0, .item = item, .ctx = ctx, .failed = APX_P12_UNREADABLE};
  const ASN1_INTEGER *rounds = NULL;
  if (!f || !d2i_PKCS12(&f, &p, (long)file.len)) {
    f = NULL;  // it was freed
    goto done;
  }
  if (!PKCS12_mac_present(f)) goto done;  // signed with a key instead: not read
  PKCS12_get0_mac(NULL, NULL, NULL, &rounds, f);
  if (rounds && !allowed(&r, rounds)) goto done;  // none: once
  if (PKCS12_verify_mac(f, r.password, r.length) != 1) {
    // No password at all is written in two ways: as an empty text, and as nothing.
    if (r.length || PKCS12_verify_mac(f, r.password ? NULL : "", 0) != 1) {
      r.failed = APX_P12_PASSWORD;
      goto done;
    }
    r.password = r.password ? NULL : "";
  }
  if (!(safes = PKCS12_unpack_authsafes(f))) goto done;
  r.failed = 0;
  for (int i = 0; !r.failed && i < sk_PKCS7_num(safes); i++) {
    PKCS7 *safe = sk_PKCS7_value(safes, i);
    STACK_OF(PKCS12_SAFEBAG) *bags = NULL;
    if (PKCS7_type_is_data(safe)) bags = PKCS12_unpack_p7data(safe);
    else if (PKCS7_type_is_encrypted(safe) && safe->d.encrypted && safe->d.encrypted->enc_data && allowed_algorithm(&r, safe->d.encrypted->enc_data->algorithm))
      bags = PKCS12_unpack_p7encdata(safe, r.password, r.length);
    if (bags) walk(&r, bags, 0);
    else r.failed = APX_P12_UNREADABLE;
    sk_PKCS12_SAFEBAG_pop_free(bags, PKCS12_SAFEBAG_free);
  }
done:
  sk_PKCS7_pop_free(safes, PKCS7_free);
  PKCS12_free(f);
  ERR_clear_error();
  return r.failed;
}

// ---- CAST (RFC 2144), RC2 (RFC 2268), Blowfish ----
typedef struct { int kind; union { CAST_KEY cast; RC2_KEY rc2; BF_KEY blowfish; } key; } Cipher;
void *apx_cipher_new(int kind, ApxBytes key, int bits) {
  Cipher *c = calloc(1, sizeof *c);
  if (!c) return NULL;
  c->kind = kind;
  if (kind == APX_CIPHER_CAST) CAST_set_key(&c->key.cast, (int)key.len, key.bytes);
  else if (kind == APX_CIPHER_RC2) RC2_set_key(&c->key.rc2, (int)key.len, key.bytes, bits > 0 && bits <= 1024 ? bits : (int)key.len * 8);
  else BF_set_key(&c->key.blowfish, (int)key.len, key.bytes);
  return c;
}
void apx_cipher_block(const void *cipher, int decrypt, const uint8_t *in, uint8_t *out) {
  Cipher *c = (Cipher *)cipher;
  if (c->kind == APX_CIPHER_CAST) CAST_ecb_encrypt(in, out, &c->key.cast, !decrypt);
  else if (c->kind == APX_CIPHER_RC2) RC2_ecb_encrypt(in, out, &c->key.rc2, !decrypt);
  else BF_ecb_encrypt(in, out, &c->key.blowfish, !decrypt);
}
void apx_cipher_free(void *cipher) {
  if (cipher) OPENSSL_cleanse(cipher, sizeof(Cipher));
  free(cipher);
}
