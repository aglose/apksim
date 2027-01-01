// All that the engine loads. Its network process knows one address, a proxy on the loopback in this process, and TCP to any other port is closed to
// it (launch.c). The proxy ends TLS with a certificate of its own, so that the runner is asked for https addresses too: the runner makes the real
// connection, checks the real certificate, and keeps its rules (no network, a tap, another proxy, a test's certificates). The app's own schemes come
// through WPE's interface for them. Either way: REQUEST, then RESPOND, DATA..., END, or FAIL.
#define _GNU_SOURCE
#include <poll.h>
#include <stdio.h>
#include <unistd.h>
#include <gio/gio.h>
#include <glib-unix.h>
#include <gnutls/crypto.h>
#include <gnutls/x509.h>
#include <libsoup/soup.h>
#include "helper.h"
#include "names.h"

typedef struct Request Request;
struct Request {
    uint64_t id;
    char *address, *token;
    SoupServerMessage *message; GSocketAddress *peer;       // by the proxy
    WebKitURISchemeRequest *scheme; GInputStream *stream;   // one of the app's schemes; `stream` once it is answered
    bool answered, head;
    guint watch;                // tells that the engine has hung up
    int64_t left;               // of the length that RESPOND told, -1 if it told none
    uint32_t untaken;           // sent by the runner, not yet taken by the engine
};
typedef struct { char *method; GBytes *body; uint64_t kept; unsigned status; char *address, **headers; } Replacement;
typedef struct { int code; char *text; } Failure;
static GHashTable *open_requests, *replacements, *failures, *dropped;
static GTlsCertificate *certificate;
static SoupServer *server;

static void free_replacement(gpointer p) { Replacement *r = p; g_free(r->method); g_bytes_unref(r->body); g_free(r->address); g_strfreev(r->headers); g_free(r); }
static void free_failure(gpointer p) { Failure *f = p; g_free(f->text); g_free(f); }
static void free_request(gpointer p)
{
    Request *r = p;
    if (r->watch) g_source_remove(r->watch);
    g_free(r->address); g_free(r->token);
    g_clear_object(&r->scheme); g_clear_object(&r->stream); g_clear_object(&r->peer);
    g_free(r);
}
char *request_replace(const char *method, ApxWebText body, uint64_t kept)
{
    char *token = g_uuid_string_random();
    Replacement *r = g_new0(Replacement, 1);
    *r = (Replacement){ g_strdup(method), g_bytes_new(body.p, body.n), kept, 0, NULL, NULL };
    g_hash_table_insert(replacements, g_strdup(token), r);
    return token;
}
void requests_replace_next(WebKitWebView *v, const char *address, const char *method, char **headers, ApxWebText body, uint64_t kept)
{
    Replacement *r = g_new0(Replacement, 1);
    *r = (Replacement){ g_strdup(method), g_bytes_new(body.p, body.n), kept, 0, g_strdup(address), g_strdupv(headers) };
    g_object_set_data_full(G_OBJECT(v), "next", r, free_replacement);
}
void request_failure(const char *address, int code, char *text)
{
    Failure *f = g_new0(Failure, 1);
    *f = (Failure){ code, text };
    if (g_hash_table_size(failures) > 256) g_hash_table_remove_all(failures);
    g_hash_table_replace(failures, g_strdup(address), f);
}
bool request_error(const char *address, int *code, char **text)
{
    Failure *f = g_hash_table_lookup(failures, address);
    if (!f) return false;
    *code = f->code; *text = g_strdup(f->text);
    g_hash_table_remove(failures, address);
    return true;
}
static void taken(Request *r, size_t n)
{
    ApxWebOut o = apxweb_begin(APXWEB_TAKEN, 0, r->id);
    r->untaken -= MIN(n, r->untaken);
    apxweb_put_u32(&o, (uint32_t)n);
    send_out(&o);
}
// The engine no longer waits.
static void stopped(Request *r)
{
    if (r->left || !r->answered) {      // else the answer is whole, and only END is still under way
        ApxWebOut o = apxweb_begin(APXWEB_REQUEST_STOP, 0, r->id);
        send_out(&o);
    }
    g_hash_table_remove(open_requests, &r->id);
}

