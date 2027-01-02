// HTTP(S) for NSURLSession, on libcurl. Redirects, cookies, the cache and the callbacks' order are Foundation's business
// (frameworks/Foundation/net). TLS is always verified: against the system's CAs and the one of --ios-ca-cert.
#include <curl/curl.h>
#include <errno.h>
#include <fcntl.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/ssl.h>
#include <openssl/x509v3.h>
#include <poll.h>
#include <strings.h>
#include <unistd.h>

#include "host.h"
#include "websocket.h"

enum { TIMED_OUT = -1001, OFFLINE = -1009, CANCELLED = -999, LOST = -1005 };

// Idle multi handles: each keeps its connections open for the next request, and its loaded CA store.
typedef struct Pooled { struct Pooled *next; CURLM *multi; double since; int64_t key; } Pooled;
static Pooled *pool;
static CURLSH *share;  // DNS and TLS sessions
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER, share_locks[CURL_LOCK_DATA_LAST];

static void share_lock(CURL *h, curl_lock_data d, curl_lock_access a, void *u) { (void)h, (void)a, (void)u; pthread_mutex_lock(&share_locks[d]); }
static void share_unlock(CURL *h, curl_lock_data d, void *u) { (void)h, (void)u; pthread_mutex_unlock(&share_locks[d]); }
static void init(void) {
  curl_global_init(CURL_GLOBAL_DEFAULT);
  for (int i = 0; i < CURL_LOCK_DATA_LAST; i++) pthread_mutex_init(&share_locks[i], NULL);
  share = curl_share_init();
  curl_share_setopt(share, CURLSHOPT_LOCKFUNC, share_lock);
  curl_share_setopt(share, CURLSHOPT_UNLOCKFUNC, share_unlock);
  curl_share_setopt(share, CURLSHOPT_SHARE, CURL_LOCK_DATA_DNS);
  curl_share_setopt(share, CURLSHOPT_SHARE, CURL_LOCK_DATA_SSL_SESSION);
}
static CURLM *take_multi(int64_t key) {
  pthread_mutex_lock(&lock);
  Pooled **at = &pool;
  while (*at && (*at)->key != key) at = &(*at)->next;
  Pooled *p = *at;
  if (p) *at = p->next;
  pthread_mutex_unlock(&lock);
  CURLM *m = p ? p->multi : curl_multi_init();
  free(p);
  return m;
}
static void give_multi(CURLM *m, int64_t key) {
  Pooled *p = malloc(sizeof *p);
  *p = (Pooled){NULL, m, apx_now(), key};
  pthread_mutex_lock(&lock);
  p->next = pool;
  pool = p;
  Pooled **tail = &pool, *old = NULL;  // the ones nobody needed for a while
  for (int n = 0; *tail && n < 8 && p->since - (*tail)->since < 60; n++) tail = &(*tail)->next;
  old = *tail;
  *tail = NULL;
  pthread_mutex_unlock(&lock);
  while (old) {
    Pooled *next = old->next;
    curl_multi_cleanup(old->multi);
    free(old);
    old = next;
  }
}

typedef struct {
  const ApxHttpRequest *req;
  const ApxHttpStream *s;
  CURL *curl;
  char *head;       // header lines of the response being received
  size_t head_len, head_cap;
  int status, stopped, responded, digest, refused;  // refused: the server's certificate, by the app
  int trusted, nobody;  // trust was asked already; the server wanted an identity and got none
  curl_off_t up, down;
  size_t body_pos;
  double active;    // when something last moved
} Transfer;

static int check(Transfer *t, int stop) {
  t->active = apx_now();  // time spent in a callback is not the network's
  if (stop) t->stopped = 1;
  return stop;
}
static int respond(Transfer *t) {
  if (t->responded || !t->head) return 0;
  t->responded = 1;
  while (t->head_len && t->head[t->head_len - 1] == '\n') t->head[--t->head_len] = 0;
  return t->s->response ? check(t, t->s->response(t->s->ctx, t->status, t->head)) : 0;
}
static int report_sent(Transfer *t, curl_off_t up) {
  if (up <= t->up) return 0;
  t->up = up;
  int64_t total = t->req->body ? (int64_t)t->req->body_len : t->s->read ? t->s->read_len : 0;
  return t->s->sent ? check(t, t->s->sent(t->s->ctx, up, total)) : 0;
}

