// The web engine as a program of its own: WPE WebKit by its public interface, driven over descriptor 3 (protocol.h). Started by launch.c.
// One loop, which never waits: neither for the runner, nor for a page. A page that hangs or crashes hangs or crashes in its own process.
#include <errno.h>
#include <fcntl.h>
#include <glib-unix.h>
#include <math.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#include <wpe/headless/wpe-headless.h>
#include <wpe/wpe-platform.h>
#include "names.h"
#include "helper.h"

enum { RUNNER = 3, MOST_WAITING = 256 << 20, PAGE_WAITING = 64 << 20, MOST_VIEWS = 64, PATIENCE = 5 * G_USEC_PER_SEC };
typedef struct View View;
typedef struct { WebKitInputMethodContext parent; View *view; bool editing; } Input;
typedef struct { GObject parent; View *view; double x, y; guint32 when; bool may, tap; } Hands;
typedef struct { char *kind, *address, *from, *to, *how; guint64 source, target; gboolean target_main, alone; gint64 when; } Told;
struct View {
    uint32_t id;
    WebKitWebView *web;
    WPEView *wpe;
    Input *input;
    WebKitWebView *opener;              // only to compare with
    bool started, state_waits;
    // the memory from SIZE, and what is in it
    uint8_t *memory;
    size_t bytes;
    uint64_t generation, sequence;
    uint32_t width, height;             // pixels
    bool held[APXWEB_PICTURES], drawn;
    int last;                           // the picture sent last, -1: none since SIZE
    WPEBuffer *waiting;                 // newer than what was sent
    uint64_t drawings;                     // when the last picture came
    GQueue told;
    char *own_load;                     // an address that the runner itself has asked for
    char *main_load;                    // what the runner let into the main frame last
    char **handlers;                    // name, world, "reply" or "" of each
    char *reads;                        // READS
    GByteArray *pieces;                 // PIECE, until LOAD_DATA
    struct { gint64 when; guint64 frame; gboolean is_main; char *address, *origin; } asks;     // who said last that it opens a dialog
    GPtrArray *scripts;                 // WebKitUserScript, without our own
    uint64_t filter_gen;
};

static GMainLoop *loop;
static GHashTable *views, *decisions, *dialogs, *replies;
static WebKitWebContext *context;
static WebKitNetworkSession *session;
static WebKitUserContentFilterStore *filter_store;
static uint64_t filter_seq;
static WPEDisplay *display;
static char *user_agent;

// --- the socket ---
static GByteArray *incoming;
static GQueue outgoing = G_QUEUE_INIT;
static size_t outgoing_bytes, outgoing_at;
static gint64 taken_at;                 // when the runner took the last byte, or had all
static guint writer;
static int descriptor = -1;             // came with the last bytes, for SIZE
static uint64_t ids;

uint64_t next_id(void) { return ++ids; }
// What a page can cause, and how much of it waits, by view (0: requests whose view is not known). A page that says more than the runner takes loses its
// process; the other views go on.
static GHashTable *waiting;             // view -> Waits
typedef struct { size_t bytes; bool stopped; } Waits;
static unsigned op_of(const ApxWebOut *o) { return (unsigned)(o->p[4] | o->p[5] << 8); }
static uint32_t view_in(const ApxWebOut *o) { uint32_t v; memcpy(&v, o->p + 6, 4); return v; }
static bool by_page(unsigned op)
{
    switch (op) {
    case APXWEB_READY: case APXWEB_ERROR: case APXWEB_PONG: case APXWEB_ENDED: case APXWEB_RESULT: case APXWEB_FENCED: case APXWEB_HISTORY_IS: case APXWEB_REQUEST_STOP: case APXWEB_TAKEN: return false;
    }
    return true;
}
static Waits *waits(uint32_t view)
{
    Waits *w = g_hash_table_lookup(waiting, GUINT_TO_POINTER(view));
    if (!w) g_hash_table_insert(waiting, GUINT_TO_POINTER(view), w = g_new0(Waits, 1));
    return w;
}
static void count(const ApxWebOut *o, bool more)
{
    if (!by_page(op_of(o))) return;
    Waits *w = waits(view_in(o));
    if (more) w->bytes += o->n; else if (!(w->bytes -= o->n)) { if (!w->stopped) g_hash_table_remove(waiting, GUINT_TO_POINTER(view_in(o))); }
}
static gboolean end_page(gpointer view)
{
    View *v = g_hash_table_lookup(views, view);
    if (v) webkit_web_view_terminate_web_process(v->web);          // ENDED follows, and `stopped` ends with it
    return G_SOURCE_REMOVE;
}
static void stop_page(uint32_t view)
{
    Waits *w = waits(view);
    if (w->stopped) return;
    w->stopped = true;
    // what nobody waits for an answer to goes; not the first, of which a part may be sent
    for (GList *l = outgoing.head ? outgoing.head->next : NULL, *next; l; l = next) {
        ApxWebOut *o = l->data;
        unsigned op = op_of(o);
        next = l->next;
        if (view_in(o) != view || (op != APXWEB_MESSAGE && op != APXWEB_GAP)) continue;
        outgoing_bytes -= o->n; w->bytes -= o->n;
        free(o->p); g_free(o);
        g_queue_delete_link(&outgoing, l);
    }
    if (view) g_idle_add_full(G_PRIORITY_HIGH, end_page, GUINT_TO_POINTER(view), NULL); else w->stopped = false;
    say_gap(view, "too much at once from a page, more than %d MB: %s", PAGE_WAITING >> 20, view ? "it was ended" : "its requests fail");
}
static gboolean writable(int fd, GIOCondition c, gpointer data)
{
    (void)c; (void)data;
    ApxWebOut *o;
    while ((o = g_queue_peek_head(&outgoing))) {
        ssize_t n = send(fd, o->p + outgoing_at, o->n - outgoing_at, MSG_DONTWAIT | MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EINTR) continue;
            if (errno == EAGAIN) return G_SOURCE_CONTINUE;
            g_main_loop_quit(loop);         // the runner is gone
            break;
        }
        outgoing_at += (size_t)n;
        outgoing_bytes -= (size_t)n;
        taken_at = g_get_monotonic_time();
        if (outgoing_at < o->n) continue;
        outgoing_at = 0;
        count(o, false);
        free(o->p); g_free(g_queue_pop_head(&outgoing));
    }
    writer = 0;
    return G_SOURCE_REMOVE;
}
// That much waits only for a while: a runner that takes none of it has forgotten us
static guint impatient;
static gboolean runner_reads(gpointer data)
{
    (void)data;
    if (outgoing_bytes <= MOST_WAITING) { impatient = 0; return G_SOURCE_REMOVE; }
    if (g_get_monotonic_time() - taken_at > PATIENCE) { g_printerr("apksim-web: the runner does not read\n"); _exit(72); }
    return G_SOURCE_CONTINUE;
}
// False: it was not sent, as it is too long (an address of the page's can be) or its page has said too much. Whoever waits for its answer has to be told.
bool send_out(ApxWebOut *o)
{
    unsigned op = op_of(o);
    uint32_t view = view_in(o);
    bool page = by_page(op);
    if (!apxweb_end(o)) {
        size_t n = o->n;
        free(o->p);
        if (op != APXWEB_GAP) say_gap(view, "%s is too long: %zu MB", apxweb_name(op), n >> 20);
        return false;
    }
    if (page) {
        Waits *w = g_hash_table_lookup(waiting, GUINT_TO_POINTER(view));
        if (op == APXWEB_GAP) { if (w && w->bytes > PAGE_WAITING + (1 << 20)) { free(o->p); return false; } } else
        if (w && (w->stopped || w->bytes + o->n > PAGE_WAITING)) { stop_page(view); free(o->p); return false; }
    }
    if (!outgoing.length) taken_at = g_get_monotonic_time();
    outgoing_bytes += o->n;
    if (outgoing_bytes > MOST_WAITING) {        // the runner is too slow for us: whoever has the most there has to go
        if (!impatient) impatient = g_timeout_add(500, runner_reads, NULL);
        GHashTableIter i;
        gpointer v, w, most = NULL;
        size_t bytes = 0;
        g_hash_table_iter_init(&i, waiting);
        while (g_hash_table_iter_next(&i, &v, &w)) if (((Waits *)w)->bytes > bytes && !((Waits *)w)->stopped) { bytes = ((Waits *)w)->bytes; most = v; }
        if (bytes) stop_page(GPOINTER_TO_UINT(most));
    }
    count(o, true);
    g_queue_push_tail(&outgoing, g_memdup2(o, sizeof *o));
    if (!writer) writer = g_unix_fd_add(RUNNER, G_IO_OUT, writable, NULL);
    return true;
}
static void flush_now(void)
{
    ApxWebOut *o;
    fcntl(RUNNER, F_SETFL, fcntl(RUNNER, F_GETFL) & ~O_NONBLOCK);
    struct timeval t = { .tv_sec = 1 };
    setsockopt(RUNNER, SOL_SOCKET, SO_SNDTIMEO, &t, sizeof t);
    for (; (o = g_queue_pop_head(&outgoing)); outgoing_at = 0) if (send(RUNNER, o->p + outgoing_at, o->n - outgoing_at, MSG_NOSIGNAL) < 0) return;
}
static void refuse(unsigned op, uint32_t view, uint64_t id, const char *why)
{
    ApxWebOut o = apxweb_begin(APXWEB_ERROR, view, id);
    apxweb_put_u32(&o, op); apxweb_put_text(&o, why);
    send_out(&o);
}
_Noreturn void broken(const char *format, ...)
{
    va_list a;
    va_start(a, format);
    g_autofree char *s = g_strdup_vprintf(format, a);
    va_end(a);
    g_printerr("apksim-web: the runner's messages make no sense: %s\n", s);
    refuse(0, 0, 0, s);
    flush_now();
    _exit(70);
}
void say_gap(uint32_t view, const char *format, ...)
{
    va_list a;
    va_start(a, format);
    g_autofree char *s = g_strdup_vprintf(format, a), *valid = g_utf8_make_valid(s, -1);
    va_end(a);
    ApxWebOut o = apxweb_begin(APXWEB_GAP, view, 0);
    apxweb_put_text(&o, valid);
    send_out(&o);
}
char *text_of(ApxWebIn *in) { ApxWebText t = apxweb_text(in); return g_strndup(t.p, t.n); }
// Texts that are only shown. An address is never shortened: a decision may hang on it.
static void put_short(ApxWebOut *o, const char *s)
{
    enum { MOST = 64 << 10 };
    g_autofree char *v = s ? g_utf8_make_valid(s, (gssize)strnlen(s, MOST + 4)) : NULL;
    if (v && strlen(v) > MOST) { char *end = v + MOST; while ((*end & 0xC0) == 0x80) end--; *end = 0; g_autofree char *more = g_strconcat(v, "…", NULL); apxweb_put_text(o, more); }
    else apxweb_put_text(o, v);
}
static void put_valid(ApxWebOut *o, const char *s) { g_autofree char *v = s ? g_utf8_make_valid(s, -1) : NULL; apxweb_put_text(o, v); }
uint32_t view_of_page(guint64 page)
{
    GHashTableIter i;
    gpointer v;
    g_hash_table_iter_init(&i, views);
    while (g_hash_table_iter_next(&i, NULL, &v)) if (webkit_web_view_get_page_id(((View *)v)->web) == page) return ((View *)v)->id;
    return 0;
}
uint32_t view_of(WebKitWebView *w) { View *v = w ? g_object_get_data(G_OBJECT(w), "view") : NULL; return v ? v->id : 0; }