// --- a stream that the runner fills, for the app's own schemes ---
typedef struct { GInputStream parent; GQueue chunks; gsize at; bool ended; GError *error; GTask *waiting; void *into; gsize room; uint64_t id; bool watched; } Filled;
typedef struct { GInputStreamClass parent; } FilledClass;
G_DEFINE_TYPE(Filled, filled, G_TYPE_INPUT_STREAM)
static void filled_init(Filled *s) { g_queue_init(&s->chunks); }
static void filled_go(Filled *s)
{
    if (!s->waiting) return;
    GTask *t = s->waiting;
    GBytes *b = g_queue_peek_head(&s->chunks);
    if (g_cancellable_is_cancelled(g_task_get_cancellable(t))) { s->waiting = NULL; g_task_return_error_if_cancelled(t); g_object_unref(t); return; }
    if (b) {
        gsize n;
        const char *p = g_bytes_get_data(b, &n);
        gsize take = MIN(n - s->at, s->room);
        memcpy(s->into, p + s->at, take);
        s->at += take;
        if (s->at == n) { g_bytes_unref(g_queue_pop_head(&s->chunks)); s->at = 0; }
        s->waiting = NULL;
        Request *r = g_hash_table_lookup(open_requests, &s->id);
        if (r) taken(r, take);
        g_task_return_int(t, (gssize)take);
    } else if (s->error) { s->waiting = NULL; g_task_return_error(t, g_error_copy(s->error)); }
    else if (s->ended) { s->waiting = NULL; g_task_return_int(t, 0); }
    else return;
    g_object_unref(t);
}
// The engine cancels, but does not close
static gboolean filled_later(gpointer p)
{
    Filled *s = p;
    filled_go(s);
    Request *r = g_hash_table_lookup(open_requests, &s->id);
    if (r && !s->ended && !s->error) stopped(r);
    return G_SOURCE_REMOVE;
}
static void filled_cancelled(GCancellable *c, gpointer p) { (void)c; g_idle_add_full(G_PRIORITY_DEFAULT, filled_later, g_object_ref(p), g_object_unref); }
static void filled_read(GInputStream *stream, void *into, gsize room, int priority, GCancellable *c, GAsyncReadyCallback ready, gpointer data)
{
    Filled *s = (Filled *)stream;
    (void)priority;
    s->waiting = g_task_new(stream, c, ready, data);
    s->into = into; s->room = room;
    if (c && !s->watched) s->watched = g_signal_connect_object(c, "cancelled", G_CALLBACK(filled_cancelled), s, 0);
    filled_go(s);
}
static gssize filled_finish(GInputStream *s, GAsyncResult *r, GError **e) { (void)s; return g_task_propagate_int(G_TASK(r), e); }
static gssize filled_sync(GInputStream *s, void *p, gsize n, GCancellable *c, GError **e)
{
    (void)s; (void)p; (void)n; (void)c;
    g_set_error_literal(e, G_IO_ERROR, G_IO_ERROR_NOT_SUPPORTED, "only asynchronous");
    return -1;
}
static gboolean filled_close(GInputStream *stream, GCancellable *c, GError **e)
{
    (void)c; (void)e;
    Filled *s = (Filled *)stream;
    Request *r = g_hash_table_lookup(open_requests, &s->id);
    if (r && !s->ended && !s->error) stopped(r);
    return TRUE;
}
static void filled_finalize(GObject *o)
{
    Filled *s = (Filled *)o;
    g_queue_clear_full(&s->chunks, (GDestroyNotify)g_bytes_unref);
    g_clear_error(&s->error);
    G_OBJECT_CLASS(filled_parent_class)->finalize(o);
}
static void filled_class_init(FilledClass *c)
{
    G_OBJECT_CLASS(c)->finalize = filled_finalize;
    G_INPUT_STREAM_CLASS(c)->read_fn = filled_sync;
    G_INPUT_STREAM_CLASS(c)->read_async = filled_read;
    G_INPUT_STREAM_CLASS(c)->read_finish = filled_finish;
    G_INPUT_STREAM_CLASS(c)->close_fn = filled_close;
}