static size_t on_header(char *p, size_t size, size_t n, void *u) {
  Transfer *t = u;
  n *= size;
  size_t len = n;
  while (len && (p[len - 1] == '\n' || p[len - 1] == '\r')) len--;
  if (!strncasecmp(p, "HTTP/", 5) && !(t->head_len && t->responded)) {  // a new response: after a 1xx, or during digest
    long code = 0;
    curl_easy_getinfo(t->curl, CURLINFO_RESPONSE_CODE, &code);
    const char *sp = memchr(p, ' ', len);
    t->status = sp ? atoi(sp + 1) : (int)code;
    t->head_len = 0;
  }
  if (!len) {
    if (t->status < 200 || (t->digest && t->status == 401)) return n;
    curl_off_t up = 0;
    curl_easy_getinfo(t->curl, CURLINFO_SIZE_UPLOAD_T, &up);
    return report_sent(t, up) || respond(t) ? 0 : n;
  }
  if (t->responded) return n;  // trailers
  if (t->head_len + len + 2 > t->head_cap) t->head = realloc(t->head, t->head_cap = (t->head_cap + len + 2) * 2);
  memcpy(t->head + t->head_len, p, len);
  t->head_len += len;
  t->head[t->head_len++] = '\n';
  t->head[t->head_len] = 0;
  return n;
}
static size_t on_data(char *p, size_t size, size_t n, void *u) {
  Transfer *t = u;
  n *= size;
  if (respond(t)) return 0;
  return t->s->data && check(t, t->s->data(t->s->ctx, (const uint8_t *)p, n)) ? 0 : n;
}
static size_t on_read(char *to, size_t size, size_t n, void *u) {
  Transfer *t = u;
  n *= size;
  if (!t->req->body) {
    int64_t got = t->s->read(t->s->ctx, (uint8_t *)to, n);
    t->active = apx_now();
    return got < 0 ? CURL_READFUNC_ABORT : (size_t)got;
  }
  size_t left = t->req->body_len - t->body_pos;
  if (n > left) n = left;
  memcpy(to, t->req->body + t->body_pos, n);
  t->body_pos += n;
  return n;
}
static int on_seek(void *u, curl_off_t to, int origin) {  // to send the body again on another connection
  Transfer *t = u;
  if (!t->req->body || origin != SEEK_SET) return CURL_SEEKFUNC_CANTSEEK;
  t->body_pos = to;
  return CURL_SEEKFUNC_OK;
}
static int on_progress(void *u, curl_off_t dt, curl_off_t down, curl_off_t ut, curl_off_t up) {
  (void)dt, (void)ut;
  Transfer *t = u;
  if (down != t->down) t->down = down, t->active = apx_now();
  return report_sent(t, up);
}
static int certificates(const struct curl_certinfo *info, const char *pem[16]) {
  int count = 0;
  for (int i = 0; info && i < info->num_of_certs && count < 16; i++)
    for (struct curl_slist *l = info->certinfo[i]; l; l = l->next)
      if (!strncmp(l->data, "Cert:", 5)) { pem[count++] = l->data + 5; break; }
  return count;
}

// ---- Who this side is ----
static int use_identity(SSL *ssl, const ApxIdentity *own) {
  int ok = own->count > 0;
  const uint8_t *at = own->certificates;
  for (int i = 0; ok && i < own->count; at += own->lengths[i++]) {
    const unsigned char *p = at;
    X509 *c = d2i_X509(NULL, &p, (long)own->lengths[i]);
    ok = c && (i ? SSL_add1_chain_cert(ssl, c) : SSL_use_certificate(ssl, c)) == 1;
    X509_free(c);
  }
  const unsigned char *p = own->key;
  EVP_PKEY *key = ok ? d2i_AutoPrivateKey(NULL, &p, (long)own->key_len) : NULL;
  ok = key && SSL_use_PrivateKey(ssl, key) == 1 && SSL_check_private_key(ssl) == 1;
  EVP_PKEY_free(key);
  ERR_clear_error();
  return ok;
}
static int is_its_host(Transfer *t, X509 *certificate) {
  char *url = NULL, *host = NULL;
  int ok = 0;
  CURLU *parts = curl_url();
  curl_easy_getinfo(t->curl, CURLINFO_EFFECTIVE_URL, &url);
  if (certificate && parts && url && !curl_url_set(parts, CURLUPART_URL, url, 0) && !curl_url_get(parts, CURLUPART_HOST, &host, 0)) {
    size_t n = strlen(host);
    if (n && host[n - 1] == (*host == '[' ? ']' : '.')) host[n - 1] = 0;
    ok = X509_check_ip_asc(certificate, host + (*host == '['), 0) == 1 ||
         X509_check_host(certificate, host, 0, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS, NULL) == 1;
  }
  curl_free(host);
  curl_url_cleanup(parts);
  ERR_clear_error();
  return ok;
}
// libssl asks here before it answers a server that wants a certificate. The app has to have taken the server's by then: an identity is not for anyone.
static int on_identity(SSL *ssl, void *u) {
  Transfer *t = u;
  // libcurl looks at the name after the handshake, and ends a connection to another host then. That one learns nothing of who this is.
  if (!t->s->unverified && !is_its_host(t, SSL_get0_peer_certificate(ssl))) return 1;
  if (t->s->trust && !t->trusted) {
    STACK_OF(X509) *chain = SSL_get_peer_cert_chain(ssl);
    BIO *texts[16];
    const char *pem[16];
    int count = 0;
    for (; count < 16 && count < sk_X509_num(chain); count++) {
      char *text = NULL;
      texts[count] = BIO_new(BIO_s_mem());
      PEM_write_bio_X509(texts[count], sk_X509_value(chain, count));
      BIO_write(texts[count], "", 1);
      BIO_get_mem_data(texts[count], &text);
      pem[count] = text;
    }
    t->trusted = 1;
    t->refused = count ? check(t, t->s->trust(t->s->ctx, pem, count)) : 1;
    while (count) BIO_free(texts[--count]);
    if (t->refused) return 0;
  }
  const STACK_OF(X509_NAME) *names = SSL_get0_peer_CA_list(ssl);
  uint8_t *der[64];
  size_t lengths[64];
  int count = 0;
  for (int i = 0; i < sk_X509_NAME_num(names) && count < 64; i++) {
    unsigned char *one = NULL;
    int n = i2d_X509_NAME(sk_X509_NAME_value(names, i), &one);
    if (n > 0) der[count] = one, lengths[count++] = (size_t)n;
  }
  ApxIdentity own = {0};
  int stop = check(t, t->s->identity(t->s->ctx, (const uint8_t *const *)der, lengths, count, &own));
  while (count) OPENSSL_free(der[--count]);
  t->nobody = !own.count;
  return !stop && (!own.count || use_identity(ssl, &own));
}
static CURLcode on_context(CURL *curl, void *context, void *u) {
  (void)curl;
  Transfer *t = u;
  t->trusted = t->nobody = 0;  // this is a new connection, maybe to somebody else than the one before
  SSL_CTX_set_cert_cb(context, on_identity, u);
  // The connection outlives this request, and must not ask it again. UNDOCUMENTED: a server cannot ask for an identity after the handshake.
  SSL_CTX_set_options(context, SSL_OP_NO_RENEGOTIATION);
  SSL_CTX_set_post_handshake_auth(context, 0);
  return CURLE_OK;
}