static void result(uint32_t view, uint64_t id, unsigned kind, const void *value, size_t n, const char *text, unsigned line, unsigned column, const char *address)
{
    static const uint8_t undefined = APXWEB_UNDEFINED;
    ApxWebOut o = apxweb_begin(APXWEB_RESULT, view, id);
    apxweb_put_u32(&o, kind); apxweb_put(&o, n ? value : &undefined, n ? n : 1); put_valid(&o, text);
    apxweb_put_u32(&o, line); apxweb_put_u32(&o, column); put_valid(&o, address);
    if (!send_out(&o)) refuse(APXWEB_EVAL, view, id, "the answer is too long");
}

// --- pictures ---
static void send_picture(View *v)
{
    int into = -1;
    if (!v->waiting || !v->memory) return;
    if ((uint32_t)wpe_buffer_get_width(v->waiting) != v->width || (uint32_t)wpe_buffer_get_height(v->waiting) != v->height) return;     // of the size before
    for (int i = 0; i < APXWEB_PICTURES; i++) if (!v->held[i] && i != v->last) into = i;
    if (into < 0) return;               // FRAME_DONE brings us back
    g_autoptr(GError) e = NULL;
    GBytes *pixels = wpe_buffer_import_to_pixels(v->waiting, &e);
    gsize n = 0;
    const uint8_t *from = pixels ? g_bytes_get_data(pixels, &n) : NULL;
    size_t row = (size_t)v->width * 4;                                              // not padded, by its documentation
    if (!from || n < row * v->height) { say_gap(v->id, "a picture that cannot be read: %s", e ? e->message : "its size is wrong"); g_clear_object(&v->waiting); return; }
    // what is different from the picture before; the runner only reads it, so it can be compared with
    uint32_t top = 0, bottom = v->height, left = 0, right = v->width;
    const uint8_t *was = v->last >= 0 ? v->memory + v->bytes / APXWEB_PICTURES * (size_t)v->last : NULL;
    if (was) {
        while (top < bottom && !memcmp(from + row * top, was + row * top, row)) top++;
        while (bottom > top && !memcmp(from + row * (bottom - 1), was + row * (bottom - 1), row)) bottom--;
        if (top == bottom) { g_clear_object(&v->waiting); return; }         // the same picture is not news
        uint32_t l = v->width, r = 0;
        for (uint32_t y = top; y < bottom; y++) {
            const uint32_t *a = (const uint32_t *)(const void *)(from + row * y), *b = (const uint32_t *)(const void *)(was + row * y);
            for (uint32_t x = 0; x < l; x++) if (a[x] != b[x]) l = x;
            for (uint32_t x = v->width; x > r; x--) if (a[x - 1] != b[x - 1]) { r = x; break; }
        }
        left = l; right = r;
    }
    uint8_t *to = v->memory + v->bytes / APXWEB_PICTURES * (size_t)into;
    memcpy(to, from, row * v->height);
    v->held[into] = true;
    v->last = into;
    g_clear_object(&v->waiting);
    ApxWebOut o = apxweb_begin(APXWEB_FRAME, v->id, 0);
    const uint32_t f[] = { (uint32_t)into, (uint32_t)v->generation, v->width, v->height, left, top, right - left, bottom - top };
    for (size_t i = 0; i < G_N_ELEMENTS(f); i++) apxweb_put_u32(&o, f[i]);
    apxweb_put_u64(&o, ++v->sequence);
    send_out(&o);
}
static void rendered(WPEView *w, WPEBuffer *b, gpointer data)
{
    (void)w;
    View *v = data;
    v->drawings++;
    v->drawn = true;
    g_set_object(&v->waiting, b);
    send_picture(v);
}
static void size_view(View *v, ApxWebMessage *m)
{
    uint32_t w = apxweb_u32(&m->in), h = apxweb_u32(&m->in);
    double scale = apxweb_f64(&m->in);
    uint32_t generation = apxweb_u32(&m->in);
    uint64_t bytes = apxweb_u64(&m->in), one = apxweb_picture_bytes(w, h, scale);
    int fd = descriptor;
    descriptor = -1;
    struct stat s;
    if (!one || bytes != one * APXWEB_PICTURES || fd < 0 || fstat(fd, &s) || !S_ISREG(s.st_mode) || (uint64_t)s.st_size < bytes) broken("SIZE: %ux%u at %g with %llu bytes of memory", w, h, scale, (unsigned long long)bytes);
    void *p = mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (p == MAP_FAILED) broken("SIZE: %s", g_strerror(errno));
    if (v->memory) munmap(v->memory, v->bytes);
    v->memory = p; v->bytes = bytes; v->generation = generation; v->last = -1;
    v->width = apxweb_pixels(w, scale); v->height = apxweb_pixels(h, scale);
    memset(v->held, 0, sizeof v->held);
    g_clear_object(&v->waiting);
    WPEToplevel *t = wpe_view_get_toplevel(v->wpe);
    wpe_toplevel_scale_changed(t, scale);
    wpe_toplevel_resize(t, (int)w, (int)h);
    if (!v->started) {
        v->started = true;
        wpe_view_map(v->wpe);
        wpe_view_set_visible(v->wpe, TRUE);
        wpe_view_focus_in(v->wpe);
    }
}

// --- a picture that shows what scripts have done ---
typedef struct { uint32_t id; uint64_t question, drawings; gint64 until; bool ready; int refs; } Fence;
static void put_scripts(View *v);
static View *view_by(uint32_t id) { return g_hash_table_lookup(views, GUINT_TO_POINTER(id)); }
static void fence_unref(Fence *f) { if (!--f->refs) g_free(f); }
static gboolean fence_look(gpointer data)
{
    // The page has drawn (frames.js); what was on its way to us then is behind these pictures
    enum { MANY = 3 };
    Fence *f = data;
    View *v = view_by(f->id);
    if (v && g_get_monotonic_time() < f->until && (!f->ready || v->drawings < f->drawings + MANY || v->waiting)) return G_SOURCE_CONTINUE;
    if (v) {
        if (f->ready) webkit_web_view_send_message_to_page(v->web, webkit_user_message_new("unfence", NULL), NULL, NULL, NULL);
        ApxWebOut o = apxweb_begin(APXWEB_FENCED, v->id, f->question);
        apxweb_put_u64(&o, v->sequence);
        send_out(&o);
    }
    fence_unref(f);
    return G_SOURCE_REMOVE;
}
static void fence_ready(GObject *w, GAsyncResult *r, gpointer data)
{
    Fence *f = data;
    g_autoptr(WebKitUserMessage) m = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(w), r, NULL);
    GVariant *p = m ? webkit_user_message_get_parameters(m) : NULL;
    View *v = view_by(f->id);
    guint kind = 1;
    g_autoptr(GVariant) value = NULL;
    if (p && g_variant_is_of_type(p, G_VARIANT_TYPE("(uaysuus)"))) g_variant_get(p, "(u@aysuus)", &kind, &value, NULL, NULL, NULL, NULL);
    gsize n = 0;
    const uint8_t *tag = value ? g_variant_get_fixed_array(value, &n, 1) : NULL;
    if (v && !kind && n == 1 && *tag == APXWEB_TRUE) { f->ready = true; f->drawings = v->drawings; }
    else f->until = 0;          // there is nothing that draws: a hidden view, or a page that is gone
    fence_unref(f);
}

// --- questions to the page's process ---
typedef struct { uint32_t view; uint64_t id; } Question;
static void answered(GObject *w, GAsyncResult *r, gpointer data)
{
    Question *q = data;
    g_autoptr(GError) e = NULL;
    g_autoptr(WebKitUserMessage) m = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(w), r, &e);
    GVariant *p = m ? webkit_user_message_get_parameters(m) : NULL;
    if (!p || !g_variant_is_of_type(p, G_VARIANT_TYPE("(uaysuus)"))) result(q->view, q->id, APXWEB_RESULT_GONE, NULL, 0, "The page's process ended", 0, 0, "");
    else {
        guint kind, line, column;
        const char *text, *address;
        g_autoptr(GVariant) bytes = NULL;
        g_variant_get(p, "(u@ay&suu&s)", &kind, &bytes, &text, &line, &column, &address);
        gsize n;
        const void *value = g_variant_get_fixed_array(bytes, &n, 1);
        if (kind > APXWEB_RESULT_GONE || !apxweb_is_value(value, n) || n + strlen(text) + strlen(address) > APXWEB_LIMIT - 100)
            result(q->view, q->id, APXWEB_RESULT_UNSUPPORTED, NULL, 0, "The page's process gave what is not a value", 0, 0, "");
        else result(q->view, q->id, kind, value, n, text, line, column, address);
    }
    g_free(q);
}
static void question(View *v, uint64_t id, const char *name, GVariant *parameters)
{
    Question *q = g_new0(Question, 1);
    *q = (Question){ v->id, id };
    webkit_web_view_send_message_to_page(v->web, webkit_user_message_new(name, parameters), NULL, answered, q);
}