// --- asking ---
static void fail(Request *r, int code, char *text);
static void drop(SoupServerMessage *m);
static bool between_two(const char *name)       // headers about one connection, not about the request or the answer
{
    static const char *const list[] = { "Connection", "Proxy-Connection", "Proxy-Authorization", "Keep-Alive", "TE", "Trailer", "Transfer-Encoding", "Upgrade", "Content-Length" };
    for (size_t i = 0; i < G_N_ELEMENTS(list); i++) if (!g_ascii_strcasecmp(name, list[i])) return true;
    return false;
}
// False: it cannot be asked, and `r` is no more.
static bool ask(Request *r, uint32_t view, const char *scheme, const char *method, SoupMessageHeaders *headers, const void *body, gsize n)
{
    WebKitWebView *web = r->scheme ? webkit_uri_scheme_request_get_web_view(r->scheme) : NULL;
    Replacement *next = web ? g_object_get_data(G_OBJECT(web), "next") : NULL;
    uint64_t kept = 0;
    r->id = next_id();
    const char *token = headers ? soup_message_headers_get_one(headers, LOAD_HEADER) : NULL;
    Replacement *other = token ? g_hash_table_lookup(replacements, token) : NULL;
    if (other && (!other->status || other->status == 307 || other->status == 308)) {     // after another redirect it is a plain GET
        r->token = g_strdup(token);
        method = other->method; kept = other->kept;
        body = g_bytes_get_data(other->body, &n);
    }
    char **more = NULL;
    if (next && !strcmp(next->address, r->address)) { g_object_steal_data(G_OBJECT(web), "next"); method = next->method; kept = next->kept; body = g_bytes_get_data(next->body, &n); more = next->headers; }
    else next = NULL;
    r->head = !strcmp(method, "HEAD");
    bool fine = true;
    for (; fine && n > APXWEB_PART; n -= APXWEB_PART, body = (const char *)body + APXWEB_PART) {
        ApxWebOut part = apxweb_begin(APXWEB_BODY, view, r->id);
        apxweb_put_bytes(&part, body, APXWEB_PART);
        fine = send_out(&part);
    }
    if (!fine) n = 0;
    ApxWebOut o = apxweb_begin(APXWEB_REQUEST, view, r->id), pairs = { 0 };
    apxweb_put_text(&o, scheme); apxweb_put_text(&o, method); apxweb_put_text(&o, r->address);
    uint32_t count = 0;
    if (headers) {
        SoupMessageHeadersIter i;
        const char *name, *value;
        soup_message_headers_iter_init(&i, headers);
        while (soup_message_headers_iter_next(&i, &name, &value)) {
            if (between_two(name) || !g_ascii_strcasecmp(name, LOAD_HEADER) || !g_ascii_strcasecmp(name, VIEW_HEADER) || !g_ascii_strcasecmp(name, "Accept-Encoding") || !g_ascii_strcasecmp(name, "Host")) continue;
            g_autofree char *n8 = g_utf8_make_valid(name, -1), *v8 = g_utf8_make_valid(value, -1);
            apxweb_put_text(&pairs, n8); apxweb_put_text(&pairs, v8);
            count += 2;
        }
    }
    for (; more && *more; more++, count++) apxweb_put_text(&pairs, *more);
    apxweb_put_u32(&o, count); apxweb_put(&o, pairs.p, pairs.n); free(pairs.p);
    apxweb_put_bytes(&o, body, n);
    apxweb_put_u32(&o, r->scheme != NULL);
    apxweb_put_u64(&o, kept);
    if (next) free_replacement(next);
    g_hash_table_insert(open_requests, &r->id, r);
    if (!fine) free(o.p);
    else if (send_out(&o)) return true;
    static const char why[] = "The request is too long, or there are too many";
    if (r->scheme) { fail(r, -1, g_strdup(why)); return false; }
    request_failure(r->address, -1, g_strdup(why));
    SoupServerMessage *m = r->message;
    g_hash_table_remove(open_requests, &r->id);
    drop(m);
    return false;
}