static int on_connected(void *u, char *ip, char *local, int port, int lport) {
  (void)ip, (void)local, (void)port, (void)lport;
  Transfer *t = u;
  curl_off_t handshake = 0;
  struct curl_certinfo *info = NULL;
  curl_easy_getinfo(t->curl, CURLINFO_APPCONNECT_TIME_T, &handshake);
  curl_easy_getinfo(t->curl, CURLINFO_CERTINFO, &info);
  if (!handshake && t->s->unverified) {  // only a connection that is open since trust accepted it goes without
    long made = 1;
    curl_easy_getinfo(t->curl, CURLINFO_NUM_CONNECTS, &made);
    if (made) return CURL_PREREQFUNC_ABORT;
  }
  if (!handshake || t->trusted || (!info && !t->s->unverified)) return CURL_PREREQFUNC_OK;
  const char *pem[16];
  int count = certificates(info, pem);
  t->refused = !count && t->s->unverified ? 1 : check(t, t->s->trust(t->s->ctx, pem, count));
  return t->refused ? CURL_PREREQFUNC_ABORT : CURL_PREREQFUNC_OK;
}

static int code_of(CURLcode c, long verify) {
  switch (c) {
    case CURLE_OK: return 0;
    case CURLE_URL_MALFORMAT: return -1000;
    case CURLE_COULDNT_RESOLVE_HOST: return -1003;
    case CURLE_COULDNT_RESOLVE_PROXY: case CURLE_COULDNT_CONNECT: case CURLE_PROXY: return -1004;
    case CURLE_OPERATION_TIMEDOUT: return TIMED_OUT;
    case CURLE_TOO_MANY_REDIRECTS: return -1007;
    case CURLE_PEER_FAILED_VERIFICATION: return verify == 10 ? -1201 : verify == 9 ? -1204 : -1202;  // X509_V_ERR_*
    case CURLE_SSL_CERTPROBLEM: return -1206;
    case CURLE_SSL_CONNECT_ERROR: case CURLE_SSL_CIPHER: case CURLE_USE_SSL_FAILED: case CURLE_SSL_ISSUER_ERROR: return -1200;
    case CURLE_SSL_CACERT_BADFILE: return -1202;
    case CURLE_WRITE_ERROR: case CURLE_ABORTED_BY_CALLBACK: return CANCELLED;
    case CURLE_BAD_CONTENT_ENCODING: return -1015;
    case CURLE_WEIRD_SERVER_REPLY: case CURLE_UNSUPPORTED_PROTOCOL: return -1017;  // the latter: no status line
    case CURLE_GOT_NOTHING: case CURLE_RECV_ERROR: case CURLE_SEND_ERROR: case CURLE_PARTIAL_FILE: case CURLE_SEND_FAIL_REWIND:
    case CURLE_HTTP2: case CURLE_HTTP2_STREAM: return LOST;
    default: return -1;
  }
}

static bool has_header(const char *const *headers, const char *name, const char **value) {
  size_t n = strlen(name);
  for (; headers && *headers; headers++) {
    if (strncasecmp(*headers, name, n) || (*headers)[n] != ':') continue;
    if (value) *value = *headers + n + 1 + strspn(*headers + n + 1, " ");
    return true;
  }
  return false;
}

// CAs one by one from the system's hashed folder: the whole bundle would be parsed for every new connection.
static void trust_anchors(CURL *curl) {
  const curl_version_info_data *built = curl_version_info(CURLVERSION_NOW);
  const char *ca = apx_param("caCert");
  curl_easy_setopt(curl, CURLOPT_CAPATH, built->capath ? built->capath : "/etc/ssl/certs");
  if (ca) curl_easy_setopt(curl, CURLOPT_CAINFO, ca);
}

// Without either, curl follows the environment's http_proxy, HTTPS_PROXY and no_proxy.
static void proxies(CURL *curl, const char *of_session) {
  const char *proxy = apx_param("proxy");
  if (!proxy || !*proxy) proxy = of_session;
  if (!proxy || !*proxy) return;
  curl_easy_setopt(curl, CURLOPT_PROXY, proxy);
  curl_easy_setopt(curl, CURLOPT_NOPROXY, "");
}