// --- which frame navigates ---
static void free_told(gpointer p) { Told *t = p; g_free(t->kind); g_free(t->address); g_free(t->from); g_free(t->to); g_free(t->how); g_free(t); }
static Told *read_told(GVariant *p)
{
    if (!p || !g_variant_is_of_type(p, G_VARIANT_TYPE("(sststbssb)"))) return NULL;
    Told *t = g_new0(Told, 1);
    g_variant_get(p, "(sststbssb)", &t->kind, &t->address, &t->source, &t->from, &t->target, &t->target_main, &t->to, &t->how, &t->alone);
    t->when = g_get_monotonic_time();
    return t;
}
typedef struct { uint32_t view; uint64_t id; WebKitPolicyDecision *decision; WebKitPolicyDecisionType type; Told *hit; bool sure, into_main, late; } Decision;      // late: about the main frame, when its answer is there
typedef struct { uint64_t id; uint32_t view; guint64 number; } Reply;      // a MESSAGE that waits for its REPLY; number: the page's process gave it
static void free_decision(gpointer p) { Decision *d = p; if (d->decision) { webkit_policy_decision_ignore(d->decision); g_object_unref(d->decision); } if (d->hit) free_told(d->hit); g_free(d); }
static void ask_policy(Decision *d, Told *t, bool ours)
{
    unsigned kind = APXWEB_POLICY_NAVIGATION, type = WEBKIT_NAVIGATION_TYPE_OTHER, flags = 0, status = 0;
    const char *method = "GET", *address = "", *mime = "";
    if (d->late) {
        address = webkit_uri_response_get_uri(webkit_response_policy_decision_get_response(WEBKIT_RESPONSE_POLICY_DECISION(d->decision)));
        flags = APXWEB_POLICY_TARGET | APXWEB_POLICY_TARGET_MAIN | APXWEB_POLICY_ASSUMED;
    } else if (d->type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
        WebKitResponsePolicyDecision *r = WEBKIT_RESPONSE_POLICY_DECISION(d->decision);
        WebKitURIResponse *a = webkit_response_policy_decision_get_response(r);
        kind = APXWEB_POLICY_RESPONSE;
        address = webkit_uri_response_get_uri(a); status = webkit_uri_response_get_status_code(a); mime = webkit_uri_response_get_mime_type(a);
        if (webkit_response_policy_decision_is_main_frame_main_resource(r)) flags |= APXWEB_POLICY_TARGET | APXWEB_POLICY_TARGET_MAIN;
        if (webkit_response_policy_decision_is_mime_type_supported(r)) flags |= APXWEB_POLICY_SHOWS;
    } else {
        WebKitNavigationAction *a = webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(d->decision));
        WebKitURIRequest *r = webkit_navigation_action_get_request(a);
        address = webkit_uri_request_get_uri(r);
        method = webkit_uri_request_get_http_method(r);
        type = webkit_navigation_action_get_navigation_type(a);
        if (webkit_navigation_action_is_user_gesture(a)) flags |= APXWEB_POLICY_GESTURE;
        if (webkit_navigation_action_is_redirect(a)) flags |= APXWEB_POLICY_REDIRECT;
        if (d->type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) kind = APXWEB_POLICY_WINDOW;
        if (ours) flags |= APXWEB_POLICY_TARGET | APXWEB_POLICY_TARGET_MAIN;
        if (t && t->source) flags |= APXWEB_POLICY_SOURCE;
        if (t && t->target && kind == APXWEB_POLICY_NAVIGATION) flags |= APXWEB_POLICY_TARGET | (t->target_main ? APXWEB_POLICY_TARGET_MAIN : 0);
        if (!ours && !d->sure) flags |= APXWEB_POLICY_ASSUMED;
    }
    d->into_main = kind == APXWEB_POLICY_NAVIGATION && flags & APXWEB_POLICY_TARGET_MAIN;
    ApxWebOut o = apxweb_begin(APXWEB_POLICY, d->view, d->id);
    apxweb_put_u32(&o, kind); apxweb_put_u32(&o, type); apxweb_put_u32(&o, flags);
    put_valid(&o, method ? method : "GET"); put_valid(&o, address);
    apxweb_put_u64(&o, t ? t->source : 0); put_valid(&o, t ? t->from : "");
    apxweb_put_u64(&o, t && kind == APXWEB_POLICY_NAVIGATION ? t->target : 0); put_valid(&o, t && kind == APXWEB_POLICY_NAVIGATION ? t->to : "");
    apxweb_put_u32(&o, status); put_valid(&o, mime);
    if (!send_out(&o)) g_hash_table_remove(decisions, &d->id);          // refused, as nobody can be asked
}
static void found(GObject *w, GAsyncResult *r, gpointer data)
{
    uint64_t *id = data;
    g_autoptr(WebKitUserMessage) m = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(w), r, NULL);
    Decision *d = g_hash_table_lookup(decisions, id);
    Told *t = m ? read_told(webkit_user_message_get_parameters(m)) : NULL;
    if (d && !d->hit) d->sure = t && t->alone;
    // A script's navigation: of the frame above, if that names this address for this frame, else of the frame itself
    if (d && d->hit) ask_policy(d, t && t->source && t->target == d->hit->target ? t : d->hit, false);
    else if (d) ask_policy(d, t, false);
    if (t) free_told(t);
    g_free(id);
}
static bool same_address(const Told *t, const char *address)
{
    if (strcmp(t->kind, "form")) return !strcmp(t->address, address);
    size_t n = strcspn(t->address, "?#"), k = strcspn(address, "?#");       // a form's fields are in the address by now
    return n == k && !strncmp(t->address, address, n);
}
// The newest of `kind` for this address (of taps only the last one of all counts), else the newest that a frame has said of its own navigation. All for
// this address are used up.
static Told *pick(View *v, const char *address, const char *kind)
{
    gint64 now = g_get_monotonic_time();
    bool taps = !strcmp(kind, "tap"), tapped = false, found = false;
    Told *hit = NULL;
    for (GList *l = v->told.tail, *before; l; l = before) {
        before = l->prev;
        Told *t = l->data;
        bool old = now - t->when > 2 * G_USEC_PER_SEC, same = same_address(t, address), is = !strcmp(t->kind, kind) && !(taps && tapped);
        tapped |= !strcmp(t->kind, "tap");
        if (!old && !same) continue;
        g_queue_delete_link(&v->told, l);
        if (!old && ((is && !found) || (!hit && !strcmp(t->kind, "navigate")))) { found |= is; if (hit) free_told(hit); hit = t; }
        else free_told(t);
    }
    return hit;
}
static gboolean decide(WebKitWebView *w, WebKitPolicyDecision *decision, WebKitPolicyDecisionType type, gpointer data)
{
    (void)w;
    View *v = data;
    Decision *d = g_new0(Decision, 1);
    *d = (Decision){ v->id, next_id(), g_object_ref(decision), type, NULL, false, false, false };
    g_hash_table_insert(decisions, &d->id, d);
    if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
        // Which frame navigates is known from the page, and that can be led astray (forging in tests/protocol.py). The engine itself says it only now.
        WebKitResponsePolicyDecision *r = WEBKIT_RESPONSE_POLICY_DECISION(decision);
        const char *address = webkit_uri_response_get_uri(webkit_response_policy_decision_get_response(r));
        size_t n = strcspn(address, "#");
        d->late = webkit_response_policy_decision_is_main_frame_main_resource(r) && !(v->main_load && strcspn(v->main_load, "#") == n && !strncmp(v->main_load, address, n));
        ask_policy(d, NULL, false);
        return TRUE;
    }
    WebKitNavigationAction *a = webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(decision));
    const char *address = webkit_uri_request_get_uri(webkit_navigation_action_get_request(a));
    if (v->own_load && type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION && (!*v->own_load || !strcmp(v->own_load, address))) {
        g_clear_pointer(&v->own_load, g_free);
        ask_policy(d, NULL, true);
        return TRUE;
    }
    // What the frame itself has said just before, else whoever holds a frame for that address. An event of the page tells only of the navigation that the
    // engine says it is, as a page can make events that lead nowhere. A mouse button is there only when the user's own click goes where its link does, and
    // not for click() or a location that is set in a listener: then the frame of the last tap is sure to be the source.
    WebKitNavigationType how = webkit_navigation_action_get_navigation_type(a);
    bool pressed = how == WEBKIT_NAVIGATION_TYPE_LINK_CLICKED && webkit_navigation_action_get_mouse_button(a);
    const char *kind = pressed ? "tap" : how == WEBKIT_NAVIGATION_TYPE_LINK_CLICKED ? "click" : how == WEBKIT_NAVIGATION_TYPE_FORM_SUBMITTED || how == WEBKIT_NAVIGATION_TYPE_FORM_RESUBMITTED ? "form" : "navigate";
    Told *hit = pick(v, address, kind);
    d->sure = hit && (hit->alone || (pressed && !strcmp(hit->kind, "tap") && (hit->target_main || *hit->how)));      // a listener can still change the target to another frame
    if (hit && !*hit->how && !strcmp(hit->kind, "navigate") && !d->sure && type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) d->hit = g_steal_pointer(&hit);
    if (hit && !*hit->how) { ask_policy(d, hit, false); free_told(hit); return TRUE; }
    if (hit && type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) { ask_policy(d, hit, false); free_told(hit); return TRUE; }
    if (hit) free_told(hit);
    webkit_web_view_send_message_to_page(v->web, webkit_user_message_new("find", g_variant_new_string(address)), NULL, found, g_memdup2(&d->id, sizeof d->id));
    return TRUE;
}
static gboolean page_says(WebKitWebView *w, WebKitUserMessage *m, gpointer data)
{
    (void)w;
    View *v = data;
    const char *name = webkit_user_message_get_name(m);
    GVariant *p = webkit_user_message_get_parameters(m);
    if (!strcmp(name, "told")) {
        Told *t = read_told(p);
        if (t) g_queue_push_tail(&v->told, t);
        if (v->told.length > 64) free_told(g_queue_pop_head(&v->told));
    } else if (!strcmp(name, "message") && p && g_variant_is_of_type(p, G_VARIANT_TYPE("(sstbsstay)"))) {
        const char *handler, *world, *address, *origin;
        guint64 frame, number;
        gboolean is_main, ours = FALSE;
        g_autoptr(GVariant) bytes = NULL;
        g_variant_get(p, "(&s&stb&s&st@ay)", &handler, &world, &frame, &is_main, &address, &origin, &number, &bytes);
        for (char **p = v->handlers; *p; p += 3) ours |= !strcmp(p[0], handler) && !strcmp(p[1], world) && !*p[2] == !number;
        gsize size;
        const void *value = g_variant_get_fixed_array(bytes, &size, 1);
        if (!ours || !apxweb_is_value(value, size) || size + strlen(address) + strlen(origin) > APXWEB_LIMIT - 4096) return TRUE;
        uint64_t id = 0;
        if (number) {
            Reply *r = g_new0(Reply, 1);
            *r = (Reply){ id = next_id(), v->id, number };
            g_hash_table_insert(replies, &r->id, r);
        }
        ApxWebOut o = apxweb_begin(APXWEB_MESSAGE, v->id, id);
        apxweb_put_text(&o, handler); apxweb_put_text(&o, world); apxweb_put_u64(&o, frame); apxweb_put_u32(&o, is_main != 0);
        put_valid(&o, address); put_valid(&o, origin); apxweb_put(&o, value, size);
        send_out(&o);
    } else if (!strcmp(name, "asks") && p && g_variant_is_of_type(p, G_VARIANT_TYPE("(tbss)"))) {
        g_free(v->asks.address); g_free(v->asks.origin);
        g_variant_get(p, "(tbss)", &v->asks.frame, &v->asks.is_main, &v->asks.address, &v->asks.origin);
        v->asks.when = g_get_monotonic_time();
    } else if (!strcmp(name, "reads?")) webkit_user_message_send_reply(m, webkit_user_message_new("reads", g_variant_new_string(v->reads ? v->reads : "")));
    return TRUE;
}