// --- the app's own schemes ---
typedef struct { Request *request; GByteArray *body; char buffer[65536]; } Body;
static void body_read(GObject *stream, GAsyncResult *result, gpointer data)
{
    Body *b = data;
    gssize n = g_input_stream_read_finish(G_INPUT_STREAM(stream), result, NULL);
    if (n > 0 && b->body->len + (gsize)n <= APXWEB_UPLOAD) {
        g_byte_array_append(b->body, (guint8 *)b->buffer, (guint)n);
        g_input_stream_read_async(G_INPUT_STREAM(stream), b->buffer, sizeof b->buffer, G_PRIORITY_DEFAULT, NULL, body_read, b);
        return;
    }
    WebKitURISchemeRequest *r = b->request->scheme;
    if (n > 0) {
        say_gap(view_of(webkit_uri_scheme_request_get_web_view(r)), "a request's body of more than %u MB", APXWEB_UPLOAD >> 20);
        g_autoptr(GError) e = g_error_new_literal(G_IO_ERROR, G_IO_ERROR_MESSAGE_TOO_LARGE, "The request's body is too large");
        webkit_uri_scheme_request_finish_error(r, e);
        free_request(b->request);
    } else ask(b->request, view_of(webkit_uri_scheme_request_get_web_view(r)), webkit_uri_scheme_request_get_scheme(r), webkit_uri_scheme_request_get_http_method(r),
               webkit_uri_scheme_request_get_http_headers(r), b->body->data, b->body->len);
    g_byte_array_unref(b->body);
    g_free(b);
    g_object_unref(stream);
}
static void scheme_request(WebKitURISchemeRequest *q, gpointer data)
{
    (void)data;
    Request *r = g_new0(Request, 1);
    r->scheme = g_object_ref(q);
    r->address = g_utf8_make_valid(webkit_uri_scheme_request_get_uri(q), -1);
    r->left = -1;
    GInputStream *s = webkit_uri_scheme_request_get_http_body(q);
    if (!s) { ask(r, view_of(webkit_uri_scheme_request_get_web_view(q)), webkit_uri_scheme_request_get_scheme(q), webkit_uri_scheme_request_get_http_method(q), webkit_uri_scheme_request_get_http_headers(q), NULL, 0); return; }
    Body *b = g_new0(Body, 1);
    b->request = r; b->body = g_byte_array_new();
    g_input_stream_read_async(g_object_ref(s), b->buffer, sizeof b->buffer, G_PRIORITY_DEFAULT, NULL, body_read, b);
}