int apx_http_stream(const ApxHttpRequest *req, const ApxHttpStream *s, volatile int *cancel, char *text, size_t cap) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, init);
  if (text && cap) *text = 0;
  const char *offline = apx_param("noNetwork"), *v;
  if (offline && !strcmp(offline, "1")) return OFFLINE;
  Transfer t = {.req = req, .s = s, .curl = curl_easy_init(), .digest = s->user != NULL, .active = apx_now()};
  char message[CURL_ERROR_SIZE] = "";
  struct curl_slist *headers = NULL;
  double start = t.active, timeout = req->timeout > 0 ? req->timeout : 60;
  bool has_body = req->body || s->read;
#define SET(option, value) curl_easy_setopt(t.curl, CURLOPT_##option, value)
  SET(URL, req->url);
  SET(NOSIGNAL, 1L);
  SET(SHARE, share);
  SET(ERRORBUFFER, message);
  SET(PROTOCOLS_STR, "http,https");
  SET(PATH_AS_IS, 1L);
  SET(CONNECTTIMEOUT_MS, (long)(timeout * 1000));
  SET(SUPPRESS_CONNECT_HEADERS, 1L);
  if (req->follow_redirects) {
    SET(FOLLOWLOCATION, 1L);
    SET(MAXREDIRS, 20L);
  }
  trust_anchors(t.curl);
  proxies(t.curl, s->proxy);

  if (!strcasecmp(req->method, "HEAD")) SET(NOBODY, 1L);
  else if (has_body) {
    int64_t len = req->body ? (int64_t)req->body_len : s->read_len;
    SET(POST, 1L);
    SET(READFUNCTION, on_read);
    SET(READDATA, &t);
    SET(SEEKFUNCTION, on_seek);
    SET(SEEKDATA, &t);
    SET(POSTFIELDSIZE_LARGE, (curl_off_t)len);
    if (len < 0) headers = curl_slist_append(headers, "Transfer-Encoding: chunked");
    if (strcmp(req->method, "POST")) SET(CUSTOMREQUEST, req->method);
  } else SET(CUSTOMREQUEST, req->method);
  if (!has_header(req->headers, "Content-Type", NULL)) headers = curl_slist_append(headers, "Content-Type:");  // not curl's own
  headers = curl_slist_append(headers, "Expect:");
  SET(ACCEPT_ENCODING, has_header(req->headers, "Accept-Encoding", &v) ? v : !strncasecmp(req->url, "https:", 6) ? "gzip, deflate, br" : "gzip, deflate");
  for (const char *const *h = req->headers; h && *h; h++) {
    if (!strncasecmp(*h, "Accept-Encoding:", 16) || !strncasecmp(*h, "Content-Length:", 15)) continue;
    const char *colon = strchr(*h, ':');
    if (colon && !colon[1 + strspn(colon + 1, " ")]) {  // curl's spelling of a header without a value
      char *empty = strdup(*h);
      empty[colon - *h] = ';';
      empty[colon - *h + 1] = 0;
      headers = curl_slist_append(headers, empty);
      free(empty);
    } else headers = curl_slist_append(headers, *h);
  }
  SET(HTTPHEADER, headers);
  if (s->user) {
    SET(HTTPAUTH, (long)CURLAUTH_DIGEST);
    SET(USERNAME, s->user);
    SET(PASSWORD, s->password ? s->password : "");
  }

  SET(HEADERFUNCTION, on_header);
  SET(HEADERDATA, &t);
  SET(WRITEFUNCTION, on_data);
  SET(WRITEDATA, &t);
  SET(NOPROGRESS, 0L);
  SET(XFERINFOFUNCTION, on_progress);
  SET(XFERINFODATA, &t);
  if (s->trust) {
    SET(CERTINFO, 1L);
    SET(SSL_SESSIONID_CACHE, 0L);  // a resumed session brings no certificates
    SET(PREREQFUNCTION, on_connected);
    SET(PREREQDATA, &t);
    if (s->unverified) {
      SET(SSL_VERIFYPEER, 0L);
      SET(SSL_VERIFYHOST, 0L);
    }
  }

  if (s->identity) {
    SET(SSL_CTX_FUNCTION, on_context);
    SET(SSL_CTX_DATA, &t);
  }

  CURLM *multi = take_multi(s->connections);
  curl_multi_add_handle(multi, t.curl);
  int error = 0, running = 1;
  CURLcode done = CURLE_OK;
  while (!error) {
    if (curl_multi_perform(multi, &running)) { error = -1; break; }
    CURLMsg *m;
    int left;
    bool finished = false;
    while ((m = curl_multi_info_read(multi, &left))) if (m->msg == CURLMSG_DONE) done = m->data.result, finished = true;
    if (finished) break;
    if (cancel && *cancel) error = CANCELLED;
    else if (offline && *offline == '1') error = LOST;
    else if (apx_now() - t.active > timeout || (s->resource_timeout > 0 && apx_now() - start > s->resource_timeout)) error = TIMED_OUT;
    else curl_multi_poll(multi, NULL, 0, 50, NULL);  // 50 ms: how soon a cancel is noticed
    offline = apx_param("noNetwork");
  }
  long verify = 0;
  curl_easy_getinfo(t.curl, CURLINFO_SSL_VERIFYRESULT, &verify);
  if (!error) error = t.stopped ? CANCELLED : code_of(done, verify);
  if (done == CURLE_SSL_CLIENTCERT) error = -1205;
  if (t.nobody && !t.stopped && !t.responded && (error == -1205 || error == -1200 || error == LOST)) error = -1206;
  if (!error && respond(&t)) error = CANCELLED;  // a response without a body, in digest mode
  if (error && text && cap) snprintf(text, cap, "%s", *message ? message : curl_easy_strerror(done));
  curl_multi_remove_handle(multi, t.curl);
  curl_easy_cleanup(t.curl);
  curl_slist_free_all(headers);
  // libcurl keeps a connection open whose request it never sent, and does not ask about it again.
  if (t.refused) curl_multi_cleanup(multi);
  else give_multi(multi, s->connections);
  free(t.head);
  return error;
}