// --- what a view tells ---
static gboolean send_state(gpointer data)
{
    View *v = view_by(GPOINTER_TO_UINT(data));
    if (!v) return G_SOURCE_REMOVE;
    v->state_waits = false;
    ApxWebOut o = apxweb_begin(APXWEB_STATE, v->id, 0);
    put_valid(&o, webkit_web_view_get_uri(v->web)); put_short(&o, webkit_web_view_get_title(v->web));
    apxweb_put_f64(&o, webkit_web_view_get_estimated_load_progress(v->web));
    apxweb_put_u32(&o, (webkit_web_view_is_loading(v->web) ? 1 : 0) | (webkit_web_view_can_go_back(v->web) ? 2 : 0) | (webkit_web_view_can_go_forward(v->web) ? 4 : 0));
    send_out(&o);
    return G_SOURCE_REMOVE;
}
static void state(View *v) { if (!v->state_waits) { v->state_waits = true; g_idle_add_full(G_PRIORITY_DEFAULT, send_state, GUINT_TO_POINTER(v->id), NULL); } }
static void noticed(GObject *w, GParamSpec *p, gpointer data) { (void)w; (void)p; state(data); }
static void loads(WebKitWebView *w, WebKitLoadEvent e, gpointer data)
{
    View *v = data;
    send_state(GUINT_TO_POINTER(v->id));            // so that the address and the title are known when the event is read
    ApxWebOut o = apxweb_begin(APXWEB_LOAD_STATE, v->id, 0);
    apxweb_put_u32(&o, e); put_valid(&o, webkit_web_view_get_uri(w));
    send_out(&o);
    if (e == WEBKIT_LOAD_COMMITTED) g_clear_pointer(&v->own_load, g_free);
}
static gboolean load_failed(WebKitWebView *w, WebKitLoadEvent e, const char *address, GError *error, gpointer data)
{
    (void)w; (void)e;
    View *v = data;
    int code = -1;
    g_autofree char *text = NULL;
    if (!request_error(address, &code, &text)) {
        text = g_strdup(error->message);
        if (error->domain == WEBKIT_NETWORK_ERROR) code = error->code == WEBKIT_NETWORK_ERROR_CANCELLED ? -999 : -1;
        else if (error->domain == WEBKIT_POLICY_ERROR) code = error->code;      // 100 to 199, the numbers of WebKitErrorDomain
    }
    g_clear_pointer(&v->own_load, g_free);
    ApxWebOut o = apxweb_begin(APXWEB_FAILED, v->id, 0);
    put_valid(&o, address); apxweb_put_u32(&o, (uint32_t)code); put_short(&o, text);
    send_out(&o);
    return TRUE;            // no page of the engine's own
}
static void forget_replies(uint32_t view)
{
    GHashTableIter i;
    gpointer r;
    g_hash_table_iter_init(&i, replies);
    while (g_hash_table_iter_next(&i, NULL, &r)) if (((Reply *)r)->view == view) g_hash_table_iter_remove(&i);
}
static void ended(WebKitWebView *w, WebKitWebProcessTerminationReason r, gpointer data)
{
    (void)w;
    View *v = data;
    g_queue_clear_full(&v->told, free_told);
    waits(v->id)->stopped = false;
    forget_replies(v->id);
    ApxWebOut o = apxweb_begin(APXWEB_ENDED, v->id, 0);
    apxweb_put_u32(&o, r);
    send_out(&o);
}
static void responsive(GObject *w, GParamSpec *p, gpointer data)
{
    (void)p;
    ApxWebOut o = apxweb_begin(APXWEB_RESPONSIVE, ((View *)data)->id, 0);
    apxweb_put_u32(&o, webkit_web_view_get_is_web_process_responsive(WEBKIT_WEB_VIEW(w)) != 0);
    send_out(&o);
}
typedef struct { uint64_t id; uint32_t view; WebKitScriptDialog *dialog; } Dialog;
static void free_dialog(gpointer p) { Dialog *d = p; webkit_script_dialog_close(d->dialog); webkit_script_dialog_unref(d->dialog); g_free(d); }
static gboolean dialog(WebKitWebView *w, WebKitScriptDialog *s, gpointer data)
{
    (void)w;
    Dialog *d = g_new0(Dialog, 1);
    *d = (Dialog){ next_id(), ((View *)data)->id, webkit_script_dialog_ref(s) };
    g_hash_table_insert(dialogs, &d->id, d);
    WebKitScriptDialogType type = webkit_script_dialog_get_dialog_type(s);
    ApxWebOut o = apxweb_begin(APXWEB_DIALOG, d->view, d->id);
    apxweb_put_u32(&o, type); put_short(&o, webkit_script_dialog_get_message(s));
    put_short(&o, type == WEBKIT_SCRIPT_DIALOG_PROMPT ? webkit_script_dialog_prompt_get_default_text(s) : "");
    View *v = data;
    bool known = v->asks.when && g_get_monotonic_time() - v->asks.when < G_USEC_PER_SEC && type != WEBKIT_SCRIPT_DIALOG_BEFORE_UNLOAD_CONFIRM;
    v->asks.when = 0;
    apxweb_put_u64(&o, known ? v->asks.frame : 0); apxweb_put_u32(&o, known && v->asks.is_main);
    put_valid(&o, known ? v->asks.address : ""); put_valid(&o, known ? v->asks.origin : "");
    if (!send_out(&o)) g_hash_table_remove(dialogs, &d->id);
    return TRUE;
}
static gboolean permission(WebKitWebView *w, WebKitPermissionRequest *r, gpointer data) { (void)w; say_gap(((View *)data)->id, "a permission: %s", G_OBJECT_TYPE_NAME(r)); webkit_permission_request_deny(r); return TRUE; }
static gboolean chooser(WebKitWebView *w, WebKitFileChooserRequest *r, gpointer data) { (void)w; say_gap(((View *)data)->id, "choosing a file"); webkit_file_chooser_request_cancel(r); return TRUE; }
static gboolean authenticate(WebKitWebView *w, WebKitAuthenticationRequest *r, gpointer data) { (void)w; (void)data; webkit_authentication_request_authenticate(r, NULL); return TRUE; }    // the runner has seen the 401 before the engine, whose page is then shown
static gboolean full_screen(WebKitWebView *w, gpointer data) { (void)w; say_gap(((View *)data)->id, "full screen"); return TRUE; }
// window.open wants its window now, and the runner's answer takes a while: the page waits, and all else goes on in a loop of its own.
typedef struct Opening { uint64_t id; uint32_t view, answer; GMainLoop *loop; struct Opening *next; } Opening;
static Opening *openings;
static bool opened(uint64_t id, uint32_t view, uint32_t answer)     // false: there is no such question
{
    bool found = false;
    for (Opening *o = openings; o; o = o->next)
        if (id ? o->id == id : o->view == view) { o->answer = answer; g_main_loop_quit(o->loop); found = true; }
    return found;
}
static void closed(WebKitWebView *w, gpointer data) { (void)w; ApxWebOut o = apxweb_begin(APXWEB_CLOSED, ((View *)data)->id, 0); send_out(&o); }
static WebKitWebView *window(WebKitWebView *w, WebKitNavigationAction *a, gpointer data)
{
    uint32_t id = ((View *)data)->id;
    WebKitURIRequest *r = webkit_navigation_action_get_request(a);
    g_autoptr(WebKitWebView) held = g_object_ref(w);
    Opening q = { next_id(), id, 0, g_main_loop_new(NULL, false), openings };
    ApxWebOut o = apxweb_begin(APXWEB_POLICY, id, q.id);
    apxweb_put_u32(&o, APXWEB_POLICY_OPEN); apxweb_put_u32(&o, webkit_navigation_action_get_navigation_type(a));
    apxweb_put_u32(&o, APXWEB_POLICY_ASSUMED | (webkit_navigation_action_is_user_gesture(a) ? APXWEB_POLICY_GESTURE : 0));
    put_valid(&o, webkit_uri_request_get_http_method(r) ? webkit_uri_request_get_http_method(r) : "GET"); put_valid(&o, webkit_uri_request_get_uri(r));
    apxweb_put_u64(&o, 0); apxweb_put_text(&o, ""); apxweb_put_u64(&o, 0); apxweb_put_text(&o, ""); apxweb_put_u32(&o, 0); apxweb_put_text(&o, "");
    if (send_out(&o)) { openings = &q; g_main_loop_run(q.loop); }
    for (Opening **p = &openings; *p; p = &(*p)->next) if (*p == &q) { *p = q.next; break; }
    g_main_loop_unref(q.loop);
    View *v = q.answer ? view_by(q.answer) : NULL;
    return v && v->opener == w ? v->web : NULL;
}

// --- typing ---
typedef struct { WebKitInputMethodContextClass parent; } InputClass;
G_DEFINE_TYPE(Input, input, WEBKIT_TYPE_INPUT_METHOD_CONTEXT)
static void input_init(Input *i) { (void)i; }
static void input_tell(Input *i, bool on)
{
    WebKitInputMethodContext *c = WEBKIT_INPUT_METHOD_CONTEXT(i);
    i->editing = on;
    if (!i->view) return;
    ApxWebOut o = apxweb_begin(APXWEB_EDITING, i->view->id, 0);
    apxweb_put_u32(&o, on); apxweb_put_u32(&o, webkit_input_method_context_get_input_purpose(c)); apxweb_put_u32(&o, webkit_input_method_context_get_input_hints(c));
    send_out(&o);
}
static void input_in(WebKitInputMethodContext *c) { input_tell((Input *)c, true); }
static void input_out(WebKitInputMethodContext *c) { input_tell((Input *)c, false); }
static gboolean input_key(WebKitInputMethodContext *c, gpointer e) { (void)c; (void)e; return FALSE; }
static void input_nothing(WebKitInputMethodContext *c) { (void)c; }
static void input_area(WebKitInputMethodContext *c, int x, int y, int w, int h) { (void)c; (void)x; (void)y; (void)w; (void)h; }
static void input_around(WebKitInputMethodContext *c, const char *t, guint n, guint a, guint b) { (void)c; (void)t; (void)n; (void)a; (void)b; }
static void input_preedit(WebKitInputMethodContext *c, char **t, GList **l, guint *n) { (void)c; if (t) *t = g_strdup(""); if (l) *l = NULL; if (n) *n = 0; }
static void input_enable(WebKitInputMethodContext *c, gboolean on) { (void)c; (void)on; }
static void input_class_init(InputClass *k)
{
    WebKitInputMethodContextClass *c = &k->parent;
    c->notify_focus_in = input_in; c->notify_focus_out = input_out; c->filter_key_event = input_key; c->reset = input_nothing;
    c->notify_cursor_area = input_area; c->notify_surrounding = input_around; c->get_preedit = input_preedit; c->set_enable_preedit = input_enable;
}

// --- touches that the page leaves over: a gesture controller that knows only the tap (from which WPE makes the page's click) and tells the runner ---
typedef struct { GObjectClass parent; } HandsClass;
static gboolean hands_event(WPEGestureController *c, WPEEvent *e)
{
    enum { FAR = 10, LONG = 500 };       // points, milliseconds: after that it is no tap
    Hands *h = (Hands *)c;
    View *v = h->view;
    WPEEventType t = wpe_event_get_event_type(e);
    double x = 0, y = 0;
    if (!v || t < WPE_EVENT_TOUCH_DOWN || t > WPE_EVENT_TOUCH_CANCEL) return FALSE;
    wpe_event_get_position(e, &x, &y);
    ApxWebOut o = apxweb_begin(APXWEB_TOUCH_UNUSED, v->id, 0);
    apxweb_put_u32(&o, t == WPE_EVENT_TOUCH_DOWN ? 0 : t == WPE_EVENT_TOUCH_MOVE ? 1 : t == WPE_EVENT_TOUCH_UP ? 2 : 3);
    apxweb_put_u32(&o, wpe_event_touch_get_sequence_id(e)); apxweb_put_f64(&o, x); apxweb_put_f64(&o, y);
    send_out(&o);
    guint32 now = wpe_event_get_time(e);
    h->tap = false;
    if (t == WPE_EVENT_TOUCH_DOWN) { h->may = !wpe_event_touch_get_sequence_id(e); h->x = x; h->y = y; h->when = now; }
    else if (t == WPE_EVENT_TOUCH_CANCEL || fabs(x - h->x) > FAR || fabs(y - h->y) > FAR) h->may = false;
    else if (t == WPE_EVENT_TOUCH_UP) { h->tap = h->may && now - h->when < LONG; h->may = false; }
    return h->tap;
}
static void hands_cancel(WPEGestureController *c) { ((Hands *)c)->may = ((Hands *)c)->tap = false; }
static WPEGesture hands_gesture(WPEGestureController *c) { return ((Hands *)c)->tap ? WPE_GESTURE_TAP : WPE_GESTURE_NONE; }
static gboolean hands_where(WPEGestureController *c, double *x, double *y) { Hands *h = (Hands *)c; *x = h->x; *y = h->y; return h->tap; }
static gboolean hands_delta(WPEGestureController *c, double *x, double *y) { (void)c; (void)x; (void)y; return FALSE; }
static gboolean hands_drag(WPEGestureController *c) { (void)c; return FALSE; }
static void hands_interface(WPEGestureControllerInterface *i)
{
    i->handle_event = hands_event; i->cancel = hands_cancel; i->get_gesture = hands_gesture; i->get_gesture_position = hands_where; i->get_gesture_delta = hands_delta; i->is_drag_begin = hands_drag;
}
G_DEFINE_TYPE_WITH_CODE(Hands, hands, G_TYPE_OBJECT, G_IMPLEMENT_INTERFACE(WPE_TYPE_GESTURE_CONTROLLER, hands_interface))
static void hands_init(Hands *h) { (void)h; }
static void hands_class_init(HandsClass *c) { (void)c; }