// --- the proxy ---
static void wrote(SoupServerMessage *m, guint n, gpointer id) { (void)m; Request *r = g_hash_table_lookup(open_requests, id); if (r) taken(r, n); }
static void finished(SoupServerMessage *m, gpointer id)
{
    Request *r = g_hash_table_lookup(open_requests, id);
    if (!r || r->message != m) return;
    r->message = NULL;
    stopped(r);
}
// The engine's own client asks once more when a connection that has served before ends without an answer. So that the runner is asked only once,
// such a second question gets the first one's fate.
static unsigned *served(GSocketAddress *peer)
{
    unsigned *n = g_object_get_data(G_OBJECT(peer), "served");
    if (!n) g_object_set_data_full(G_OBJECT(peer), "served", n = g_new0(unsigned, 1), g_free);
    return n;
}
// The server does not look at a connection while its message waits for the runner, so this does.
static gboolean hung_up(gint fd, GIOCondition c, gpointer id)
{
    (void)fd; (void)c;
    Request *r = g_hash_table_lookup(open_requests, id);
    if (!r) return G_SOURCE_REMOVE;
    r->watch = 0;
    SoupServerMessage *m = r->message;
    r->message = NULL;
    stopped(r);
    if (m) drop(m);
    return G_SOURCE_REMOVE;
}
static void drop(SoupServerMessage *m)
{
    g_autoptr(GIOStream) s = soup_server_message_steal_connection(m);
    if (s) g_io_stream_close_async(s, G_PRIORITY_DEFAULT, NULL, NULL, NULL);
}
typedef struct { char *host; GIOStream *stream; } Tunnel;
static void shaken(GObject *o, GAsyncResult *result, gpointer data)
{
    g_autoptr(GTlsConnection) tls = G_TLS_CONNECTION(o);
    g_autofree char *host = data;
    if (!g_tls_connection_handshake_finish(tls, result, NULL)) return;
    // the address object of a connection is how its messages are known to belong to it
    g_autoptr(GSocketAddress) peer = g_inet_socket_address_new_from_string("127.0.0.1", 1), here = g_inet_socket_address_new_from_string("127.0.0.1", 443);
    g_object_set_data_full(G_OBJECT(peer), "host", g_strdup(host), g_free);
    g_autoptr(GIOStream) base = NULL;
    g_object_get(tls, "base-io-stream", &base, NULL);
    g_object_set_data_full(G_OBJECT(peer), "socket", g_object_ref(g_object_get_data(G_OBJECT(base), "socket")), g_object_unref);
    g_autoptr(GError) e = NULL;
    if (!soup_server_accept_iostream(server, G_IO_STREAM(tls), here, peer, &e)) g_printerr("apksim-web: %s\n", e->message);
}
static void connected(SoupServerMessage *m, gpointer data)
{
    char *host = g_strdup(data);
    GSocket *socket = soup_server_message_get_socket(m);
    g_autoptr(GIOStream) s = soup_server_message_steal_connection(m);
    g_autoptr(GError) e = NULL;
    if (s) g_object_set_data_full(G_OBJECT(s), "socket", g_object_ref(socket), g_object_unref);
    GIOStream *tls = s ? g_tls_server_connection_new(s, certificate, &e) : NULL;
    if (!tls) { g_printerr("apksim-web: TLS: %s\n", e ? e->message : "no connection"); g_free(host); return; }
    static const char *const protocols[] = { "http/1.1", NULL };
    g_tls_connection_set_advertised_protocols(G_TLS_CONNECTION(tls), protocols);
    g_tls_connection_handshake_async(G_TLS_CONNECTION(tls), G_PRIORITY_DEFAULT, NULL, shaken, host);
}
// Without a network namespace of our own every user of the machine can reach the port, and would ask in the app's name, with its proxy and certificates.
// Programs of the same user cannot be told from the engine; they can as well ask for themselves.
static bool stranger(GSocketAddress *peer)
{
    if (g_object_get_data(G_OBJECT(peer), "ours")) return false;
    unsigned port = g_inet_socket_address_get_port(G_INET_SOCKET_ADDRESS(peer)), here = (unsigned)atoi(g_getenv("APXWEB_PORT")), local, remote, uid;
    bool seen = false, wrong = false;
    char line[512];
    FILE *f = fopen("/proc/net/tcp", "re");
    if (!f) return false;
    while (!seen && fgets(line, sizeof line, f))
        if (sscanf(line, " %*d: %*x:%x %*x:%x %*x %*x:%*x %*x:%*x %*x %u", &local, &remote, &uid) == 3 && local == port && remote == here) { seen = true; wrong = uid != getuid(); }
    fclose(f);
    if (!seen || wrong) return true;        // it has gone already
    g_object_set_data(G_OBJECT(peer), "ours", peer);
    return false;
}
static void proxied(SoupServer *s, SoupServerMessage *m, const char *path, GHashTable *query, gpointer data)
{
    (void)s; (void)path; (void)query; (void)data;
    GUri *u = soup_server_message_get_uri(m);
    GSocketAddress *peer = soup_server_message_get_remote_address(m);
    const char *method = soup_server_message_get_method(m), *host = g_object_get_data(G_OBJECT(peer), "host");
    // and not to itself, by whatever name: the runner would connect to it, and it would ask the runner again
    if ((!host && stranger(peer)) || g_uri_get_port(u) == atoi(g_getenv("APXWEB_PORT"))) { soup_server_message_set_status(m, 403, NULL); return; }
    if (!strcmp(method, "CONNECT")) {
        const char *name = g_uri_get_host(u);
        int port = g_uri_get_port(u);
        char *to = port < 0 || port == 443 ? g_strdup_printf(strchr(name, ':') ? "[%s]" : "%s", name) : g_strdup_printf(strchr(name, ':') ? "[%s]:%d" : "%s:%d", name, port);
        soup_server_message_set_status(m, 200, "Connection established");
        soup_message_headers_set_encoding(soup_server_message_get_response_headers(m), SOUP_ENCODING_EOF);
        g_signal_connect_data(m, "wrote-headers", G_CALLBACK(connected), to, (GClosureNotify)(void *)g_free, 0);
        return;
    }
    SoupMessageHeaders *headers = soup_server_message_get_request_headers(m);
    g_autofree char *rest = NULL;
    if (host) {
        g_autofree char *q = g_uri_get_query(u) ? g_strconcat("?", g_uri_get_query(u), NULL) : g_strdup("");
        rest = g_strdup_printf("https://%s%s%s", host, *g_uri_get_path(u) ? g_uri_get_path(u) : "/", q);
    } else rest = g_uri_to_string_partial(u, G_URI_HIDE_FRAGMENT);
    if (!g_strcmp0(soup_message_headers_get_one(headers, "Upgrade"), "websocket")) {
        // without the query and the user, where a token may be: this is for logs
        g_autofree char *plain = host ? g_strdup_printf("https://%s%s", host, g_uri_get_path(u)) : g_uri_to_string_partial(u, G_URI_HIDE_QUERY | G_URI_HIDE_FRAGMENT | G_URI_HIDE_USERINFO);
        say_gap(0, "WebSocket: %s", plain);
        soup_server_message_set_status(m, 501, NULL);
        return;
    }
    unsigned *n = served(peer);
    g_autofree char *key = g_strconcat(method, " ", rest, NULL);
    gint64 *when = g_hash_table_lookup(dropped, key);
    if (when) {
        bool again = !*n && g_get_monotonic_time() - *when < G_USEC_PER_SEC;
        g_hash_table_remove(dropped, key);
        if (again) { drop(m); return; }
    }
    ++*n;
    SoupMessageBody *body = soup_server_message_get_request_body(m);
    if (body->length > APXWEB_UPLOAD) {
        say_gap(0, "a request's body of more than %u MB", APXWEB_UPLOAD >> 20);
        soup_server_message_set_status(m, 413, NULL);
        return;
    }
    g_autoptr(GBytes) b = soup_message_body_flatten(body);
    Request *r = g_new0(Request, 1);
    r->message = m; r->peer = g_object_ref(peer);
    r->address = g_utf8_make_valid(rest, -1);
    r->left = -1;
    gsize size;
    const void *p = g_bytes_get_data(b, &size);
    const char *page = soup_message_headers_get_one(headers, VIEW_HEADER);
    if (!ask(r, page ? view_of_page(g_ascii_strtoull(page, NULL, 10)) : 0, host ? "https" : "http", method, headers, p, size)) return;
    soup_message_body_set_accumulate(soup_server_message_get_response_body(m), FALSE);
    g_signal_connect_data(m, "wrote-body-data", G_CALLBACK(wrote), g_memdup2(&r->id, sizeof r->id), (GClosureNotify)(void *)g_free, 0);
    g_signal_connect_data(m, "finished", G_CALLBACK(finished), g_memdup2(&r->id, sizeof r->id), (GClosureNotify)(void *)g_free, 0);
    g_signal_connect_data(m, "disconnected", G_CALLBACK(finished), g_memdup2(&r->id, sizeof r->id), (GClosureNotify)(void *)g_free, 0);
    GSocket *socket = host ? g_object_get_data(G_OBJECT(peer), "socket") : soup_server_message_get_socket(m);
    if (socket) r->watch = g_unix_fd_add_full(G_PRIORITY_DEFAULT, g_socket_get_fd(socket), (GIOCondition)(POLLRDHUP | POLLHUP), hung_up, g_memdup2(&r->id, sizeof r->id), g_free);
    soup_server_message_pause(m);
}