// ---- TLS for a socket that somebody else connected ----
struct ApxTls { CURL *curl; int fd; SSL *ssl; };  // curl for a client, ssl for a server
static curl_socket_t same_socket(void *fd, curlsocktype purpose, struct curl_sockaddr *address) { (void)purpose, (void)address; return (int)(intptr_t)fd; }
static int is_connected(void *u, curl_socket_t fd, curlsocktype purpose) { (void)u, (void)fd, (void)purpose; return CURL_SOCKOPT_ALREADY_CONNECTED; }
static int leave_open(void *u, curl_socket_t fd) { (void)u, (void)fd; return 0; }
static CURLcode own_context(CURL *curl, void *context, void *own) {
  (void)curl;
  SSL *ssl = SSL_new(context);  // the way to try an identity that was given
  int ok = ssl && use_identity(ssl, own);
  if (ok) {
    STACK_OF(X509) *chain = NULL;
    SSL_get0_chain_certs(ssl, &chain);
    ok = SSL_CTX_use_certificate(context, SSL_get_certificate(ssl)) == 1 && SSL_CTX_set1_chain(context, chain) == 1 && SSL_CTX_use_PrivateKey(context, SSL_get_privatekey(ssl)) == 1;
  }
  SSL_free(ssl);
  return ok ? CURLE_OK : CURLE_SSL_CERTPROBLEM;
}
ApxTls *apx_tls_open(int fd, const char *peer, int verify, int timeout_ms, void (*chain)(void *ctx, const char *const *pem, int count), void *ctx, int *error) {
  return apx_tls_open_as(NULL, fd, peer, verify, timeout_ms, chain, ctx, error);
}
ApxTls *apx_tls_open_as(const ApxIdentity *own, int fd, const char *peer, int verify, int timeout_ms, void (*chain)(void *ctx, const char *const *pem, int count), void *ctx, int *error) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, init);
  CURL *c = curl_easy_init();
  char url[400];
  snprintf(url, sizeof url, strchr(peer, ':') ? "https://[%s]/" : "https://%s/", peer);
  curl_easy_setopt(c, CURLOPT_URL, url);
  struct curl_slist *nowhere = curl_slist_append(NULL, "::127.0.0.1:1");  // so that the name is only looked at in the certificate
  curl_easy_setopt(c, CURLOPT_CONNECT_TO, nowhere);
  curl_easy_setopt(c, CURLOPT_PROXY, "");
  curl_easy_setopt(c, CURLOPT_NOSIGNAL, 1L);
  curl_easy_setopt(c, CURLOPT_CONNECT_ONLY, 1L);
  curl_easy_setopt(c, CURLOPT_SSL_ENABLE_ALPN, 0L);
  curl_easy_setopt(c, CURLOPT_CONNECTTIMEOUT_MS, (long)timeout_ms);
  curl_easy_setopt(c, CURLOPT_OPENSOCKETFUNCTION, same_socket);
  curl_easy_setopt(c, CURLOPT_OPENSOCKETDATA, (void *)(intptr_t)fd);
  curl_easy_setopt(c, CURLOPT_SOCKOPTFUNCTION, is_connected);
  curl_easy_setopt(c, CURLOPT_CLOSESOCKETFUNCTION, leave_open);
  curl_easy_setopt(c, CURLOPT_CERTINFO, 1L);
  curl_easy_setopt(c, CURLOPT_SSL_SESSIONID_CACHE, 0L);  // a resumed session brings no certificates
  trust_anchors(c);
  if (own && own->count) {
    curl_easy_setopt(c, CURLOPT_SSL_CTX_FUNCTION, own_context);
    curl_easy_setopt(c, CURLOPT_SSL_CTX_DATA, (void *)own);
  }
  if (!verify) curl_easy_setopt(c, CURLOPT_SSL_VERIFYPEER, 0L);
  if (verify < 2) curl_easy_setopt(c, CURLOPT_SSL_VERIFYHOST, 0L);
  CURLcode done = curl_easy_perform(c);
  struct curl_certinfo *info = NULL;
  long result = 0;
  curl_easy_getinfo(c, CURLINFO_CERTINFO, &info);
  curl_easy_getinfo(c, CURLINFO_SSL_VERIFYRESULT, &result);
  const char *pem[16];
  int count = certificates(info, pem);
  if (count && chain) chain(ctx, pem, count);
  curl_easy_setopt(c, CURLOPT_CONNECT_TO, NULL);
  curl_slist_free_all(nowhere);
  *error = code_of(done, result);
  if (done) {
    curl_easy_cleanup(c);
    return NULL;
  }
  ApxTls *tls = malloc(sizeof *tls);
  *tls = (ApxTls){c, fd, NULL};
  return tls;
}
ApxTls *apx_tls_accept(const ApxIdentity *own, int fd, int timeout_ms) {
  SSL_CTX *context = SSL_CTX_new(TLS_server_method());
  SSL *ssl = context ? SSL_new(context) : NULL;
  SSL_CTX_free(context);
  double until = apx_now() + timeout_ms / 1000.0;
  int done = 0, wants = SSL_ERROR_SSL;
  if (ssl && use_identity(ssl, own) && SSL_set_fd(ssl, fd) == 1) {
    SSL_set_min_proto_version(ssl, TLS1_2_VERSION);
    SSL_set_options(ssl, SSL_OP_IGNORE_UNEXPECTED_EOF | SSL_OP_NO_RENEGOTIATION);
    SSL_set_mode(ssl, SSL_MODE_ENABLE_PARTIAL_WRITE | SSL_MODE_ACCEPT_MOVING_WRITE_BUFFER);
    for (;;) {
      ERR_clear_error();
      if ((done = SSL_accept(ssl)) == 1) break;
      wants = SSL_get_error(ssl, done);
      double left = until - apx_now();
      struct pollfd p = {fd, wants == SSL_ERROR_WANT_WRITE ? POLLOUT : POLLIN, 0};
      if ((wants != SSL_ERROR_WANT_READ && wants != SSL_ERROR_WANT_WRITE) || left <= 0 || poll(&p, 1, (int)(left * 1000) + 1) < 0) break;
    }
  }
  ERR_clear_error();
  ApxTls *tls = done == 1 ? malloc(sizeof *tls) : NULL;
  if (tls) *tls = (ApxTls){NULL, fd, ssl};
  else SSL_free(ssl);
  return tls;
}
static long ssl_moved(SSL *ssl, int n) {
  int what = n > 0 ? SSL_ERROR_NONE : SSL_get_error(ssl, n);
  ERR_clear_error();
  return n > 0 ? n : what == SSL_ERROR_ZERO_RETURN ? 0 : what == SSL_ERROR_WANT_READ || what == SSL_ERROR_WANT_WRITE ? -1 : -2;
}
static long moved(CURLcode c, size_t n) { return c == CURLE_OK ? (long)n : c == CURLE_AGAIN ? -1 : -2; }
long apx_tls_send(ApxTls *tls, const void *bytes, size_t n) {
  size_t done = 0;
  if (tls->ssl) return ssl_moved(tls->ssl, SSL_write(tls->ssl, bytes, n > 1 << 30 ? 1 << 30 : (int)n));
  return moved(curl_easy_send(tls->curl, bytes, n, &done), done);
}
long apx_tls_recv(ApxTls *tls, void *bytes, size_t n) {
  size_t done = 0;
  if (tls->ssl) return ssl_moved(tls->ssl, SSL_read(tls->ssl, bytes, n > 1 << 30 ? 1 << 30 : (int)n));
  return moved(curl_easy_recv(tls->curl, bytes, n, &done), done);
}
void apx_tls_close(ApxTls *tls) {
  if (tls && tls->ssl) {
    SSL_shutdown(tls->ssl);
    ERR_clear_error();
    SSL_free(tls->ssl);
  } else if (tls) curl_easy_cleanup(tls->curl);
  free(tls);
}