// --- views ---
static void free_view(gpointer p)
{
    View *v = p;
    GHashTableIter i;
    gpointer d;
    requests_forget(v->web);
    g_hash_table_iter_init(&i, decisions);
    while (g_hash_table_iter_next(&i, NULL, &d)) if (((Decision *)d)->view == v->id) g_hash_table_iter_remove(&i);
    g_hash_table_iter_init(&i, dialogs);
    while (g_hash_table_iter_next(&i, NULL, &d)) if (((Dialog *)d)->view == v->id) g_hash_table_iter_remove(&i);
    g_signal_handlers_disconnect_by_data(v->web, v);
    g_signal_handlers_disconnect_by_data(v->wpe, v);
    g_object_set_data(G_OBJECT(v->web), "view", NULL);
    v->input->view = NULL;
    Hands *h = g_object_get_data(G_OBJECT(v->web), "hands");
    if (h) h->view = NULL;
    g_object_unref(v->input);
    g_object_unref(v->web);
    if (v->memory) munmap(v->memory, v->bytes);
    g_clear_object(&v->waiting);
    g_queue_clear_full(&v->told, free_told);
    g_strfreev(v->handlers);
    forget_replies(v->id);
    opened(0, v->id, 0);
    g_free(v->reads); g_free(v->asks.address); g_free(v->asks.origin);
    g_ptr_array_unref(v->scripts);
    g_clear_pointer(&v->pieces, g_byte_array_unref);
    g_free(v->own_load); g_free(v->main_load);
    g_free(v);
}
static void open_view(uint32_t id, View *opener)
{
    View *v = g_new0(View, 1);
    v->id = id; v->last = -1; v->opener = opener ? opener->web : NULL;
    v->handlers = g_new0(char *, 1);
    v->scripts = g_ptr_array_new_with_free_func((GDestroyNotify)(void *)webkit_user_script_unref);
    v->web = opener ? g_object_new(WEBKIT_TYPE_WEB_VIEW, "related-view", opener->web, "settings", webkit_settings_new(), "user-content-manager", webkit_user_content_manager_new(), NULL)
        : g_object_new(WEBKIT_TYPE_WEB_VIEW, "display", display, "web-context", context, "network-session", session, "user-content-manager", webkit_user_content_manager_new(), NULL);
    g_object_ref_sink(v->web);
    g_object_set_data(G_OBJECT(v->web), "view", v);
    v->wpe = webkit_web_view_get_wpe_view(v->web);
    WebKitSettings *s = webkit_web_view_get_settings(v->web);
    if (*user_agent) webkit_settings_set_user_agent(s, user_agent);
    if (g_getenv("APXWEB_DEBUG")) webkit_settings_set_enable_write_console_messages_to_stdout(s, TRUE);
    // WPE shows its scroll bars after a load and fades them two seconds later: a page at rest is then not at rest. The runner draws its own.
    WebKitUserStyleSheet *bars = webkit_user_style_sheet_new("*::-webkit-scrollbar { display: none !important }", WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES, WEBKIT_USER_STYLE_LEVEL_USER, NULL, NULL);
    webkit_user_content_manager_add_style_sheet(webkit_web_view_get_user_content_manager(v->web), bars);
    webkit_user_style_sheet_unref(bars);
    put_scripts(v);
    v->input = g_object_new(input_get_type(), NULL);
    v->input->view = v;
    webkit_web_view_set_input_method_context(v->web, WEBKIT_INPUT_METHOD_CONTEXT(v->input));
    Hands *h = g_object_new(hands_get_type(), NULL);
    h->view = v;
    g_object_set_data_full(G_OBJECT(v->web), "hands", g_object_ref(h), g_object_unref);
    wpe_view_set_gesture_controller(v->wpe, WPE_GESTURE_CONTROLLER(h));
    g_object_unref(h);
    g_signal_connect(v->wpe, "buffer-rendered", G_CALLBACK(rendered), v);
    static const char *const watched[] = { "notify::title", "notify::uri", "notify::estimated-load-progress", "notify::is-loading" };
    for (size_t i = 0; i < G_N_ELEMENTS(watched); i++) g_signal_connect(v->web, watched[i], G_CALLBACK(noticed), v);
    g_signal_connect(v->web, "notify::is-web-process-responsive", G_CALLBACK(responsive), v);
    g_signal_connect(v->web, "load-changed", G_CALLBACK(loads), v);
    g_signal_connect(v->web, "load-failed", G_CALLBACK(load_failed), v);
    g_signal_connect(v->web, "decide-policy", G_CALLBACK(decide), v);
    g_signal_connect(v->web, "user-message-received", G_CALLBACK(page_says), v);
    g_signal_connect(v->web, "web-process-terminated", G_CALLBACK(ended), v);
    g_signal_connect(v->web, "script-dialog", G_CALLBACK(dialog), v);
    g_signal_connect(v->web, "permission-request", G_CALLBACK(permission), v);
    g_signal_connect(v->web, "run-file-chooser", G_CALLBACK(chooser), v);
    g_signal_connect(v->web, "authenticate", G_CALLBACK(authenticate), v);
    g_signal_connect(v->web, "enter-fullscreen", G_CALLBACK(full_screen), v);
    g_signal_connect(v->web, "create", G_CALLBACK(window), v);
    g_signal_connect(v->web, "close", G_CALLBACK(closed), v);
    g_hash_table_insert(views, GUINT_TO_POINTER(id), v);
}
static GPtrArray *world_names;
static GVariant *names_now(void) { static const char *none[] = { NULL }; return g_variant_new_strv(world_names->len ? (const char *const *)world_names->pdata : none, world_names->len); }
static void know_world(const char *name)
{
    if (!*name || g_ptr_array_find_with_equal_func(world_names, name, g_str_equal, NULL)) return;
    g_ptr_array_add(world_names, g_strdup(name));
    webkit_web_context_send_message_to_all_extensions(context, webkit_user_message_new("worlds", names_now()));
}
static void new_process(WebKitWebContext *c, gpointer data)
{
    (void)data;
    g_autofree char *folder = g_build_filename(g_getenv("APXWEB_HOME"), "engine/extension", NULL);
    webkit_web_context_set_web_process_extensions_directory(c, folder);
    webkit_web_context_set_web_process_extensions_initialization_user_data(c, names_now());
}
// The view's user scripts, with ours first: it gives every document its message handlers before a script of the page or of the app runs.
static void put_scripts(View *v)
{
    WebKitUserContentManager *m = webkit_web_view_get_user_content_manager(v->web);
    webkit_user_content_manager_remove_all_scripts(m);
    g_autoptr(GString) s = g_string_new(HANDLERS "([");
    g_autoptr(GPtrArray) in = g_ptr_array_new();
    g_ptr_array_add(in, "");
    for (char **p = v->handlers; *p; p++) {
        if ((p - v->handlers) % 3 == 1 && !g_ptr_array_find_with_equal_func(in, *p, g_str_equal, NULL)) g_ptr_array_add(in, *p);
        g_string_append_c(s, '"');
        for (const char *c = *p; *c; c = g_utf8_next_char(c)) {
            gunichar u = g_utf8_get_char(c);
            if (u == '"' || u == '\\' || u < 32 || u == 0x2028 || u == 0x2029) g_string_append_printf(s, "\\u%04x", u); else g_string_append_unichar(s, u);
        }
        g_string_append(s, "\",");
    }
    g_string_append(s, "])");
    for (guint i = 0; i < in->len; i++) {
        const char *world = in->pdata[i];
        WebKitUserContentInjectedFrames where = WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES;
        WebKitUserScriptInjectionTime when = WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START;
        WebKitUserScript *own = *world ? webkit_user_script_new_for_world(s->str, where, when, world, NULL, NULL) : webkit_user_script_new(s->str, where, when, NULL, NULL);
        webkit_user_content_manager_add_script(m, own);
        webkit_user_script_unref(own);
    }
    for (guint i = 0; i < v->scripts->len; i++) webkit_user_content_manager_add_script(m, v->scripts->pdata[i]);
}

// --- cookies ---
static void cookie_done(Question *q, gboolean ok, GError *e)
{
    result(0, q->id, ok ? APXWEB_RESULT_VALUE : APXWEB_RESULT_GONE, NULL, 0, e ? e->message : "", 0, 0, "");
    g_clear_error(&e);
    g_free(q);
}
static void cookie_added(GObject *m, GAsyncResult *r, gpointer q) { GError *e = NULL; gboolean ok = webkit_cookie_manager_add_cookie_finish(WEBKIT_COOKIE_MANAGER(m), r, &e); cookie_done(q, ok, e); }
typedef struct { Question *question; char *name, *domain, *path; int left; } Deletion;
static void deletion_step(Deletion *d) { if (--d->left) return; cookie_done(d->question, TRUE, NULL); g_free(d->name); g_free(d->domain); g_free(d->path); g_free(d); }
static void cookie_deleted(GObject *m, GAsyncResult *r, gpointer d) { webkit_cookie_manager_delete_cookie_finish(WEBKIT_COOKIE_MANAGER(m), r, NULL); deletion_step(d); }
// The engine deletes a cookie only by all of its parts, the value too, so it is looked for first.
static void cookies_to_delete(GObject *m, GAsyncResult *r, gpointer data)
{
    Deletion *d = data;
    GList *list = webkit_cookie_manager_get_all_cookies_finish(WEBKIT_COOKIE_MANAGER(m), r, NULL);
    d->left = 1;
    for (GList *l = list; l; l = l->next) {
        if (strcmp(soup_cookie_get_name(l->data), d->name) || g_strcmp0(soup_cookie_get_domain(l->data), d->domain) || g_strcmp0(soup_cookie_get_path(l->data), d->path)) continue;
        d->left++;
        webkit_cookie_manager_delete_cookie(WEBKIT_COOKIE_MANAGER(m), l->data, NULL, cookie_deleted, d);
    }
    g_list_free_full(list, (GDestroyNotify)(void *)soup_cookie_free);
    deletion_step(d);
}
static void put_pair(ApxWebOut *o, const char *name, const char *text) { apxweb_put_text(o, name); apxweb_put_u8(o, APXWEB_TEXT_); put_valid(o, text); }
static void cookies_ready(GObject *m, GAsyncResult *r, gpointer data)
{
    Question *q = data;
    GList *list = webkit_cookie_manager_get_all_cookies_finish(WEBKIT_COOKIE_MANAGER(m), r, NULL);
    ApxWebOut o = { 0 };
    apxweb_put_u8(&o, APXWEB_ARRAY); apxweb_put_u32(&o, g_list_length(list));
    for (GList *l = list; l; l = l->next) {
        SoupCookie *c = l->data;
        GDateTime *end = soup_cookie_get_expires(c);
        SoupSameSitePolicy site = soup_cookie_get_same_site_policy(c);
        apxweb_put_u8(&o, APXWEB_DICTIONARY); apxweb_put_u32(&o, 8);
        put_pair(&o, "name", soup_cookie_get_name(c)); put_pair(&o, "value", soup_cookie_get_value(c));
        put_pair(&o, "domain", soup_cookie_get_domain(c)); put_pair(&o, "path", soup_cookie_get_path(c));
        apxweb_put_text(&o, "expires"); apxweb_put_u8(&o, APXWEB_NUMBER); apxweb_put_f64(&o, end ? (double)g_date_time_to_unix(end) : 0);
        apxweb_put_text(&o, "secure"); apxweb_put_u8(&o, soup_cookie_get_secure(c) ? APXWEB_TRUE : APXWEB_FALSE);
        apxweb_put_text(&o, "httpOnly"); apxweb_put_u8(&o, soup_cookie_get_http_only(c) ? APXWEB_TRUE : APXWEB_FALSE);
        put_pair(&o, "sameSite", site == SOUP_SAME_SITE_POLICY_LAX ? "lax" : site == SOUP_SAME_SITE_POLICY_STRICT ? "strict" : "");
    }
    result(0, q->id, APXWEB_RESULT_VALUE, o.p, o.n, "", 0, 0, "");
    free(o.p);
    g_list_free_full(list, (GDestroyNotify)(void *)soup_cookie_free);
    g_free(q);
}
static void cookies_changed(WebKitCookieManager *m, gpointer data) { (void)m; (void)data; ApxWebOut o = apxweb_begin(APXWEB_COOKIES_CHANGED, 0, 0); send_out(&o); }