// --- the runner's answers ---
static void respond(Request *r, ApxWebIn *in)
{
    unsigned status = apxweb_u32(in);
    g_autofree char *reason = text_of(in);
    uint32_t n = apxweb_u32(in);
    if (r->answered || status < 200 || status > 599) broken("RESPOND: status %u%s", status, r->answered ? ", a second answer" : "");
    SoupMessageHeaders *h = r->message ? soup_server_message_get_response_headers(r->message) : soup_message_headers_new(SOUP_MESSAGE_HEADERS_RESPONSE);
    g_autofree char *type = NULL;
    for (; n; n -= 2) {
        g_autofree char *name = text_of(in), *value = text_of(in);
        if (between_two(name) || strpbrk(name, "\r\n: ") || strpbrk(value, "\r\n")) continue;
        if (!g_ascii_strcasecmp(name, "Content-Type")) { g_free(type); type = g_strdup(value); }
        soup_message_headers_append(h, name, value);
    }
    r->left = (int64_t)apxweb_u64(in);
    if (r->left < -1) broken("RESPOND: a length of %lld", (long long)r->left);
    r->answered = true;
    Replacement *other = r->token ? g_hash_table_lookup(replacements, r->token) : NULL;
    if (other) other->status = status;
    if (r->message) {
        soup_server_message_set_status(r->message, status, *reason ? reason : NULL);
        if (r->left >= 0) soup_message_headers_set_content_length(h, r->left);
        else soup_message_headers_set_encoding(h, SOUP_ENCODING_CHUNKED);
        soup_server_message_unpause(r->message);
        return;
    }
    Filled *s = g_object_new(filled_get_type(), NULL);
    s->id = r->id;
    r->stream = G_INPUT_STREAM(s);
    g_autoptr(WebKitURISchemeResponse) a = webkit_uri_scheme_response_new(r->stream, r->left);
    webkit_uri_scheme_response_set_status(a, status, *reason ? reason : NULL);
    if (type) { webkit_uri_scheme_response_set_content_type(a, type); }
    webkit_uri_scheme_response_set_http_headers(a, h);
    webkit_uri_scheme_request_finish_with_response(r->scheme, a);
}
static void fail(Request *r, int code, char *text)
{
    request_failure(r->address, code, g_strdup(text));
    g_autofree char *reason = text;
    if (r->message) {
        SoupServerMessage *m = r->message;
        if (!r->answered && *served(r->peer) > 1) {
            if (g_hash_table_size(dropped) > 256) g_hash_table_remove_all(dropped);
            gint64 now = g_get_monotonic_time();
            g_hash_table_replace(dropped, g_strconcat(soup_server_message_get_method(m), " ", r->address, NULL), g_memdup2(&now, sizeof now));
        }
        r->message = NULL;
        g_hash_table_remove(open_requests, &r->id);
        drop(m);
        return;
    }
    g_autoptr(GError) e = g_error_new(g_quark_from_static_string("NSURLErrorDomain"), code, "%s", reason);
    if (r->stream) { Filled *s = (Filled *)g_object_ref(r->stream); s->error = g_error_copy(e); g_hash_table_remove(open_requests, &r->id); filled_go(s); g_object_unref(s); }
    else { g_autoptr(WebKitURISchemeRequest) q = g_object_ref(r->scheme); g_hash_table_remove(open_requests, &r->id); webkit_uri_scheme_request_finish_error(q, e); }
}
bool requests_message(ApxWebMessage *m)
{
    if (m->op != APXWEB_RESPOND && m->op != APXWEB_DATA && m->op != APXWEB_END && m->op != APXWEB_FAIL) return false;
    Request *r = g_hash_table_lookup(open_requests, &m->id);
    if (!r) return true;        // REQUEST_STOP and the answer have crossed
    if (m->op == APXWEB_FAIL) { int code = (int)apxweb_u32(&m->in); fail(r, code, text_of(&m->in)); return true; }
    if (m->op == APXWEB_RESPOND) { respond(r, &m->in); return true; }
    if (!r->answered) broken("%s before RESPOND", apxweb_name(m->op));
    if (m->op == APXWEB_DATA) {
        ApxWebText b = apxweb_text(&m->in);
        if (b.n > APXWEB_WINDOW - r->untaken) broken("DATA: %u bytes more than the window", b.n - (APXWEB_WINDOW - r->untaken));
        if (r->left >= 0 && b.n > r->left) broken("DATA: more than the length that RESPOND told");
        if (r->left >= 0) r->left -= b.n;
        if (!b.n) return true;
        r->untaken += b.n;
        GBytes *bytes = g_bytes_new(b.p, b.n);
        if (r->message && r->head) { g_bytes_unref(bytes); taken(r, b.n); }
        else if (r->message) {
            soup_message_body_append_bytes(soup_server_message_get_response_body(r->message), bytes);
            g_bytes_unref(bytes);
            soup_server_message_unpause(r->message);
        } else { Filled *s = (Filled *)r->stream; g_queue_push_tail(&s->chunks, bytes); filled_go(s); }
        return true;
    }
    if (r->left > 0 && !r->head) { fail(r, -1005, g_strdup("The network connection was lost.")); return true; }
    if (r->message) {
        soup_message_body_complete(soup_server_message_get_response_body(r->message));
        SoupServerMessage *msg = r->message;
        r->message = NULL;
        g_hash_table_remove(open_requests, &r->id);
        soup_server_message_unpause(msg);
    } else {
        Filled *s = (Filled *)g_object_ref(r->stream);
        s->ended = true;
        filled_go(s);
        g_hash_table_remove(open_requests, &r->id);
        g_object_unref(s);
    }
    return true;
}
// A view is closed: nobody waits for its own schemes' answers.
void requests_forget(WebKitWebView *v)
{
    GHashTableIter i;
    gpointer p;
    g_autoptr(GArray) ids = g_array_new(FALSE, FALSE, sizeof(uint64_t));
    g_hash_table_iter_init(&i, open_requests);
    while (g_hash_table_iter_next(&i, NULL, &p)) { Request *r = p; if (r->scheme && webkit_uri_scheme_request_get_web_view(r->scheme) == v) g_array_append_val(ids, r->id); }
    for (guint k = 0; k < ids->len; k++) stopped(g_hash_table_lookup(open_requests, &g_array_index(ids, uint64_t, k)));
}