// ---- A connection that is a web socket's after its first request ----
static int stop_when_told(void *cancel, curl_off_t a, curl_off_t b, curl_off_t c, curl_off_t d) {
  (void)a, (void)b, (void)c, (void)d;
  return cancel && *(volatile int *)cancel;
}
int apx_tls_socket(ApxTls *tls) { return tls->fd; }
ApxTls *apx_ws_open(const ApxHttpRequest *req, const ApxHttpStream *s, volatile int *cancel, char *text, size_t cap, int *error) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, init);
  const char *offline = apx_param("noNetwork");
  char message[CURL_ERROR_SIZE] = "", key[25], accept[29], got[64];
  double timeout = req->timeout > 0 ? req->timeout : 60, start = apx_now();
  if (text && cap) *text = 0;
  if (offline && !strcmp(offline, "1")) { *error = OFFLINE; return NULL; }
  CURL *c = curl_easy_init();
  curl_easy_setopt(c, CURLOPT_URL, req->url);
  curl_easy_setopt(c, CURLOPT_PROTOCOLS_STR, "http,https");
  curl_easy_setopt(c, CURLOPT_NOSIGNAL, 1L);
  curl_easy_setopt(c, CURLOPT_ERRORBUFFER, message);
  curl_easy_setopt(c, CURLOPT_CONNECT_ONLY, 1L);
  curl_easy_setopt(c, CURLOPT_HTTPPROXYTUNNEL, 1L);  // also without TLS: a proxy does not speak web sockets
  curl_easy_setopt(c, CURLOPT_SSL_ENABLE_ALPN, 0L);  // HTTP/1.1 only
  curl_easy_setopt(c, CURLOPT_CONNECTTIMEOUT_MS, (long)(timeout * 1000));
  curl_easy_setopt(c, CURLOPT_NOPROGRESS, 0L);
  curl_easy_setopt(c, CURLOPT_XFERINFOFUNCTION, stop_when_told);
  curl_easy_setopt(c, CURLOPT_XFERINFODATA, (void *)cancel);
  trust_anchors(c);
  proxies(c, s->proxy);
  if (s->trust) {
    curl_easy_setopt(c, CURLOPT_CERTINFO, 1L);
    curl_easy_setopt(c, CURLOPT_SSL_SESSIONID_CACHE, 0L);
    if (s->unverified) {
      curl_easy_setopt(c, CURLOPT_SSL_VERIFYPEER, 0L);
      curl_easy_setopt(c, CURLOPT_SSL_VERIFYHOST, 0L);
    }
  }
  CURLcode done = curl_easy_perform(c);
  long verify = 0;
  curl_easy_getinfo(c, CURLINFO_SSL_VERIFYRESULT, &verify);
  *error = cancel && *cancel ? CANCELLED : code_of(done, verify);
  if (*error && text && cap) snprintf(text, cap, "%s", *message ? message : curl_easy_strerror(done));
  if (!*error && s->trust) {
    struct curl_certinfo *info = NULL;
    const char *pem[16];
    curl_easy_getinfo(c, CURLINFO_CERTINFO, &info);
    int count = certificates(info, pem);
    if (!count || s->trust(s->ctx, pem, count)) *error = CANCELLED;
  }
  curl_socket_t fd = -1;
  if (!*error && (curl_easy_getinfo(c, CURLINFO_ACTIVESOCKET, &fd) || fd < 0)) *error = LOST;
  char *head = NULL, *host = NULL, *port = NULL, *path = NULL, *query = NULL, *scheme = NULL;
  size_t length = 0;
  if (!*error) {  // the request
    CURLU *u = curl_url();
    curl_url_set(u, CURLUPART_URL, req->url, CURLU_PATH_AS_IS);
    curl_url_get(u, CURLUPART_HOST, &host, 0);
    curl_url_get(u, CURLUPART_PORT, &port, 0);
    curl_url_get(u, CURLUPART_PATH, &path, 0);
    curl_url_get(u, CURLUPART_QUERY, &query, 0);
    curl_url_get(u, CURLUPART_SCHEME, &scheme, 0);
    curl_url_cleanup(u);
    apx_ws_key(key);
    FILE *f = open_memstream(&head, &length);
    fprintf(f, "GET %s%s%s HTTP/1.1\r\n", path ? path : "/", query ? "?" : "", query ? query : "");
    if (!has_header(req->headers, "Host", NULL)) fprintf(f, port ? "Host: %s:%s\r\n" : "Host: %s\r\n", host ? host : "", port);
    fprintf(f, "Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n", key);
    for (const char *const *h = req->headers; h && *h; h++) {
      static const char *const ours[] = {"Upgrade:", "Connection:", "Sec-WebSocket-Key:", "Sec-WebSocket-Version:", "Content-Length:", "Transfer-Encoding:"};
      int own = 0;
      for (size_t i = 0; i < sizeof ours / sizeof *ours; i++) own |= !strncasecmp(*h, ours[i], strlen(ours[i]));
      if (!own) fprintf(f, "%s\r\n", *h);
    }
    fputs("\r\n", f);
    fclose(f);
    curl_free(host), curl_free(port), curl_free(path), curl_free(query), curl_free(scheme);
  }
  size_t at = 0;
  while (!*error && at < length) {
    size_t n = 0;
    CURLcode r = curl_easy_send(c, head + at, length - at, &n);
    if (r == CURLE_OK) at += n;
    else if (r != CURLE_AGAIN) *error = LOST;
    else if (apx_now() - start > timeout) *error = TIMED_OUT;
    else if (cancel && *cancel) *error = CANCELLED;
    else apx_fd_wait(fd, 1, 50);
  }
  free(head);
  // The answer, a byte at a time, so that nothing behind its empty line is taken: that belongs to the frames.
  enum { MOST = 1 << 16 };
  char *answer = malloc(MOST);
  length = 0;
  while (!*error) {
    size_t n = 0;
    CURLcode r = curl_easy_recv(c, answer + length, 1, &n);
    if (r == CURLE_AGAIN) {
      if (apx_now() - start > timeout) *error = TIMED_OUT;
      else if (cancel && *cancel) *error = CANCELLED;
      else apx_fd_wait(fd, 0, 50);
      continue;
    }
    if (r != CURLE_OK || !n) { *error = LOST; break; }
    length += n;
    if ((length >= 2 && !memcmp(answer + length - 2, "\n\n", 2)) || (length >= 4 && !memcmp(answer + length - 4, "\r\n\r\n", 4))) break;
    if (length == MOST - 1 || memchr(answer + length - 1, 0, 1)) *error = -1011;
  }
  answer[length] = 0;
  int status = 0;
  if (!*error && (sscanf(answer, "HTTP/1.%*1[01] %3d", &status) != 1 || status < 100)) *error = -1017;
  if (!*error && status == 101) {
    apx_ws_accept(key, accept);
    if (!apx_ws_is_upgrade(answer) || !apx_ws_header(answer, "Sec-WebSocket-Accept", got, sizeof got) || strcmp(got, accept) ||
        apx_ws_header(answer, "Sec-WebSocket-Extensions", got, sizeof got) > 1) *error = -1011;  // none was offered
  }
  if (!*error) {
    size_t to = 0;
    for (size_t i = 0; i < length; i++) if (answer[i] != '\r') answer[to++] = answer[i];
    while (to && answer[to - 1] == '\n') to--;
    answer[to] = 0;
    if (s->response && s->response(s->ctx, status, answer)) *error = CANCELLED;
    else if (status != 101) *error = -1011;
  }
  free(answer);
  if (*error) {
    curl_easy_cleanup(c);
    return NULL;
  }
  curl_easy_setopt(c, CURLOPT_NOPROGRESS, 1L);
  curl_easy_setopt(c, CURLOPT_ERRORBUFFER, NULL);
  ApxTls *t = malloc(sizeof *t);
  *t = (ApxTls){c, fd, NULL};
  return t;
}