// --- what sites keep ---
typedef struct { uint64_t id; unsigned kinds; char **names; } Clearing;
static void clearing_done(Clearing *c, GError *e)
{
    result(0, c->id, e ? APXWEB_RESULT_GONE : APXWEB_RESULT_VALUE, NULL, 0, e ? e->message : "", 0, 0, "");
    g_clear_error(&e);
    g_strfreev(c->names);
    g_free(c);
}
static void sites_ready(GObject *m, GAsyncResult *r, gpointer data)
{
    Clearing *c = data;
    GList *list = webkit_website_data_manager_fetch_finish(WEBKIT_WEBSITE_DATA_MANAGER(m), r, NULL);
    ApxWebOut o = { 0 };
    apxweb_put_u8(&o, APXWEB_ARRAY); apxweb_put_u32(&o, g_list_length(list));
    for (GList *l = list; l; l = l->next) {
        apxweb_put_u8(&o, APXWEB_ARRAY); apxweb_put_u32(&o, 2);
        apxweb_put_u8(&o, APXWEB_TEXT_); put_valid(&o, webkit_website_data_get_name(l->data));
        apxweb_put_u8(&o, APXWEB_NUMBER); apxweb_put_f64(&o, webkit_website_data_get_types(l->data));
    }
    result(0, c->id, APXWEB_RESULT_VALUE, o.p, o.n, "", 0, 0, "");
    free(o.p);
    g_list_free_full(list, (GDestroyNotify)(void *)webkit_website_data_unref);
    g_free(c);
}
static void sites_cleared(GObject *m, GAsyncResult *r, gpointer data) { GError *e = NULL; webkit_website_data_manager_clear_finish(WEBKIT_WEBSITE_DATA_MANAGER(m), r, &e); clearing_done(data, e); }
static void sites_removed(GObject *m, GAsyncResult *r, gpointer data) { GError *e = NULL; webkit_website_data_manager_remove_finish(WEBKIT_WEBSITE_DATA_MANAGER(m), r, &e); clearing_done(data, e); }
static void sites_to_clear(GObject *m, GAsyncResult *r, gpointer data)
{
    Clearing *c = data;
    GList *list = webkit_website_data_manager_fetch_finish(WEBKIT_WEBSITE_DATA_MANAGER(m), r, NULL), *named = NULL;
    for (GList *l = list; l; l = l->next) if (g_strv_contains((const char *const *)c->names, webkit_website_data_get_name(l->data))) named = g_list_prepend(named, l->data);
    if (named) webkit_website_data_manager_remove(WEBKIT_WEBSITE_DATA_MANAGER(m), c->kinds, named, NULL, sites_removed, c); else clearing_done(c, NULL);
    g_list_free(named);
    g_list_free_full(list, (GDestroyNotify)(void *)webkit_website_data_unref);
}