// One certificate for every address: the network process accepts any, as it can reach nothing but this proxy.
static GTlsCertificate *make_certificate(void)
{
    gnutls_x509_privkey_t key;
    gnutls_x509_crt_t crt;
    gnutls_datum_t k, c;
    uint8_t serial[16];
    time_t now = time(NULL);
    if (gnutls_x509_privkey_init(&key) || gnutls_x509_privkey_generate(key, GNUTLS_PK_ECDSA, GNUTLS_CURVE_TO_BITS(GNUTLS_ECC_CURVE_SECP256R1), 0) || gnutls_x509_crt_init(&crt)
        || gnutls_rnd(GNUTLS_RND_NONCE, serial, sizeof serial)) g_error("no key");
    serial[0] &= 0x7F;
    if (gnutls_x509_crt_set_version(crt, 3) || gnutls_x509_crt_set_serial(crt, serial, sizeof serial) || gnutls_x509_crt_set_activation_time(crt, now - 86400)
        || gnutls_x509_crt_set_expiration_time(crt, now + 86400 * 30) || gnutls_x509_crt_set_dn(crt, "CN=apksim web engine", NULL) || gnutls_x509_crt_set_key(crt, key)
        || gnutls_x509_crt_sign2(crt, crt, key, GNUTLS_DIG_SHA256, 0) || gnutls_x509_crt_export2(crt, GNUTLS_X509_FMT_PEM, &c) || gnutls_x509_privkey_export2_pkcs8(key, GNUTLS_X509_FMT_PEM, NULL, 0, &k)) g_error("no certificate");
    g_autofree char *both = g_strdup_printf("%.*s%.*s", (int)c.size, (char *)c.data, (int)k.size, (char *)k.data);
    g_autoptr(GError) e = NULL;
    GTlsCertificate *made = g_tls_certificate_new_from_pem(both, -1, &e);
    if (!made) g_error("certificate: %s", e->message);
    gnutls_free(c.data); gnutls_free(k.data);
    gnutls_x509_crt_deinit(crt); gnutls_x509_privkey_deinit(key);
    return made;
}
void requests_start(WebKitWebContext *context, WebKitNetworkSession *session, char **schemes)
{
    open_requests = g_hash_table_new_full(g_int64_hash, g_int64_equal, NULL, free_request);
    replacements = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, free_replacement);
    failures = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, free_failure);
    dropped = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free);
    certificate = make_certificate();
    g_autoptr(GError) e = NULL;
    server = soup_server_new("server-header", NULL, NULL);
    g_autoptr(GSocket) s = g_socket_new_from_fd(4, &e);         // launch.c has bound it
    if (!s || !soup_server_listen_socket(server, s, 0, &e)) g_error("the proxy's socket: %s", e->message);
    soup_server_add_handler(server, NULL, proxied, NULL, NULL);
    g_autofree char *at = g_strdup_printf("http://127.0.0.1:%s", g_getenv("APXWEB_PORT"));
    WebKitNetworkProxySettings *proxy = webkit_network_proxy_settings_new(at, NULL);
    webkit_network_session_set_proxy_settings(session, WEBKIT_NETWORK_PROXY_MODE_CUSTOM, proxy);
    webkit_network_proxy_settings_free(proxy);
    webkit_network_session_set_tls_errors_policy(session, WEBKIT_TLS_ERRORS_POLICY_IGNORE);
    schemes_add(context, schemes);
}
void schemes_add(WebKitWebContext *context, char **schemes)
{
    static GHashTable *known;
    if (!known) known = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
    WebKitSecurityManager *rules = webkit_web_context_get_security_manager(context);
    for (; *schemes; schemes++) {
        if (!g_hash_table_add(known, g_strdup(*schemes))) continue;
        webkit_web_context_register_uri_scheme(context, *schemes, scheme_request, NULL, NULL);
        webkit_security_manager_register_uri_scheme_as_secure(rules, *schemes);
        webkit_security_manager_register_uri_scheme_as_cors_enabled(rules, *schemes);
    }
}
