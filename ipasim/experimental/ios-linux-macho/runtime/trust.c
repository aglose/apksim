// Certificate chains for SecTrust (frameworks/Foundation/net/SecTrust.m), checked by libcrypto, which libcurl brings
// along: found at run time, so that nothing here needs its headers.
#include <arpa/inet.h>
#include <curl/curl.h>
#include <dlfcn.h>
#include <pthread.h>
#include <time.h>

#include "host.h"

static void *lib;
static void open_lib(void) {
  lib = dlopen("libcrypto.so.3", RTLD_NOW | RTLD_LOCAL);
  if (!lib) lib = dlopen("libcrypto.so.1.1", RTLD_NOW | RTLD_LOCAL);
}
#define C(result, name, ...) ((result (*)(__VA_ARGS__))dlsym(lib, #name))

enum { PARTIAL_CHAIN = 0x80000, TRUSTED_FIRST = 0x8000, NEVER_CHECK_SUBJECT = 0x20 };
enum { UNSPECIFIED = 1, OTHER_HOST = 62 };  // X509_V_ERR_*

static void *read_certificate(const uint8_t *bytes, size_t length) {
  const unsigned char *p = bytes;
  return C(void *, d2i_X509, void **, const unsigned char **, long)(NULL, &p, (long)length);
}

static void wrong(ApxTrustErrors *e, int code, int depth) {
  if (code <= 0 || code > 127) code = UNSPECIFIED;
  (depth ? e->above : e->own)[code / 64] |= 1ull << code % 64;
}
// libcrypto asks here about every error it finds. It goes on, so that all of them are known.
static __thread ApxTrustErrors *found;
static int note(int ok, void *ctx) {
  if (!ok)
    wrong(found, C(int, X509_STORE_CTX_get_error, void *)(ctx), C(int, X509_STORE_CTX_get_error_depth, void *)(ctx));
  return 1;
}

// What iOS asks of a server's certificate that was issued after June 2019 (support.apple.com/103769). That its key and
// those above it are strong enough is libcrypto's to check, at level 2.
static void check_server(const void *leaf, ApxTrustErrors *e) {
  const time_t since = 1561939200;
  const void *from = C(const void *, X509_get0_notBefore, const void *)(leaf);
  const void *to = C(const void *, X509_get0_notAfter, const void *)(leaf);
  if (C(int, ASN1_TIME_cmp_time_t, const void *, time_t)(from, since) < 0) return;
  if (C(uint32_t, X509_get_extended_key_usage, const void *)(leaf) == UINT32_MAX) wrong(e, APX_TRUST_NO_PURPOSE, 0);
  int days = 0, seconds = 0;
  if (!C(int, ASN1_TIME_diff, int *, int *, const void *, const void *)(&days, &seconds, from, to) || days > 825 ||
      (days == 825 && seconds > 0))
    wrong(e, APX_TRUST_TOO_LONG, 0);
}

static void check_host(void *param, const char *host, ApxTrustErrors *e) {
  uint8_t address[16];
  if (inet_pton(AF_INET, host, address) == 1 || inet_pton(AF_INET6, host, address) == 1) {
    C(int, X509_VERIFY_PARAM_set1_ip_asc, void *, const char *)(param, host);
  } else if (!*host || *host == '.') {  // libcrypto takes the one for any name and the other for all names that end so
    wrong(e, OTHER_HOST, 0);
  } else {
    C(int, X509_VERIFY_PARAM_set1_host, void *, const char *, size_t)(param, host, 0);
    // Since iOS 13 the name must be an alternative name.
    C(void, X509_VERIFY_PARAM_set_hostflags, void *, unsigned)(param, NEVER_CHECK_SUBJECT);
  }
}