// --- the runner's messages ---
static char **list_of(ApxWebIn *in)
{
    uint32_t n = apxweb_u32(in);
    GPtrArray *a = g_ptr_array_new();
    while (n--) g_ptr_array_add(a, text_of(in));
    g_ptr_array_add(a, NULL);
    return (char **)g_ptr_array_free(a, FALSE);
}
static bool plain_scheme(const char *s)
{
    static const char *const taken[] = { "http", "https", "ws", "wss", "file", "ftp", "data", "blob", "about", "javascript", "resource", "webkit" };
    for (size_t i = 0; i < G_N_ELEMENTS(taken); i++) if (!strcmp(s, taken[i])) return false;
    return g_regex_match_simple("^[a-z][a-z0-9+.-]*$", s, 0, 0);
}
static void start(ApxWebMessage *m)
{
    uint32_t api = apxweb_u32(&m->in);
    if (context) broken("START twice");
    if (api != APXWEB_API) { g_autofree char *s = g_strdup_printf("api %u, this helper has api %d", api, APXWEB_API); broken("%s", s); }
    user_agent = text_of(&m->in);
    g_auto(GStrv) languages = list_of(&m->in), schemes = list_of(&m->in);
    for (char **s = schemes; *s; s++) if (!plain_scheme(*s)) broken("START: %s cannot be an app's own scheme", *s);
    g_autoptr(GError) e = NULL;
    display = wpe_display_headless_new();
    if (!wpe_display_connect(display, &e)) g_error("no display: %s", e->message);
    wpe_display_set_available_input_devices(display, WPE_AVAILABLE_INPUT_DEVICE_TOUCHSCREEN | WPE_AVAILABLE_INPUT_DEVICE_KEYBOARD);
    wpe_settings_set_string(wpe_display_get_settings(display), WPE_SETTING_FONT_NAME, "Inter 12", WPE_SETTINGS_SOURCE_APPLICATION, NULL);
    context = webkit_web_context_new();
    if (*languages) webkit_web_context_set_preferred_languages(context, (const char *const *)languages);
    g_signal_connect(context, "initialize-web-process-extensions", G_CALLBACK(new_process), NULL);
    const char *storage = g_getenv("APXWEB_STORAGE");
    if (storage) {
        g_autofree char *data = g_build_filename(storage, "data", NULL), *cache = g_build_filename(storage, "cache", NULL), *cookies = g_build_filename(storage, "cookies.sqlite", NULL);
        session = webkit_network_session_new(data, cache);
        webkit_cookie_manager_set_persistent_storage(webkit_network_session_get_cookie_manager(session), cookies, WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE);
    } else session = webkit_network_session_new_ephemeral();
    webkit_cookie_manager_set_accept_policy(webkit_network_session_get_cookie_manager(session), WEBKIT_COOKIE_POLICY_ACCEPT_ALWAYS);
    webkit_network_session_set_persistent_credential_storage_enabled(session, FALSE);
    g_signal_connect(webkit_network_session_get_cookie_manager(session), "changed", G_CALLBACK(cookies_changed), NULL);
    requests_start(context, session, schemes);
}
static void load(View *v, ApxWebMessage *m)
{
    g_autofree char *method = text_of(&m->in), *address = text_of(&m->in);
    g_auto(GStrv) headers = list_of(&m->in);
    ApxWebText body = apxweb_text(&m->in);
    uint64_t kept = apxweb_u64(&m->in);
    g_autoptr(WebKitURIRequest) r = webkit_uri_request_new(address);
    if (!webkit_uri_request_get_uri(r) || !*webkit_uri_request_get_uri(r)) { refuse(m->op, v->id, m->id, "not an address"); return; }
    SoupMessageHeaders *h = webkit_uri_request_get_http_headers(r);
    for (char **p = headers; h && *p; p += 2) if (**p && !strpbrk(p[0], "\r\n: ") && !strpbrk(p[1], "\r\n")) soup_message_headers_replace(h, p[0], p[1]);
    g_free(v->own_load);
    v->own_load = g_strdup(webkit_uri_request_get_uri(r));
    if (!h) requests_replace_next(v->web, v->own_load, method, headers, body, kept);        // WPE has headers only for http
    else if (strcmp(method, "GET") || body.n || kept) { g_autofree char *token = request_replace(method, body, kept); soup_message_headers_replace(h, LOAD_HEADER, token); }
    webkit_web_view_load_request(v->web, r);
}
static void history(View *v, uint64_t id)
{
    WebKitBackForwardList *list = webkit_web_view_get_back_forward_list(v->web);
    WebKitBackForwardListItem *now = webkit_back_forward_list_get_current_item(list);
    g_autoptr(GList) before = g_list_reverse(webkit_back_forward_list_get_back_list(list)), after = webkit_back_forward_list_get_forward_list(list);
    ApxWebOut o = apxweb_begin(APXWEB_HISTORY_IS, v->id, id);
    apxweb_put_u32(&o, now ? g_list_length(before) : ~0u);
    apxweb_put_u32(&o, 3 * (g_list_length(before) + (now ? 1 : 0) + g_list_length(after)));
    before = g_list_concat(now ? g_list_append(before, now) : before, g_steal_pointer(&after));
    for (GList *l = before; l; l = l->next) { put_valid(&o, webkit_back_forward_list_item_get_original_uri(l->data)); put_valid(&o, webkit_back_forward_list_item_get_uri(l->data)); put_short(&o, webkit_back_forward_list_item_get_title(l->data)); }
    if (!send_out(&o)) refuse(APXWEB_HISTORY, v->id, id, "the list is too long");
}
static void set_handlers(View *v, ApxWebMessage *m)
{
    g_auto(GStrv) list = list_of(&m->in);
    if (g_strv_length(list) % 3) { refuse(m->op, v->id, m->id, "not three texts each"); return; }
    for (char **p = list; *p; p += 3) if (!strcmp(p[1], "apksim")) { refuse(m->op, v->id, m->id, "the world \"apksim\" is taken"); return; }
    for (char **p = list; *p; p += 3) know_world(p[1]);
    g_strfreev(v->handlers);
    v->handlers = g_steal_pointer(&list);
    put_scripts(v);
    webkit_web_view_send_message_to_page(v->web, webkit_user_message_new("handlers", g_variant_new_strv((const char *const *)v->handlers, -1)), NULL, NULL, NULL);
}
static void key(View *v, ApxWebMessage *m)
{
    uint32_t down = apxweb_u32(&m->in), sym = apxweb_u32(&m->in), modifiers = apxweb_u32(&m->in);
    g_autofree WPEKeymapEntry *entries = NULL;
    guint n = 0, code = 0;
    if (wpe_keymap_get_entries_for_keyval(wpe_display_get_keymap(display), sym, &entries, &n) && n) code = entries[0].keycode;
    WPEEvent *e = wpe_event_keyboard_new(down ? WPE_EVENT_KEYBOARD_KEY_DOWN : WPE_EVENT_KEYBOARD_KEY_UP, v->wpe, WPE_INPUT_SOURCE_KEYBOARD, (guint32)(g_get_monotonic_time() / 1000), (WPEModifiers)modifiers & 0x1F, code, sym);
    wpe_view_event(v->wpe, e);
    wpe_event_unref(e);
}
typedef struct { uint32_t view; uint64_t id, gen; } FilterReq;
static void filter_saved(GObject *store, GAsyncResult *r, gpointer data)
{
    FilterReq *req = data;
    GError *e = NULL;
    WebKitUserContentFilter *f = webkit_user_content_filter_store_save_finish(WEBKIT_USER_CONTENT_FILTER_STORE(store), r, &e);
    View *v = view_by(req->view);
    if (f) {
        if (v && v->filter_gen == req->gen) webkit_user_content_manager_add_filter(webkit_web_view_get_user_content_manager(v->web), f);
        webkit_user_content_filter_unref(f);
    }
    if (req->id) result(req->view, req->id, e ? APXWEB_RESULT_EXCEPTION : APXWEB_RESULT_VALUE, NULL, 0, e ? e->message : "", 0, 0, "");
    g_clear_error(&e);
    g_free(req);
}
static void for_view(View *v, ApxWebMessage *m)
{
    ApxWebIn *in = &m->in;
    switch (m->op) {
    case APXWEB_SIZE: size_view(v, m); break;
    case APXWEB_CLOSE: g_hash_table_remove(views, GUINT_TO_POINTER(v->id)); break;
    case APXWEB_LOAD: load(v, m); break;
    case APXWEB_PIECE: {
        ApxWebText b = apxweb_text(in);
        if ((v->pieces ? v->pieces->len : 0) + (size_t)b.n > APXWEB_WHOLE) broken("PIECE: more than %u MB", APXWEB_WHOLE >> 20);
        if (!v->pieces) v->pieces = g_byte_array_new();
        g_byte_array_append(v->pieces, (const guint8 *)b.p, (guint)b.n);
        break;
    }
    case APXWEB_LOAD_DATA: {
        ApxWebText b = apxweb_text(in);
        g_autofree char *mime = text_of(in), *encoding = text_of(in), *base = text_of(in);
        if (v->pieces) g_byte_array_append(v->pieces, (const guint8 *)b.p, (guint)b.n);
        g_autoptr(GBytes) bytes = v->pieces ? g_byte_array_free_to_bytes(g_steal_pointer(&v->pieces)) : b.n ? g_bytes_new(b.p, b.n) : g_bytes_new_static("\n", 1);        // WPE leaves out what is empty
        g_free(v->own_load);
        v->own_load = g_strdup("");
        webkit_web_view_load_bytes(v->web, bytes, *mime ? mime : NULL, *encoding ? encoding : NULL, *base ? base : NULL);
        break;
    }
    case APXWEB_RELOAD: if (apxweb_u32(in)) webkit_web_view_reload_bypass_cache(v->web); else webkit_web_view_reload(v->web); break;
    case APXWEB_STOP: webkit_web_view_stop_loading(v->web); break;
    case APXWEB_GO: {
        WebKitBackForwardListItem *i = webkit_back_forward_list_get_nth_item(webkit_web_view_get_back_forward_list(v->web), (int)apxweb_u32(in));
        if (i) webkit_web_view_go_to_back_forward_list_item(v->web, i); else refuse(m->op, v->id, m->id, "there is no such page in the list");
        break;
    }
    case APXWEB_HISTORY: history(v, m->id); break;
    case APXWEB_EVAL: {
        g_autofree char *world = text_of(in);
        uint64_t frame = apxweb_u64(in);
        g_autofree char *source = text_of(in), *address = text_of(in);
        if (!strcmp(world, "apksim")) { refuse(m->op, v->id, m->id, "the world \"apksim\" is taken"); break; }
        know_world(world);
        question(v, m->id, "eval", g_variant_new("(stss@ay)", world, frame, source, address, g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, in->at, (gsize)(in->end - in->at), 1)));
        break;
    }
    case APXWEB_HANDLERS: set_handlers(v, m); break;
    case APXWEB_SCRIPT: {
        g_autofree char *world = text_of(in);
        unsigned flags = apxweb_u32(in);
        g_autofree char *source = text_of(in);
        if (!strcmp(world, "apksim")) { refuse(m->op, v->id, m->id, "the world \"apksim\" is taken"); break; }
        know_world(world);
        WebKitUserContentInjectedFrames where = flags & APXWEB_SCRIPT_ALL_FRAMES ? WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES : WEBKIT_USER_CONTENT_INJECT_TOP_FRAME;
        WebKitUserScriptInjectionTime when = flags & APXWEB_SCRIPT_AT_END ? WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_END : WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START;
        WebKitUserScript *s = *world ? webkit_user_script_new_for_world(source, where, when, world, NULL, NULL) : webkit_user_script_new(source, where, when, NULL, NULL);
        g_ptr_array_add(v->scripts, s);
        webkit_user_content_manager_add_script(webkit_web_view_get_user_content_manager(v->web), s);
        break;
    }
    case APXWEB_SCRIPTS_CLEAR: g_ptr_array_set_size(v->scripts, 0); put_scripts(v); break;
    case APXWEB_FILTER: {
        g_autofree char *name = text_of(in), *json = text_of(in);
        (void)name;
        if (!filter_store) {
            g_autofree char *dir = g_build_filename(g_get_tmp_dir(), "filters", NULL);
            filter_store = webkit_user_content_filter_store_new(dir);
        }
        FilterReq *req = g_new0(FilterReq, 1);
        *req = (FilterReq){ v->id, m->id, v->filter_gen };
        g_autofree char *key = g_strdup_printf("f%u_%llu", v->id, (unsigned long long)++filter_seq);
        g_autoptr(GBytes) bytes = g_bytes_new(json, strlen(json));
        webkit_user_content_filter_store_save(filter_store, key, bytes, NULL, filter_saved, req);
        break;
    }
    case APXWEB_FILTERS_CLEAR:
        v->filter_gen++;
        webkit_user_content_manager_remove_all_filters(webkit_web_view_get_user_content_manager(v->web));
        break;
    case APXWEB_SETTINGS: {
        WebKitSettings *s = webkit_web_view_get_settings(v->web);
        unsigned flags = apxweb_u32(in);
        g_autofree char *agent = text_of(in);
        double size = apxweb_f64(in);
        webkit_settings_set_enable_javascript_markup(s, (flags & APXWEB_SETTING_SCRIPT) != 0);
        webkit_settings_set_javascript_can_open_windows_automatically(s, (flags & APXWEB_SETTING_WINDOWS) != 0);
        webkit_settings_set_media_playback_requires_user_gesture(s, !(flags & APXWEB_SETTING_MEDIA));
        webkit_settings_set_allow_file_access_from_file_urls(s, (flags & APXWEB_SETTING_FILE_ACCESS) != 0);
        webkit_settings_set_allow_universal_access_from_file_urls(s, (flags & APXWEB_SETTING_UNIVERSAL_ACCESS) != 0);
        if (strpbrk(agent, "\r\n")) { refuse(m->op, v->id, m->id, "not a user agent"); break; }
        if (*agent || *user_agent) webkit_settings_set_user_agent(s, *agent ? agent : user_agent);
        webkit_settings_set_minimum_font_size(s, size > 0 && size < 1000 ? (guint32)size : 0);
        break;
    }
    case APXWEB_READS:
        g_free(v->reads);
        v->reads = text_of(in);
        webkit_web_view_send_message_to_page(v->web, webkit_user_message_new("reads", g_variant_new_string(v->reads)), NULL, NULL, NULL);
        break;
    case APXWEB_REPLY: {
        Reply *r = g_hash_table_lookup(replies, &m->id);
        if (!r || r->view != v->id) { refuse(m->op, v->id, m->id, "nobody waits for this reply"); break; }
        unsigned bad = apxweb_u32(in);
        g_autofree char *text = text_of(in);
        webkit_web_view_send_message_to_page(v->web, webkit_user_message_new("reply", g_variant_new("(tus@ay)", r->number, bad, text, g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, in->at, (gsize)(in->end - in->at), 1))), NULL, NULL, NULL);
        g_hash_table_remove(replies, &m->id);
        break;
    }
    case APXWEB_NODES: question(v, m->id, "nodes", NULL); break;
    case APXWEB_SCROLL: {
        double d[4];
        for (int i = 0; i < 4; i++) d[i] = apxweb_f64(in);
        question(v, m->id, "scroll", g_variant_new("(dddd)", d[0], d[1], d[2], d[3]));
        break;
    }
    case APXWEB_TOUCH: {
        uint32_t phase = apxweb_u32(in), finger = apxweb_u32(in);
        double x = apxweb_f64(in), y = apxweb_f64(in);
        static const WPEEventType types[] = { WPE_EVENT_TOUCH_DOWN, WPE_EVENT_TOUCH_MOVE, WPE_EVENT_TOUCH_UP, WPE_EVENT_TOUCH_CANCEL };
        if (phase > 3 || finger > 31) { refuse(m->op, v->id, m->id, "no such phase or finger"); break; }
        WPEEvent *e = wpe_event_touch_new(types[phase], v->wpe, WPE_INPUT_SOURCE_TOUCHSCREEN, apxweb_u32(in), 0, finger, x, y);
        wpe_view_event(v->wpe, e);
        wpe_event_unref(e);
        break;
    }
    case APXWEB_KEY: key(v, m); break;
    case APXWEB_TEXT: {
        g_autofree char *text = text_of(in);
        if (v->input->editing) g_signal_emit_by_name(v->input, "committed", text); else refuse(m->op, v->id, m->id, "nothing that takes text has the focus");
        break;
    }
    case APXWEB_FRAME_DONE: {
        uint32_t i = apxweb_u32(in), generation = apxweb_u32(in);
        if (i >= APXWEB_PICTURES) broken("FRAME_DONE %u", i);
        if (generation != v->generation) break;         // of the memory before the last SIZE
        v->held[i] = false;
        send_picture(v);
        break;
    }
    case APXWEB_FENCE: {
        Fence *f = g_new0(Fence, 1);
        *f = (Fence){ v->id, m->id, 0, g_get_monotonic_time() + (v->started ? 30 * G_USEC_PER_SEC : 0), false, 2 };
        g_timeout_add(4, fence_look, f);
        webkit_web_view_send_message_to_page(v->web, webkit_user_message_new("fence", NULL), NULL, fence_ready, f);
        break;
    }
    case APXWEB_VISIBLE: wpe_view_set_visible(v->wpe, apxweb_u32(in) != 0); break;
    case APXWEB_ZOOM: {
        double z = apxweb_f64(in);
        if (z > 0.05 && z < 20) webkit_web_view_set_zoom_level(v->web, z);
        else refuse(m->op, v->id, m->id, "zoom out of range");
        break;
    }
    case APXWEB_BACKGROUND: {
        double r = apxweb_f64(in), g = apxweb_f64(in), b = apxweb_f64(in), a = apxweb_f64(in);
        if (r >= 0 && r <= 1 && g >= 0 && g <= 1 && b >= 0 && b <= 1 && a >= 0 && a <= 1) {
            WebKitColor color = { r, g, b, a };
            webkit_web_view_set_background_color(v->web, &color);
        } else refuse(m->op, v->id, m->id, "colour out of range");
        break;
    }
    default: refuse(m->op, v->id, m->id, "not for a view");
    }
}
static void message(ApxWebMessage *m, bool known)
{
    View *v = m->view ? view_by(m->view) : NULL;
    if (!known) { refuse(m->op, m->view, m->id, "this helper does not know that op"); return; }
    if (m->op == APXWEB_START) { start(m); return; }
    if (m->op == APXWEB_PING) { ApxWebOut o = apxweb_begin(APXWEB_PONG, 0, m->id); send_out(&o); return; }
    if (m->op == APXWEB_QUIT) { g_main_loop_quit(loop); return; }
    if (!context) broken("%s before START", apxweb_name(m->op));
    if (requests_message(m)) return;
    if (m->op == APXWEB_SCHEMES) {
        g_auto(GStrv) schemes = list_of(&m->in);
        for (char **s = schemes; *s; s++) if (!plain_scheme(*s)) { refuse(m->op, 0, m->id, "one of them cannot be an app's own scheme"); return; }
        schemes_add(context, schemes);
        return;
    }
    if (m->op == APXWEB_OPEN) {
        uint32_t opener = apxweb_u32(&m->in);
        if (opener && !view_by(opener)) { refuse(m->op, m->view, m->id, "its opener is closed"); return; }
        if (!m->view || v) broken("OPEN: view %u", m->view);
        if (g_hash_table_size(views) >= MOST_VIEWS) refuse(m->op, m->view, m->id, "too many views"); else open_view(m->view, opener ? view_by(opener) : NULL);
        return;
    }
    if (m->op == APXWEB_DECIDE) {
        bool yes = apxweb_u32(&m->in);
        if (opened(m->id, 0, yes ? apxweb_u32(&m->in) : 0)) return;
        Decision *d = g_hash_table_lookup(decisions, &m->id);
        if (!d) return;         // the view was closed meanwhile
        View *v = view_by(d->view);
        if (yes && d->into_main && v) {
            const char *address = d->late ? webkit_uri_response_get_uri(webkit_response_policy_decision_get_response(WEBKIT_RESPONSE_POLICY_DECISION(d->decision)))
                : webkit_uri_request_get_uri(webkit_navigation_action_get_request(webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(d->decision))));
            g_free(v->main_load);
            v->main_load = g_strdup(address);
        }
        if (yes && d->late) {               // and now about its answer
            g_hash_table_steal(decisions, &m->id);
            d->late = false; d->id = next_id();
            g_hash_table_insert(decisions, &d->id, d);
            ask_policy(d, NULL, false);
            return;
        }
        if (yes) webkit_policy_decision_use(d->decision);
        else {
            if (d->type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE)        // the engine calls it only cancelled
                request_failure(webkit_uri_response_get_uri(webkit_response_policy_decision_get_response(WEBKIT_RESPONSE_POLICY_DECISION(d->decision))), 102, g_strdup("Frame load interrupted"));
            webkit_policy_decision_ignore(d->decision);
        }
        g_clear_object(&d->decision);
        g_hash_table_remove(decisions, &m->id);
        return;
    }
    if (m->op == APXWEB_DIALOG_ANSWER) {
        Dialog *d = g_hash_table_lookup(dialogs, &m->id);
        if (!d) return;
        unsigned yes = apxweb_u32(&m->in);
        g_autofree char *text = text_of(&m->in);
        WebKitScriptDialogType t = webkit_script_dialog_get_dialog_type(d->dialog);
        if (t == WEBKIT_SCRIPT_DIALOG_PROMPT) { if (yes) webkit_script_dialog_prompt_set_text(d->dialog, text); }
        else if (t != WEBKIT_SCRIPT_DIALOG_ALERT) webkit_script_dialog_confirm_set_confirmed(d->dialog, yes != 0);
        g_hash_table_remove(dialogs, &m->id);
        return;
    }
    if (m->op == APXWEB_COOKIES || m->op == APXWEB_COOKIE_SET || m->op == APXWEB_COOKIE_DELETE) {
        WebKitCookieManager *jar = webkit_network_session_get_cookie_manager(session);
        Question *q = g_new0(Question, 1);
        q->id = m->id;
        if (m->op == APXWEB_COOKIES) { webkit_cookie_manager_get_all_cookies(jar, NULL, cookies_ready, q); return; }
        if (m->op == APXWEB_COOKIE_DELETE) {
            Deletion *d = g_new0(Deletion, 1);
            d->question = q; d->name = text_of(&m->in); d->domain = text_of(&m->in); d->path = text_of(&m->in);
            webkit_cookie_manager_get_all_cookies(jar, NULL, cookies_to_delete, d);
            return;
        }
        g_autofree char *name = text_of(&m->in), *value = text_of(&m->in), *domain = text_of(&m->in), *path = text_of(&m->in);
        SoupCookie *c = soup_cookie_new(name, value, domain, path, -1);
        double end = apxweb_f64(&m->in);
        unsigned flags = apxweb_u32(&m->in);
        g_autoptr(GDateTime) t = end > 0 && end < 1e11 ? g_date_time_new_from_unix_utc((gint64)end) : NULL;
        if (t) soup_cookie_set_expires(c, t);
        soup_cookie_set_secure(c, flags & APXWEB_COOKIE_SECURE); soup_cookie_set_http_only(c, flags & APXWEB_COOKIE_HTTP_ONLY);
        // One without a word about sites is LAX by the engine's rules, and "None" is only for secure ones: another would be refused
        soup_cookie_set_same_site_policy(c, flags & APXWEB_COOKIE_STRICT ? SOUP_SAME_SITE_POLICY_STRICT : flags & APXWEB_COOKIE_LAX || !(flags & APXWEB_COOKIE_SECURE) ? SOUP_SAME_SITE_POLICY_LAX : SOUP_SAME_SITE_POLICY_NONE);
        webkit_cookie_manager_add_cookie(jar, c, NULL, cookie_added, q);
        soup_cookie_free(c);
        return;
    }
    if (m->op == APXWEB_SITES || m->op == APXWEB_SITES_CLEAR) {
        WebKitWebsiteDataManager *all = webkit_network_session_get_website_data_manager(session);
        Clearing *c = g_new0(Clearing, 1);
        c->id = m->id;
        c->kinds = apxweb_u32(&m->in) & WEBKIT_WEBSITE_DATA_ALL;
        if (m->op == APXWEB_SITES) { webkit_website_data_manager_fetch(all, c->kinds, NULL, sites_ready, c); return; }
        double seconds = apxweb_f64(&m->in);
        c->names = list_of(&m->in);
        if (*c->names) webkit_website_data_manager_fetch(all, c->kinds, NULL, sites_to_clear, c);
        else webkit_website_data_manager_clear(all, c->kinds, seconds > 0 && seconds < 1e10 ? (GTimeSpan)(seconds * G_USEC_PER_SEC) : 0, NULL, sites_cleared, c);
        return;
    }
    if (!v) { refuse(m->op, m->view, m->id, "no such view"); return; }
    for_view(v, m);
}
static gboolean readable(int fd, GIOCondition c, gpointer data)
{
    (void)c; (void)data;
    static uint8_t block[1 << 18];
    char control[CMSG_SPACE(sizeof(int) * 4)];
    struct iovec v = { block, sizeof block };
    struct msghdr h = { .msg_iov = &v, .msg_iovlen = 1, .msg_control = control, .msg_controllen = sizeof control };
    ssize_t n = recvmsg(fd, &h, MSG_DONTWAIT | MSG_CMSG_CLOEXEC);
    if (n < 0 && (errno == EAGAIN || errno == EINTR)) return G_SOURCE_CONTINUE;
    if (n <= 0) { g_main_loop_quit(loop); return G_SOURCE_REMOVE; }
    for (struct cmsghdr *m = CMSG_FIRSTHDR(&h); m; m = CMSG_NXTHDR(&h, m))
        if (m->cmsg_level == SOL_SOCKET && m->cmsg_type == SCM_RIGHTS)
            for (size_t i = 0; i < (m->cmsg_len - CMSG_LEN(0)) / sizeof(int); i++) {
                if (descriptor >= 0) close(descriptor);
                memcpy(&descriptor, CMSG_DATA(m) + i * sizeof(int), sizeof(int));
            }
    g_byte_array_append(incoming, block, (guint)n);
    size_t at = 0;
    for (;;) {
        ApxWebMessage m;
        bool known;
        int64_t size = apxweb_check(incoming->data + at, incoming->len - at, 'e', &m, &known);
        if (size == APXWEB_MORE) break;
        if (size == APXWEB_BROKEN) broken("a message that does not fit its format, byte %zu", at);
        message(&m, known);
        at += (size_t)size;
    }
    if (at) g_byte_array_remove_range(incoming, 0, (guint)at);
    return G_SOURCE_CONTINUE;
}