// ---- The whole response at once ----
static int all_response(void *ctx, int status, const char *headers) {
  ApxHttpResponse *r = ctx;
  r->status = status;
  free(r->headers);
  const char *lines = strchr(headers, '\n');  // after the status line
  r->headers = strdup(lines ? lines + 1 : "");
  return 0;
}
static int all_data(void *ctx, const uint8_t *bytes, size_t n) {
  ApxHttpResponse *r = ctx;
  size_t cap = r->body_len ? (size_t)1 << (64 - __builtin_clzl(r->body_len)) : 0;  // a power of two above body_len
  if (!r->body || r->body_len + n + 1 > cap) {
    size_t want = r->body_len + n + 1;
    uint8_t *p = realloc(r->body, (size_t)1 << (64 - __builtin_clzl(want)));
    if (!p) return 1;
    r->body = p;
  }
  memcpy(r->body + r->body_len, bytes, n);
  r->body_len += n;
  r->body[r->body_len] = 0;
  return 0;
}
ApxHttpResponse *apx_http(const ApxHttpRequest *req, volatile int *cancel) {
  ApxHttpResponse *r = calloc(1, sizeof *r);
  char text[256];
  ApxHttpRequest q = *req;
  if (!q.method) q.method = q.body ? "POST" : "GET";
  r->final_url = strdup(q.url);
  // Redirects one by one, to know the last URL.
  const char *body_method = q.method;
  for (int hop = 0; !r->error; hop++) {
    q.follow_redirects = 0;
    q.url = r->final_url;
    q.method = body_method;
    free(r->body);
    r->body = NULL;
    r->body_len = 0;
    r->error = apx_http_stream(&q, &(ApxHttpStream){.ctx = r, .response = all_response, .data = all_data}, cancel, text, sizeof text);
    if (r->error || !req->follow_redirects || (r->status != 301 && r->status != 302 && r->status != 303 && r->status != 307 && r->status != 308)) break;
    char *to = NULL;
    for (char *h = r->headers; h && *h; h = strchr(h, '\n') ? strchr(h, '\n') + 1 : NULL)
      if (!strncasecmp(h, "location:", 9)) {
        h += 9 + strspn(h + 9, " ");
        to = strndup(h, strcspn(h, "\n"));
        break;
      }
    if (!to) break;
    if (hop == 20) r->error = -1007;
    CURLU *u = curl_url();
    char *next = NULL;
    curl_url_set(u, CURLUPART_URL, r->final_url, 0);
    if (curl_url_set(u, CURLUPART_URL, to, CURLU_URLENCODE) || curl_url_get(u, CURLUPART_URL, &next, 0)) r->error = -1000;
    else {
      free(r->final_url);
      r->final_url = strdup(next);
    }
    curl_free(next);
    curl_url_cleanup(u);
    free(to);
    if (r->status == 303 || (r->status != 307 && r->status != 308 && !strcmp(q.method, "POST"))) {
      if (strcmp(q.method, "HEAD")) body_method = "GET";
      q.body = NULL;
      q.body_len = 0;
    }
  }
  if (r->error) r->error_text = strdup(text);
  return r;
}
void apx_http_free(ApxHttpResponse *r) {
  if (!r) return;
  free(r->error_text);
  free(r->final_url);
  free(r->headers);
  free(r->body);
  free(r);
}