int apx_trust_check(const ApxTrust *t, ApxTrustPath *path) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, open_lib);
  *path = (ApxTrustPath){0};
  if (!lib) return 0;
  ApxTrustErrors *errors = &path->errors;
  void *leaf = NULL, *others = C(void *, OPENSSL_sk_new_null, void)(), *store = C(void *, X509_STORE_new, void)();
  void *ctx = C(void *, X509_STORE_CTX_new, void)();
  void (*drop)(void *) = C(void, X509_free, void *);
  const uint8_t *p = t->certificates;
  for (int i = 0; i < t->count; p += t->lengths[i++]) {
    void *c = read_certificate(p, t->lengths[i]);
    if (!i) leaf = c;
    else if (c) C(int, OPENSSL_sk_push, void *, const void *)(others, c);
  }
  p = t->anchors;
  for (int i = 0; i < t->anchor_count; p += t->anchor_lengths[i++]) {
    void *c = read_certificate(p, t->anchor_lengths[i]);
    if (c) C(int, X509_STORE_add_cert, void *, void *)(store, c), drop(c);
  }
  if (t->system) {
    const curl_version_info_data *built = curl_version_info(CURLVERSION_NOW);
    const char *folder = built->capath ? built->capath : "/etc/ssl/certs";
    C(int, X509_STORE_load_locations, void *, const char *, const char *)(store, apx_param("caCert"), folder);
  }
  if (!leaf || !C(int, X509_STORE_CTX_init, void *, void *, void *, void *)(ctx, store, leaf, others)) {
    wrong(errors, APX_TRUST_UNKNOWN, 0);
    goto done;
  }
  void *param = C(void *, X509_STORE_CTX_get0_param, void *)(ctx);
  // An anchor need not be a root.
  C(int, X509_VERIFY_PARAM_set_flags, void *, unsigned long)(param, PARTIAL_CHAIN | TRUSTED_FIRST);
  C(void, X509_VERIFY_PARAM_set_time, void *, time_t)(param, (time_t)t->when);
  if (t->purpose != APX_TRUST_ANY) C(int, X509_VERIFY_PARAM_set_purpose, void *, int)(param, t->purpose);
  if (t->purpose == APX_TRUST_SERVER) {
    C(void, X509_VERIFY_PARAM_set_auth_level, void *, int)(param, 2);
    check_server(leaf, errors);
  }
  if (t->host) check_host(param, t->host, errors);
  C(void, X509_STORE_CTX_set_verify_cb, void *, int (*)(int, void *))(ctx, note);
  found = errors;
  if (C(int, X509_verify_cert, void *)(ctx) != 1) wrong(errors, C(int, X509_STORE_CTX_get_error, void *)(ctx), 0);
  void *built = C(void *, X509_STORE_CTX_get0_chain, void *)(ctx), *below = NULL;
  int n = built ? C(int, OPENSSL_sk_num, const void *)(built) : 0;
  int (*write)(const void *, unsigned char **) = C(int, i2d_X509, const void *, unsigned char **);
  size_t total = 0;
  bool anchored = false;
  // An anchor ends the path: what the peer sent beyond it was not needed. So does one whose key did not sign the one
  // before it: libcrypto goes by the names, and an app that looks for its pinned certificate in here goes by this.
  for (int i = 0; i < n && i < APX_TRUST_CHAIN && !anchored; i++) {
    void *c = C(void *, OPENSSL_sk_value, const void *, int)(built, i);
    void *key = C(void *, X509_get0_pubkey, const void *)(c);
    if (below && (!key || C(int, X509_verify, void *, void *)(below, key) != 1)) break;
    below = c;
    int size = write(c, NULL);
    uint8_t *bigger = size > 0 ? realloc(path->certificates, total + (size_t)size) : NULL;
    if (!bigger) break;
    unsigned char *to = bigger + total;
    write(c, &to);
    path->certificates = bigger, path->lengths[path->count++] = (size_t)size, total += (size_t)size;
    p = t->anchors;
    for (int k = 0; k < t->anchor_count; p += t->anchor_lengths[k++])
      anchored = anchored || (t->anchor_lengths[k] == (size_t)size && !memcmp(p, bigger + total - size, (size_t)size));
  }
  if (!anchored && !t->system) wrong(errors, UNSPECIFIED, 0);
done:
  C(void, X509_STORE_CTX_free, void *)(ctx);
  C(void, X509_STORE_free, void *)(store);
  C(void, OPENSSL_sk_pop_free, void *, void (*)(void *))(others, drop);
  if (leaf) drop(leaf);
  C(void, ERR_clear_error, void)();
  return 1;
}