int main(void)
{
    loop = g_main_loop_new(NULL, FALSE);
    views = g_hash_table_new_full(NULL, NULL, NULL, free_view);
    decisions = g_hash_table_new_full(g_int64_hash, g_int64_equal, NULL, free_decision);
    waiting = g_hash_table_new_full(NULL, NULL, NULL, g_free);
    replies = g_hash_table_new_full(g_int64_hash, g_int64_equal, NULL, g_free);
    dialogs = g_hash_table_new_full(g_int64_hash, g_int64_equal, NULL, free_dialog);
    incoming = g_byte_array_new();
    world_names = g_ptr_array_new_with_free_func(g_free);
    fcntl(RUNNER, F_SETFD, FD_CLOEXEC);
    fcntl(4, F_SETFD, FD_CLOEXEC);
    unsigned walls = (unsigned)atoi(g_getenv("APXWEB_SANDBOX"));
    g_autofree char *engine = g_strdup_printf("WPE WebKit %u.%u.%u", webkit_get_major_version(), webkit_get_minor_version(), webkit_get_micro_version());
    g_autofree char *words = g_strdup_printf("files: %s; TCP: %s; other sockets and calls: %s; network namespace: %s; signals: %s",
        walls & APXWEB_SANDBOX_FILES ? "only its own" : "NOT LIMITED (no Landlock)", walls & APXWEB_SANDBOX_NETWORK || walls & APXWEB_SANDBOX_TCP ? "only to its own proxy" : "NOT LIMITED",
        walls & APXWEB_SANDBOX_CALLS ? "refused" : "NOT LIMITED (no seccomp)", walls & APXWEB_SANDBOX_NETWORK ? "its own" : "the container's", walls & APXWEB_SANDBOX_SIGNALS ? "only its own processes" : "NOT LIMITED");
    ApxWebOut o = apxweb_begin(APXWEB_READY, 0, 0);
    apxweb_put_u32(&o, APXWEB_API); apxweb_put_text(&o, engine); apxweb_put_u32(&o, walls); apxweb_put_text(&o, words);
    send_out(&o);
    g_unix_fd_add(RUNNER, G_IO_IN | G_IO_HUP | G_IO_ERR, readable, NULL);
    g_main_loop_run(loop);
    flush_now();
    _exit(0);           // the launcher ends the engine's other processes
}