// ---- Threads ----
extern void apx_autorelease_thread_exit(void);
typedef struct { apx_fn fn; void *ctx; } Job;
static void *run(void *arg) {
  Job j = *(Job *)arg;
  free(arg);
  pthread_setname_np(pthread_self(), "network");
  j.fn(j.ctx);
  apx_autorelease_thread_exit();
  return NULL;
}
void apx_worker(apx_fn fn, void *ctx) {
  Job *j = malloc(sizeof *j);
  *j = (Job){fn, ctx};
  pthread_attr_t a;
  pthread_t t;
  pthread_attr_init(&a);
  pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
  pthread_attr_setstacksize(&a, 1 << 20);
  if (pthread_create(&t, &a, run, j)) apx_fail(134, "cannot start a network thread");
  pthread_attr_destroy(&a);
}
int apx_pipe(int fd[2]) {
  if (pipe(fd)) return -1;
  for (int i = 0; i < 2; i++) fcntl(fd[i], F_SETFD, FD_CLOEXEC);
  return 0;
}
int apx_fd_wait(int fd, int writing, int timeout_ms) {
  struct pollfd p = {fd, writing ? POLLOUT : POLLIN, 0};
  int n = poll(&p, 1, timeout_ms);
  return n < 0 ? (errno == EINTR ? 0 : -1) : p.revents & POLLNVAL ? -1 : n;
}
