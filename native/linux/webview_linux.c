// android.webkit.WebView's pages on Linux using WebKitGTK 4.1 (dev.apksim.webview; docs/internals/webview.md).
// Loaded lazily when an app first loads a non-blank page or evaluates JavaScript; apps without WebView load nothing.
//
// Each Android WebView owns a WebKitWebView inside a borderless GTK_WINDOW_POPUP on a private Xvfb display
// (spawned lazily if DISPLAY is unset, with PR_SET_PDEATHSIG so it exits with apksim). Snapshots arrive via
// webkit_web_view_get_snapshot as Cairo ARGB32 surfaces, converted from BGRA to Skia/Android's RGBA byte order on Linux.
//
// Network isolation: before nativeOpen, pages have a block-all content filter and a dead SOCKS5 proxy. After
// nativeOpen, all HTTP/HTTPS/WS/WSS traffic routes through dev.apksim.net.PageProxy over authenticated SOCKS5
// (no local DNS leaks, full recording/replay/throttling/host-map/shouldInterceptRequest support).
//
// Threads: GTK and WebKitGTK run on one dedicated thread (`apksim-webview-gtk`). JNI calls marshal work there via
// g_idle_add and never wait on the GTK loop (except nativeCookies with a bounded timeout). Events go into a
// mutex+condvar queue drained by Java's `apksim-webview` thread in nativeNextEvent.

#define _GNU_SOURCE
#include <gtk/gtk.h>
#include <gdk/gdkx.h>
#include <webkit2/webkit2.h>
#include <libsoup/soup.h>
#include <X11/Xlib.h>
#include <X11/keysym.h>
#include <X11/extensions/XTest.h>

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

enum {
  EV_STATE = 1,
  EV_STARTED = 2,
  EV_COMMITTED = 3,
  EV_FINISHED = 4,
  EV_ERROR = 5,
  EV_POLICY = 6,
  EV_BRIDGE = 7,
  EV_EVAL = 8,
  EV_FRAME = 9,
  EV_SIZE = 10,
  EV_DIALOG = 11,
  EV_CRASHED = 12,
  EV_BLOCKED = 13,
  EV_STOPPED = 14,
  EV_INPUT = 15,
  EV_PAGE = 16,
  EV_COPIED = 17,
  EV_SAME = 18,
  EV_TAKE_FOCUS = 19,
  EV_STILL = 20,
  EV_PLACE = 21,
  EV_RESOURCE = 22,
  EV_HTTP_ERROR = 23,
  EV_FAILED_PART = 24,
  EV_DOWNLOAD = 25,
  EV_TASK = 26,
  EV_WEB_TASK = 27,
  EV_TASK_GONE = 28,
  EV_FETCH = 29,
};

enum {
  GOES_MAIN = 1,
  GOES_REDIRECT = 2,
  GOES_GESTURE = 4,
  GOES_HISTORY = 8,
  GOES_NEW_WINDOW = 16,
  GOES_FILE = 32,
};

static const char *WATCH_WORLD = "apksim";

static const char *PAGE_FACTS_FMT =
    "(function(){var d=document.documentElement,b=document.body;if(!d)return'0\\n0\\n0\\n'+(document.title||'');"
    "var y=window.scrollY,h=d.scrollHeight;if(h<=%s)h=Math.max(d.getBoundingClientRect().bottom,"
    "b?b.getBoundingClientRect().bottom:0)+y;if(window.apksimScrolled)apksimScrolled();"
    "return d.scrollWidth+'\\n'+Math.ceil(h)+'\\n'+window.innerHeight+'\\n'+(document.title||'')})()";

// ---------------------------------------------------------------- event queue

typedef struct Ev {
  int type;
  int64_t view;
  int64_t n[3];
  void *pixels;
  size_t pixel_bytes;
  char **strs;
  int str_count;
  struct Ev *next;
} Ev;

static pthread_mutex_t queue_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t queue_cv = PTHREAD_COND_INITIALIZER;
static Ev *queue_head = NULL, *queue_tail = NULL;

static void push_ev(Ev *e) {
  e->next = NULL;
  pthread_mutex_lock(&queue_mu);
  if (queue_tail) queue_tail->next = e;
  else queue_head = e;
  queue_tail = e;
  pthread_cond_signal(&queue_cv);
  pthread_mutex_unlock(&queue_mu);
}

static void emit_v(int type, int64_t view, int64_t a, int64_t b, int64_t c, int count, char **strs) {
  Ev *e = calloc(1, sizeof(Ev));
  e->type = type;
  e->view = view;
  e->n[0] = a;
  e->n[1] = b;
  e->n[2] = c;
  e->str_count = count;
  if (count > 0) {
    e->strs = calloc((size_t)count, sizeof(char *));
    for (int i = 0; i < count; i++) e->strs[i] = strdup(strs[i] ? strs[i] : "");
  }
  push_ev(e);
}

static void emit0(int type, int64_t view, int64_t a, int64_t b, int64_t c) {
  emit_v(type, view, a, b, c, 0, NULL);
}

static void emit1(int type, int64_t view, int64_t a, int64_t b, int64_t c, const char *s0) {
  char *arr[1] = {(char *)(s0 ? s0 : "")};
  emit_v(type, view, a, b, c, 1, arr);
}

static void emit2(int type, int64_t view, int64_t a, int64_t b, int64_t c, const char *s0, const char *s1) {
  char *arr[2] = {(char *)(s0 ? s0 : ""), (char *)(s1 ? s1 : "")};
  emit_v(type, view, a, b, c, 2, arr);
}

static void emit3(int type, int64_t view, int64_t a, int64_t b, int64_t c, const char *s0, const char *s1, const char *s2) {
  char *arr[3] = {(char *)(s0 ? s0 : ""), (char *)(s1 ? s1 : ""), (char *)(s2 ? s2 : "")};
  emit_v(type, view, a, b, c, 3, arr);
}

static void free_ev(Ev *e) {
  if (!e) return;
  for (int i = 0; i < e->str_count; i++) free(e->strs[i]);
  free(e->strs);
  free(e);
}

// ---------------------------------------------------------------- JNI string helpers (UTF-16 <-> UTF-8)

static char *jstr_dup(JNIEnv *env, jstring js) {
  if (!js) return NULL;
  jsize len = (*env)->GetStringLength(env, js);
  const jchar *chars = (*env)->GetStringChars(env, js, NULL);
  gchar *utf8 = g_utf16_to_utf8(chars, len, NULL, NULL, NULL);
  (*env)->ReleaseStringChars(env, js, chars);
  if (!utf8) return strdup("");
  char *out = strdup(utf8);
  g_free(utf8);
  return out;
}

static jstring jstr_from_utf8(JNIEnv *env, const char *s) {
  if (!s) s = "";
  glong len = 0;
  gunichar2 *u16 = g_utf8_to_utf16(s, -1, NULL, &len, NULL);
  if (!u16) return (*env)->NewStringUTF(env, "");
  jstring out = (*env)->NewString(env, u16, (jsize)len);
  g_free(u16);
  return out;
}

static char **jstr_array_dup(JNIEnv *env, jobjectArray arr, int *out_count) {
  if (!arr) {
    *out_count = 0;
    return NULL;
  }
  jsize n = (*env)->GetArrayLength(env, arr);
  *out_count = (int)n;
  if (n <= 0) return NULL;
  char **out = calloc((size_t)n, sizeof(char *));
  for (jsize i = 0; i < n; i++) {
    jstring js = (*env)->GetObjectArrayElement(env, arr, i);
    out[i] = jstr_dup(env, js);
    if (js) (*env)->DeleteLocalRef(env, js);
  }
  return out;
}

static void free_str_array(char **arr, int n) {
  if (!arr) return;
  for (int i = 0; i < n; i++) free(arr[i]);
  free(arr);
}

// ---------------------------------------------------------------- GTK thread dispatch & readiness

typedef void (*WorkFn)(void *arg);

typedef struct WorkItem {
  WorkFn fn;
  void *arg;
  struct WorkItem *next;
} WorkItem;

static gboolean run_work_cb(gpointer data) {
  WorkItem *w = (WorkItem *)data;
  w->fn(w->arg);
  free(w);
  return G_SOURCE_REMOVE;
}

static void on_gtk(WorkFn fn, void *arg) {
  WorkItem *w = malloc(sizeof(WorkItem));
  w->fn = fn;
  w->arg = arg;
  w->next = NULL;
  g_idle_add(run_work_cb, w);
}

// ---------------------------------------------------------------- global state (GTK thread only unless noted)

static pthread_t gtk_thread;
static pthread_mutex_t init_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t init_cv = PTHREAD_COND_INITIALIZER;
static int init_state = 0;  // 0: pending, 1: ok, -1: failed

static char *bridge_prefix = NULL;
static char *rules_dir = NULL;
static char *page_key = NULL;
static char *page_script = NULL;
static char *watch_script = NULL;
static gboolean test_pages_enabled = FALSE;
static char *ext_dir = NULL;

static WebKitWebContext *web_ctx = NULL;
static WebKitWebsiteDataManager *data_mgr = NULL;
static WebKitUserContentFilterStore *filter_store = NULL;
static WebKitUserContentFilter *active_net_filter = NULL;
static gboolean web_open = FALSE;
static gboolean no_network = FALSE;
static gboolean names_alone = FALSE;
static char *proxy_pass = NULL;
static gboolean ready = FALSE;
static gboolean opening = FALSE;
static WorkItem *ready_head = NULL, *ready_tail = NULL;
static WorkFn open_now_fn = NULL;
static void *open_now_arg = NULL;

static GHashTable *views = NULL;         // int64_t* -> SimView*
static GHashTable *bridge_calls = NULL;  // int64_t* -> BridgeCall*
static GHashTable *tasks = NULL;         // int64_t* -> PageTask* (protected by tasks_mu)
static pthread_mutex_t tasks_mu = PTHREAD_MUTEX_INITIALIZER;

static int64_t next_call_id = 1;
static int64_t next_task_id = 1;
static int64_t next_item_id = 1;
static uint64_t look_turns = 0;

static volatile int cookie_fills = 0;
static volatile int cookie_filled = 0;

static int64_t clipboard_view = 0;
static char *copied_text = NULL;
static char *paste_text = NULL;
static uint64_t copies_count = 0;
static gboolean setting_clipboard = FALSE;

static double now_sec(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec + ts.tv_nsec * 1e-9;
}

static void when_ready(WorkFn fn, void *arg) {
  if (ready) {
    fn(arg);
    return;
  }
  WorkItem *w = malloc(sizeof(WorkItem));
  w->fn = fn;
  w->arg = arg;
  w->next = NULL;
  if (ready_tail) ready_tail->next = w;
  else ready_head = w;
  ready_tail = w;
}

static void pages_are_ready(void) {
  ready = TRUE;
  while (ready && ready_head) {
    WorkItem *w = ready_head;
    ready_head = w->next;
    if (!ready_head) ready_tail = NULL;
    w->fn(w->arg);
    free(w);
  }
}

// ---------------------------------------------------------------- helpers

static gboolean starts_ci(const char *s, const char *prefix) {
  if (!s || !prefix) return FALSE;
  return g_ascii_strncasecmp(s, prefix, strlen(prefix)) == 0;
}

static gboolean is_web_url(const char *url) {
  return starts_ci(url, "http://") || starts_ci(url, "https://");
}

static char *scheme_of(const char *url) {
  if (!url) return strdup("");
  const char *colon = strchr(url, ':');
  if (!colon) return strdup("");
  char *s = g_ascii_strdown(url, (gssize)(colon - url));
  char *out = strdup(s);
  g_free(s);
  return out;
}

static char *host_of(const char *url) {
  if (!url) return strdup("");
  const char *p = strstr(url, "://");
  if (!p) return strdup("");
  p += 3;
  const char *at = strchr(p, '@');
  const char *sl = strchr(p, '/');
  if (at && (!sl || at < sl)) p = at + 1;
  const char *end = p;
  while (*end && *end != '/' && *end != ':' && *end != '?' && *end != '#') end++;
  char *s = g_ascii_strdown(p, (gssize)(end - p));
  char *out = strdup(s);
  g_free(s);
  return out;
}

static gboolean same_site_hosts(const char *a, const char *b) {
  if (!a || !b) return FALSE;
  if (g_ascii_strcasecmp(a, b) == 0) return TRUE;
  // IP addresses or single-label hosts match only by equality.
  const char *da = strrchr(a, '.');
  const char *db = strrchr(b, '.');
  if (!da || !db) return FALSE;
  if (g_ascii_isdigit(da[1]) || g_ascii_isdigit(db[1])) return FALSE;
  // Find eTLD+1 (last two labels, e.g. apksim.test).
  const char *pa = da;
  while (pa > a && *(pa - 1) != '.') pa--;
  const char *pb = db;
  while (pb > b && *(pb - 1) != '.') pb--;
  return g_ascii_strcasecmp(pa, pb) == 0;
}

static gboolean urls_same_ignoring_slash(const char *a, const char *b) {
  if (!a || !b) return FALSE;
  if (strcmp(a, b) == 0) return TRUE;
  size_t la = strlen(a), lb = strlen(b);
  if (la == lb + 1 && a[la - 1] == '/' && strncmp(a, b, lb) == 0) return TRUE;
  if (lb == la + 1 && b[lb - 1] == '/' && strncmp(a, b, la) == 0) return TRUE;
  return FALSE;
}

static char *without_fragment(const char *url) {
  if (!url) return strdup("");
  const char *h = strchr(url, '#');
  return h ? strndup(url, (size_t)(h - url)) : strdup(url);
}

static int64_t item_number(WebKitBackForwardListItem *item) {
  if (!item) return 0;
  int64_t *p = g_object_get_data(G_OBJECT(item), "apksim-item-id");
  if (!p) {
    p = g_malloc(sizeof(int64_t));
    *p = next_item_id++;
    g_object_set_data_full(G_OBJECT(item), "apksim-item-id", p, g_free);
  }
  return *p;
}

// ---------------------------------------------------------------- structures

typedef struct SimView SimView;

typedef struct InputItem {
  int64_t token;
  void (*run)(SimView *v, struct InputItem *item);
  void (*cleanup)(struct InputItem *item);
  void *data;
  struct InputItem *next;
} InputItem;

typedef struct DecisionItem {
  WebKitPolicyDecision *decision;
  int64_t dec_id;
  gboolean is_main;
  gboolean is_redirect;
  gboolean is_download_file;
  gboolean is_file_nav;
  char *url;
  char *method;
} DecisionItem;

typedef struct BridgeCall {
  int64_t view_id;
  WebKitScriptDialog *dialog;
} BridgeCall;

typedef struct PostForm {
  char *url;
  uint8_t *body;
  size_t body_len;
} PostForm;

typedef struct PageTask {
  int64_t key;
  int64_t view_id;
  WebKitURISchemeRequest *req;  // NULL for main-frame file:// fetch
  gboolean main_file;           // TRUE: accumulate bytes and load_bytes into view
  char *url;
  char *mime;
  char *encoding;
  GByteArray *buf;
  int status;
  SoupMessageHeaders *resp_headers;
  gboolean cancelled;
} PageTask;

struct SimView {
  int64_t ident;
  GtkWidget *window;
  WebKitWebView *web;
  WebKitUserContentManager *ucm;
  WebKitUserContentFilter *net_filter;
  WebKitUserContentFilter *mark_filter;
  char *mark_id;

  int width_px, height_px;
  int open_width;
  gboolean open_height;
  float density;
  gboolean shown;
  gboolean destroyed;
  gboolean java_script;
  gboolean focused;

  // Navigation state
  int64_t load_token;
  char *address;
  char *there_url;
  gboolean from_text;
  gboolean there_from_text;
  gboolean is_app_load;
  // WebKit has not yet asked about the app's latest load: an earlier one's commit, still on its way, must not end it.
  gboolean app_undecided;
  int64_t cur_decision_of;
  int64_t told_item;
  gboolean download_pending;
  char *download_url;
  char *download_disp;
  char *download_mime;
  int64_t download_len;

  // Pending decisions & posted forms
  GHashTable *decisions;  // int64_t* -> DecisionItem*
  GHashTable *forms;      // int64_t* -> PostForm*

  // Input serialization
  InputItem *in_head, *in_tail;
  gboolean in_running;
  int64_t input_done;
  int64_t input_shown;
  gboolean key_unhandled;
  int composing_len;

  // Load tracking (one load at a time, mirroring webview.m)
  gboolean load_active;
  gboolean starting;
  gboolean begun;
  gboolean committed;
  gboolean place_active;
  gboolean ignore_policy_cancel;
  gboolean loading_file_bytes;
  gboolean to_item_move;
  gboolean deferred_finish;
  uint64_t doc_gen;
  WebKitBackForwardListItem *last_bfl_item;
  GHashTable *cleared_items;  // int64_t* -> int64_t* (item numbers cleared by clearHistory)
  WorkFn held_fn;
  void *held_arg;
  WorkFn held_free;
  uint64_t waits;
  int64_t load_seq;
  int64_t active_seq;
  char *unsaid_url;
  int64_t unsaid_of;
  gboolean unsaid_app;
  char *mark_val;
  char *bridge_js;
  char *app_headers_host;
  char *again_url;
  char *no_content_url;
  char *loading_uri;
  void *pending_tap;
  guint pending_tap_timer;
  guint pending_tap_click_id;
  gboolean tap_resized;

  // Snapshot / picture polling
  gboolean snapshotting;
  gboolean frame_out;
  gboolean timer_armed;
  gboolean force_frame;
  double changed_at;
  double look_at;
  uint64_t last_hash;
  uint64_t look_turn;
  uint64_t frames;
  int64_t content_w, content_h;
  gboolean old_facts;  // what is being told is of the page before
  gboolean leaving;  // it just fitted at the view's height: the next height is the one without it
  gboolean stays_giant;  // that one is longer than the view again, so its height depends on the view's: no more switching
  gboolean room, next_room;  // the view's last layout was as high as the page; next_room: what the next resize brings
  int left;  // how often it fitted at the view's height lately. A page that changes a while after its window does would go on for good
  double left_at;
  gboolean by_view;  // the page has another height at the view's: with more room it is asked for its own again
  gboolean remeasure;  // it was laid out for the view's height, and is measured once it no longer is
};

static SimView *view_find(int64_t id) {
  if (!views) return NULL;
  return g_hash_table_lookup(views, &id);
}

static void view_changed(SimView *v);
static void view_schedule(SimView *v);
static void view_measure(SimView *v);
static void view_next_input(SimView *v);
static void free_pending_tap(SimView *v);
static void view_load_file_main(SimView *v, const char *url, int64_t token);

// ---------------------------------------------------------------- error mapping (WebKitGTK/GLib/libsoup -> PageErrors domains)

static void map_error(GError *err, const char **out_domain, int64_t *out_code) {
  if (!err) {
    *out_domain = "NSURLErrorDomain";
    *out_code = -1;
    return;
  }
  if (err->domain == WEBKIT_POLICY_ERROR) {
    *out_domain = "WebKitErrorDomain";
    if (err->code == WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE) *out_code = 102;
    else *out_code = 104;
    return;
  }
  if (err->domain == WEBKIT_NETWORK_ERROR) {
    if (err->code == WEBKIT_NETWORK_ERROR_CANCELLED) {
      *out_domain = "NSURLErrorDomain";
      *out_code = -999;
      return;
    }
    if (err->code == WEBKIT_NETWORK_ERROR_FILE_DOES_NOT_EXIST) {
      *out_domain = "apksim.file";
      *out_code = 2;  // NOT_FOUND
      return;
    }
  }
  const char *msg = err->message ? err->message : "";
  *out_domain = "NSURLErrorDomain";
  if (err->domain == G_IO_ERROR) {
    if (err->code == G_IO_ERROR_CANCELLED) { *out_code = -999; return; }
    if (err->code == G_IO_ERROR_TIMED_OUT) { *out_code = -1001; return; }
    if (err->code == G_IO_ERROR_CONNECTION_REFUSED) { *out_code = -1004; return; }
    if (err->code == G_IO_ERROR_HOST_NOT_FOUND || err->code == G_IO_ERROR_HOST_UNREACHABLE) { *out_code = -1003; return; }
    if (err->code == G_IO_ERROR_NETWORK_UNREACHABLE) { *out_code = -1009; return; }
    if (err->code == G_IO_ERROR_NOT_FOUND) { *out_domain = "apksim.file"; *out_code = 2; return; }
    if (err->code == G_IO_ERROR_PERMISSION_DENIED) { *out_domain = "apksim.file"; *out_code = 1; return; }
  }
  if (err->domain == G_RESOLVER_ERROR) {
    *out_code = -1003;
    return;
  }
  if (err->domain == G_TLS_ERROR) {
    *out_code = -1202;
    return;
  }
  if (strcasestr(msg, "blocked by content blocker") || strcasestr(msg, "content filter")) {
    *out_domain = "WebKitErrorDomain";
    *out_code = 104;
    return;
  }
  if (strcasestr(msg, "cancelled") || strcasestr(msg, "canceled")) { *out_code = -999; return; }
  if (strcasestr(msg, "too many redirects")) { *out_code = -1007; return; }
  if (strcasestr(msg, "timed out") || strcasestr(msg, "timeout")) { *out_code = -1001; return; }
  if (strcasestr(msg, "refused")) { *out_code = -1004; return; }
  if (strcasestr(msg, "resolve") || strcasestr(msg, "not found")) { *out_code = -1003; return; }
  if (strcasestr(msg, "tls") || strcasestr(msg, "ssl") || strcasestr(msg, "certificate")) { *out_code = -1202; return; }
  *out_code = -1005;  // PageErrors will consult PageProxy.failure() for the exact upstream reason!
}

// ---------------------------------------------------------------- snapshot / picture

#define WINDOW_SIDE 4096  // of the X display: a window is no larger
#define MOST_LEFT 3

static gboolean view_is_longer(SimView *v);

/**
 * A page longer than the view that asks it for its height (there is no more room), or than a picture can be: it is laid out for
 * the view's height and scrolls in it, and a picture is of what it has scrolled to. A view as high as SimWebView.drawnHeight
 * goes may be longer than that itself. One CSS pixel more is rounding. For a view of open width the window is as wide as the
 * display: a wider page is pictured whole, or its right side would be missing.
 */
static gboolean view_is_giant(SimView *v) {
  double d = v->density > 0 ? v->density : 1.0f;
  double h = v->content_h * d;
  if (!v->open_height) return FALSE;
  if (h > 16000.0) return TRUE;
  if (MAX(v->width_px, v->height_px) > WINDOW_SIDE) return FALSE;  // the window is smaller: pictured whole, or its end would be missing
  if (v->left > MOST_LEFT) return FALSE;  // it does not settle: pictured whole from its top until the next page or width
  if (v->stays_giant) return v->open_width <= 0;  // (at open width: pictured whole, as below)
  return !v->room && view_is_longer(v);
}

/** Whether the page is longer than its view is now. Where there is room (SimView.room) it just grew, and its view is about to. */
static gboolean view_is_longer(SimView *v) {
  double d = v->density > 0 ? v->density : 1.0f;
  double h = v->content_h * d;
  if (v->open_width > 0 && v->content_w * d > v->open_width + d) return FALSE;
  int drawn = MIN(16384, (16 << 20) / CLAMP(v->width_px, 1, 16384));
  return v->height_px > 0 && v->height_px < drawn && h > v->height_px + d;
}

static gboolean snapshot_timer_cb(gpointer data);
static gboolean still_timer_cb(gpointer data);

typedef struct StillArg {
  int64_t view_id;
  uint64_t frame_num;
} StillArg;

static gboolean still_timer_cb(gpointer data) {
  StillArg *a = (StillArg *)data;
  SimView *v = view_find(a->view_id);
  if (v && !v->destroyed && v->frames == a->frame_num) emit0(EV_STILL, v->ident, 0, 0, 0);
  free(a);
  return G_SOURCE_REMOVE;
}

typedef struct SnapCtx {
  int64_t view_id;
  int w, h;
  gboolean force;
  int64_t input;
} SnapCtx;

static void on_snapshot_ready(GObject *obj, GAsyncResult *res, gpointer data) {
  SnapCtx *ctx = (SnapCtx *)data;
  GError *err = NULL;
  cairo_surface_t *s = webkit_web_view_get_snapshot_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);

  SimView *v = view_find(ctx->view_id);
  if (!v || v->destroyed) {
    if (s) cairo_surface_destroy(s);
    free(ctx);
    return;
  }
  v->snapshotting = FALSE;
  if (!s || ctx->w != v->width_px || ctx->h != v->height_px) {
    if (s) cairo_surface_destroy(s);
    if (ctx->force) v->force_frame = TRUE;
    free(ctx);
    view_schedule(v);
    return;
  }

  int w = ctx->w, h = ctx->h;
  cairo_surface_t *img = NULL;
  cairo_surface_t *src = s;
  int sw = cairo_image_surface_get_width(s);
  int sh = cairo_image_surface_get_height(s);
  if (cairo_surface_get_type(s) != CAIRO_SURFACE_TYPE_IMAGE ||
      cairo_image_surface_get_format(s) != CAIRO_FORMAT_ARGB32 || sw != w || sh != h) {
    img = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_t *cr = cairo_create(img);
    if (sw > 0 && sh > 0) {
      cairo_set_source_surface(cr, s, 0, 0);
      cairo_paint(cr);
    }
    cairo_destroy(cr);
    src = img;
  }
  cairo_surface_flush(src);

  size_t n = (size_t)w * (size_t)h * 4;
  uint8_t *px = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (px == MAP_FAILED) {
    if (img) cairo_surface_destroy(img);
    cairo_surface_destroy(s);
    free(ctx);
    view_schedule(v);
    return;
  }

  const uint8_t *sp = cairo_image_surface_get_data(src);
  int stride = cairo_image_surface_get_stride(src);
  uint64_t hash = 1469598103934665603ULL ^ (((uint64_t)(uint32_t)w << 32) | (uint32_t)h);

  // Cairo little-endian ARGB32 (premultiplied BGRA) matches Robolectric/Skia Bitmap.copyPixelsFromBuffer directly.
  for (int y = 0; y < h; y++) {
    memcpy(px + (size_t)y * (size_t)w * 4, sp + (size_t)y * (size_t)stride, (size_t)w * 4);
  }
  const uint64_t *q = (const uint64_t *)px;
  for (size_t i = 0; i < n / 8; i++) hash = (hash ^ q[i]) * 1099511628211ULL;

  if (img) cairo_surface_destroy(img);
  cairo_surface_destroy(s);

  if (hash == v->last_hash && !ctx->force) {
    munmap(px, n);
    if (ctx->input != v->input_shown) emit0(EV_SAME, v->ident, ctx->input, 0, 0);
    v->input_shown = ctx->input;
    free(ctx);
    view_schedule(v);
    return;
  }

  v->input_shown = ctx->input;
  gboolean differs = hash != v->last_hash;
  v->last_hash = hash;
  v->frame_out = TRUE;

  Ev *e = calloc(1, sizeof(Ev));
  e->type = EV_FRAME;
  e->view = v->ident;
  e->n[0] = w;
  e->n[1] = h;
  e->n[2] = ctx->input;
  e->pixels = px;
  e->pixel_bytes = n;
  push_ev(e);

  StillArg *sa = malloc(sizeof(StillArg));
  sa->view_id = v->ident;
  sa->frame_num = ++v->frames;
  g_timeout_add(1000, still_timer_cb, sa);

  free(ctx);
  if (differs) {
    v->changed_at = now_sec();
    view_measure(v);
  }
  view_schedule(v);
}

typedef struct TurnArg {
  int64_t view_id;
  uint64_t turn;
} TurnArg;

static gboolean snapshot_timer_cb(gpointer data) {
  TurnArg *a = (TurnArg *)data;
  SimView *v = view_find(a->view_id);
  uint64_t turn = a->turn;
  free(a);
  if (!v || v->destroyed || v->look_turn != turn) return G_SOURCE_REMOVE;
  v->timer_armed = FALSE;
  if (!v->shown) return G_SOURCE_REMOVE;
  if (v->snapshotting || v->frame_out || v->width_px < 1 || v->height_px < 1) {
    view_schedule(v);
    return G_SOURCE_REMOVE;
  }
  v->snapshotting = TRUE;
  SnapCtx *ctx = malloc(sizeof(SnapCtx));
  ctx->view_id = v->ident;
  ctx->w = v->width_px;
  ctx->h = v->height_px;
  ctx->force = v->force_frame;
  v->force_frame = FALSE;
  ctx->input = v->input_done;
  WebKitSnapshotRegion region = (v->open_height && !view_is_giant(v))
      ? WEBKIT_SNAPSHOT_REGION_FULL_DOCUMENT : WEBKIT_SNAPSHOT_REGION_VISIBLE;
  webkit_web_view_get_snapshot(v->web, region, WEBKIT_SNAPSHOT_OPTIONS_NONE,
                               NULL, on_snapshot_ready, ctx);
  return G_SOURCE_REMOVE;
}

static const guint FAST_POLL_MS = 16;

static void view_schedule(SimView *v) {
  if (!v || v->destroyed || !v->shown || v->timer_armed) return;
  v->timer_armed = TRUE;
  double now = now_sec();
  double still = now - v->changed_at;
  guint ms = still < 0.6 ? FAST_POLL_MS : still < 5.0 ? 250 : 1000;
  v->look_at = now + ms / 1000.0;
  TurnArg *a = malloc(sizeof(TurnArg));
  a->view_id = v->ident;
  a->turn = ++look_turns;
  v->look_turn = a->turn;
  g_timeout_add(ms, snapshot_timer_cb, a);
}

static void view_changed(SimView *v) {
  if (!v || v->destroyed) return;
  double now = now_sec();
  v->changed_at = now;
  if (!v->shown) return;
  if (v->timer_armed && v->look_at <= now + FAST_POLL_MS / 1000.0) return;
  v->timer_armed = FALSE;
  view_schedule(v);
}

// ---------------------------------------------------------------- page facts (title, content size)

static void apply_size(SimView *v);
static void measure_cb(SimView *v, const char *title, int64_t cw, int64_t ch, void *arg);

typedef struct FactsCtx {
  int64_t view_id;
  void (*cb)(SimView *v, const char *title, int64_t w, int64_t h, void *arg);
  void *arg;
  uint64_t doc_gen;
  int tries;
} FactsCtx;

static void facts_send(SimView *v, FactsCtx *ctx);

static gboolean facts_again_cb(gpointer data) {
  FactsCtx *ctx = (FactsCtx *)data;
  SimView *v = view_find(ctx->view_id);
  if (v && !v->destroyed) facts_send(v, ctx);
  else {
    free(ctx->arg);
    free(ctx);
  }
  return FALSE;
}

static void on_facts_msg_done(GObject *obj, GAsyncResult *res, gpointer data) {
  FactsCtx *ctx = (FactsCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  SimView *v = view_find(ctx->view_id);
  if (v && !v->destroyed) {
    char *title = strdup("");
    int64_t cw = 0, ch = 0, inner = 0;
    if (reply) {
      const char *s = "";
      GVariant *params = webkit_user_message_get_parameters(reply);
      if (params) g_variant_get(params, "(&s)", &s);
      if (s && s[0]) {
        const char *nl1 = strchr(s, '\n');
        const char *nl2 = nl1 ? strchr(nl1 + 1, '\n') : NULL;
        const char *nl3 = nl2 ? strchr(nl2 + 1, '\n') : NULL;
        if (nl3) {
          cw = strtoll(s, NULL, 10);
          ch = strtoll(nl1 + 1, NULL, 10);
          free(title);
          inner = strtoll(nl2 + 1, NULL, 10);
          title = strdup(nl3 + 1);
        }
      }
    }
    gboolean here = ctx->doc_gen == v->doc_gen;
    // The window's new size reaches the page in its own time: until then this is the height at the size it had.
    if (here && v->remeasure && v->open_height && inner > 2 && ctx->tries++ < 100) {
      free(title);
      if (reply) g_object_unref(reply);
      g_timeout_add(10, facts_again_cb, ctx);
      return;
    }
    if (here && inner > 0) v->remeasure = FALSE;
    v->old_facts = !here;
    if (here || ctx->cb != measure_cb) ctx->cb(v, title, cw, ch, ctx->arg);  // else the size of the page before
    free(title);
  }
  if (reply) g_object_unref(reply);
  free(ctx);
}

static void facts_send(SimView *v, FactsCtx *ctx) {
  char *script = g_strdup_printf(PAGE_FACTS_FMT, v->open_height ? "0" : "window.innerHeight");
  WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", WATCH_WORLD, script, FALSE));
  webkit_web_view_send_message_to_page(v->web, msg, NULL, on_facts_msg_done, ctx);
  g_free(script);
}

static void view_facts(SimView *v, void (*cb)(SimView *, const char *, int64_t, int64_t, void *), void *arg) {
  FactsCtx *ctx = calloc(1, sizeof(FactsCtx));
  ctx->view_id = v->ident;
  ctx->cb = cb;
  ctx->doc_gen = v->doc_gen;
  ctx->arg = arg;
  facts_send(v, ctx);
}

static void view_measure(SimView *v);

/** The page's size. What it was laid out for changes with view_is_giant, and after a view's height it is asked once more. */
static void view_content(SimView *v, int64_t cw, int64_t ch) {
  if (v->old_facts || v->tap_resized) return;  // (the window is higher for a tap: finish_tap_click_cb asks again)
  if (cw == v->content_w && ch == v->content_h) {
    v->leaving = FALSE;
    return;
  }
  gboolean was_giant = view_is_giant(v);
  v->content_w = cw;
  v->content_h = ch;
  gboolean is_giant = view_is_giant(v);
  if (v->leaving && (is_giant || view_is_longer(v))) {
    v->stays_giant = TRUE;
    is_giant = view_is_giant(v);
  }
  v->leaving = was_giant && !is_giant;
  v->by_view = was_giant && is_giant;
  if (v->leaving) {
    double now = now_sec();
    v->left = now - v->left_at < 5 ? v->left + 1 : 1;
    v->left_at = now;
  }
  if (was_giant == is_giant) return;
  apply_size(v);
  if (was_giant) {
    v->remeasure = TRUE;
    view_measure(v);
  }
}

static void measure_cb(SimView *v, const char *title, int64_t cw, int64_t ch, void *arg) {
  (void)title;
  (void)arg;
  if (v->tap_resized) return;
  if (cw == v->content_w && ch == v->content_h) {
    v->leaving = FALSE;
    return;
  }
  view_content(v, cw, ch);
  emit0(EV_SIZE, v->ident, cw, ch, 0);
}

static void view_measure(SimView *v) {
  if (!v || v->destroyed) return;
  view_facts(v, measure_cb, NULL);
}

// ---------------------------------------------------------------- history item helpers

static WebKitBackForwardListItem *find_item(SimView *v, int64_t number) {
  if (!number || !v || !v->web) return NULL;
  WebKitBackForwardList *list = webkit_web_view_get_back_forward_list(v->web);
  WebKitBackForwardListItem *cur = webkit_back_forward_list_get_current_item(list);
  if (cur && item_number(cur) == number) return cur;
  GList *back = webkit_back_forward_list_get_back_list(list);
  for (GList *l = back; l; l = l->next) {
    if (item_number((WebKitBackForwardListItem *)l->data) == number) {
      WebKitBackForwardListItem *found = (WebKitBackForwardListItem *)l->data;
      g_list_free(back);
      return found;
    }
  }
  g_list_free(back);
  GList *fwd = webkit_back_forward_list_get_forward_list(list);
  for (GList *l = fwd; l; l = l->next) {
    if (item_number((WebKitBackForwardListItem *)l->data) == number) {
      WebKitBackForwardListItem *found = (WebKitBackForwardListItem *)l->data;
      g_list_free(fwd);
      return found;
    }
  }
  g_list_free(fwd);
  return NULL;
}

static int64_t current_item_code(SimView *v) {
  if (v->there_from_text) return 0;
  gboolean gone = v->told_item && !find_item(v, v->told_item);
  WebKitBackForwardList *list = webkit_web_view_get_back_forward_list(v->web);
  WebKitBackForwardListItem *cur = webkit_back_forward_list_get_current_item(list);
  v->told_item = item_number(cur);
  return (v->told_item << 1) | (gone ? 1 : 0);
}

// ---------------------------------------------------------------- content filters (network close/open + mark)

typedef struct FilterCtx {
  char *id;
  void (*done)(WebKitUserContentFilter *f, void *arg);
  void *arg;
} FilterCtx;

static void on_filter_compiled(GObject *obj, GAsyncResult *res, gpointer data) {
  FilterCtx *ctx = (FilterCtx *)data;
  GError *err = NULL;
  WebKitUserContentFilter *f = webkit_user_content_filter_store_save_finish(
      WEBKIT_USER_CONTENT_FILTER_STORE(obj), res, &err);
  if (err) {
    fprintf(stderr, "[apksim] webview: content filter %s failed: %s\n", ctx->id, err->message);
    g_error_free(err);
  }
  if (ctx->done) ctx->done(f, ctx->arg);
  else if (f) webkit_user_content_filter_unref(f);
  free(ctx->id);
  free(ctx);
}

static void compile_filter(const char *id, const char *json, void (*done)(WebKitUserContentFilter *, void *), void *arg) {
  FilterCtx *ctx = malloc(sizeof(FilterCtx));
  ctx->id = strdup(id);
  ctx->done = done;
  ctx->arg = arg;
  GBytes *bytes = g_bytes_new(json, strlen(json));
  webkit_user_content_filter_store_save(filter_store, id, bytes, NULL, on_filter_compiled, ctx);
  g_bytes_unref(bytes);
}

static void apply_net_filter_to_view(SimView *v) {
  if (!v || !v->ucm) return;
  if (v->net_filter) {
    webkit_user_content_manager_remove_filter(v->ucm, v->net_filter);
    webkit_user_content_filter_unref(v->net_filter);
    v->net_filter = NULL;
  }
  if (active_net_filter) {
    v->net_filter = webkit_user_content_filter_ref(active_net_filter);
    webkit_user_content_manager_add_filter(v->ucm, v->net_filter);
  }
}

static void on_closed_filter_done(WebKitUserContentFilter *f, void *arg) {
  (void)arg;
  if (active_net_filter) webkit_user_content_filter_unref(active_net_filter);
  active_net_filter = f;
  if (views) {
    GHashTableIter it;
    gpointer k, val;
    g_hash_table_iter_init(&it, views);
    while (g_hash_table_iter_next(&it, &k, &val)) apply_net_filter_to_view((SimView *)val);
  }
  pages_are_ready();
}

static void close_network(void) {
  ready = FALSE;
  // Block all web/socket loads until nativeOpen configures PageProxy.
  WebKitNetworkProxySettings *ps = webkit_network_proxy_settings_new("socks5://127.0.0.1:1", NULL);
  webkit_website_data_manager_set_network_proxy_settings(data_mgr, WEBKIT_NETWORK_PROXY_MODE_CUSTOM, ps);
  webkit_network_proxy_settings_free(ps);
  const char *rule =
      "[{\"trigger\":{\"url-filter\":\"^https?:\"},\"action\":{\"type\":\"block\"}},"
      "{\"trigger\":{\"url-filter\":\"^wss?:\"},\"action\":{\"type\":\"block\"}}]";
  compile_filter("apksim-closed", rule, on_closed_filter_done, NULL);
}

// ---------------------------------------------------------------- PageTasks (file:, content:, apksim-test:)

static void free_task(PageTask *t) {
  if (!t) return;
  if (t->req) g_object_unref(t->req);
  if (t->buf) g_byte_array_unref(t->buf);
  if (t->resp_headers) soup_message_headers_unref(t->resp_headers);
  free(t->url);
  free(t->mime);
  free(t->encoding);
  free(t);
}

static int64_t begin_task(PageTask *t) {
  pthread_mutex_lock(&tasks_mu);
  int64_t key = next_task_id++;
  t->key = key;
  int64_t *kp = malloc(sizeof(int64_t));
  *kp = key;
  g_hash_table_insert(tasks, kp, t);
  pthread_mutex_unlock(&tasks_mu);
  return key;
}

static PageTask *lookup_task_locked(int64_t key) {
  return g_hash_table_lookup(tasks, &key);
}

static PageTask *take_task(int64_t key) {
  pthread_mutex_lock(&tasks_mu);
  gpointer orig_key = NULL, val = NULL;
  PageTask *t = NULL;
  if (g_hash_table_lookup_extended(tasks, &key, &orig_key, &val)) {
    g_hash_table_steal(tasks, &key);
    free(orig_key);
    t = (PageTask *)val;
  }
  pthread_mutex_unlock(&tasks_mu);
  return t;
}

static SimView *view_for_web(WebKitWebView *wv) {
  if (!views) return NULL;
  GHashTableIter it;
  gpointer k, val;
  g_hash_table_iter_init(&it, views);
  while (g_hash_table_iter_next(&it, &k, &val)) {
    SimView *v = (SimView *)val;
    if (v->web == wv) return v;
  }
  return NULL;
}

static void on_local_scheme(WebKitURISchemeRequest *req, gpointer user_data) {
  const char *scheme = (const char *)user_data;
  const char *raw_uri = webkit_uri_scheme_request_get_uri(req);
  char *url = NULL;
  if (strcmp(scheme, "apksim-file") == 0 && starts_ci(raw_uri, "apksim-file://")) {
    url = g_strconcat("file://", raw_uri + 14, NULL);
  } else {
    url = g_strdup(raw_uri ? raw_uri : "");
  }
  if (strstr(url, "/apksim-refused")) {
    GError *err = g_error_new_literal(G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED, "Refused");
    webkit_uri_scheme_request_finish_error(req, err);
    g_error_free(err);
    g_free(url);
    return;
  }
  SimView *v = view_for_web(webkit_uri_scheme_request_get_web_view(req));
  if (!v || v->destroyed) {
    GError *err = g_error_new_literal(G_IO_ERROR, G_IO_ERROR_CANCELLED, "View gone");
    webkit_uri_scheme_request_finish_error(req, err);
    g_error_free(err);
    g_free(url);
    return;
  }
  const char *range = "";
  const char *referer = NULL;
  SoupMessageHeaders *hdrs = webkit_uri_scheme_request_get_http_headers(req);
  if (hdrs) {
    const char *r = soup_message_headers_get_one(hdrs, "Range");
    if (r) range = r;
    referer = soup_message_headers_get_one(hdrs, "Referer");
  }
  // Mirror webview.m / Android WebView: non-local pages (http:, https:, data:, about:) and web iframes
  // must not read content:// or file:// subresources.
  gboolean is_main_content = FALSE;
  if (strcmp(scheme, "content") == 0 && v->starting && v->address && starts_ci(v->address, "content://")) {
    char *ua = without_fragment(url), *ub = without_fragment(v->address);
    is_main_content = urls_same_ignoring_slash(ua, ub);
    free(ua);
    free(ub);
  }
  if (!is_main_content) {
    const char *doc_url = (v->there_url && v->there_url[0]) ? v->there_url : v->address;
    gboolean doc_local = doc_url && (starts_ci(doc_url, "file://") || starts_ci(doc_url, "apksim-file://") || starts_ci(doc_url, "content://"));
    gboolean ref_web = referer && referer[0] && !(starts_ci(referer, "file://") || starts_ci(referer, "apksim-file://") || starts_ci(referer, "content://"));
    if (!doc_local || ref_web) {
      GError *err = g_error_new_literal(G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED, "Refused");
      webkit_uri_scheme_request_finish_error(req, err);
      g_error_free(err);
      g_free(url);
      return;
    }
  }
  PageTask *t = calloc(1, sizeof(PageTask));
  t->view_id = v->ident;
  t->req = g_object_ref(req);
  t->main_file = FALSE;
  t->url = strdup(url);
  t->buf = g_byte_array_new();
  t->status = 200;
  int64_t key = begin_task(t);
  // apksim-file:// was already reported as file:// by on_resource_load_started; only emit EV_RESOURCE for content://.
  if (strcmp(scheme, "apksim-file") != 0) emit1(EV_RESOURCE, v->ident, 0, 0, 0, url);
  emit2(EV_TASK, v->ident, key, 0, 0, url, range);
  g_free(url);
}

typedef struct TestPageArg {
  WebKitURISchemeRequest *req;
  char *url;
} TestPageArg;

static gboolean finish_test_page_cb(gpointer data) {
  TestPageArg *a = (TestPageArg *)data;
  const char *path = strstr(a->url, "://");
  path = path ? strchr(path + 3, '/') : "/";
  if (!path) path = "/";
  char *html = g_strdup_printf("<title>%s</title><p>%s</p>", path, a->url);
  GInputStream *in = g_memory_input_stream_new_from_data(html, (gssize)strlen(html), g_free);
  WebKitURISchemeResponse *resp = webkit_uri_scheme_response_new(in, (gint64)strlen(html));
  webkit_uri_scheme_response_set_content_type(resp, "text/html; charset=utf-8");
  webkit_uri_scheme_response_set_status(resp, 200, "OK");
  webkit_uri_scheme_request_finish_with_response(a->req, resp);
  g_object_unref(resp);
  g_object_unref(in);
  g_object_unref(a->req);
  free(a->url);
  free(a);
  return G_SOURCE_REMOVE;
}

static void on_test_scheme(WebKitURISchemeRequest *req, gpointer user_data) {
  (void)user_data;
  const char *uri = webkit_uri_scheme_request_get_uri(req);
  if (!uri) return;
  if (starts_ci(uri, "apksim-test-hang://")) {
    g_object_ref(req);  // intentionally never finishes
    return;
  }
  if (starts_ci(uri, "apksim-test://page")) {
    int delay_ms = 0;
    const char *q = strstr(uri, "ms=");
    if (q) delay_ms = atoi(q + 3);
    TestPageArg *a = malloc(sizeof(TestPageArg));
    a->req = g_object_ref(req);
    a->url = strdup(uri);
    g_timeout_add((guint)(delay_ms > 0 ? delay_ms : 1), finish_test_page_cb, a);
    return;
  }
  if (starts_ci(uri, "apksim-test://to?")) {
    const char *target = strchr(uri, '?') + 1;
    GInputStream *in = g_memory_input_stream_new_from_data(g_strdup(""), 0, g_free);
    WebKitURISchemeResponse *resp = webkit_uri_scheme_response_new(in, 0);
    webkit_uri_scheme_response_set_status(resp, 302, "Found");
    SoupMessageHeaders *h = soup_message_headers_new(SOUP_MESSAGE_HEADERS_RESPONSE);
    soup_message_headers_append(h, "Location", target);
    webkit_uri_scheme_response_set_http_headers(resp, h);
    webkit_uri_scheme_request_finish_with_response(req, resp);
    g_object_unref(resp);
    g_object_unref(in);
    return;
  }
  GError *err = g_error_new_literal(G_IO_ERROR, G_IO_ERROR_NOT_FOUND, "Unknown test page");
  webkit_uri_scheme_request_finish_error(req, err);
  g_error_free(err);
}

// ---------------------------------------------------------------- WebKitWebView signals

static void on_progress_notify(GObject *obj, GParamSpec *pspec, gpointer data) {
  (void)pspec;
  SimView *v = (SimView *)data;
  if (v->destroyed) return;
  if (!v->load_active && g_hash_table_size(v->decisions) > 0) return;
  double p = webkit_web_view_get_estimated_load_progress(WEBKIT_WEB_VIEW(obj));
  const char *t = webkit_web_view_get_title(WEBKIT_WEB_VIEW(obj));
  emit1(EV_STATE, v->ident, (int64_t)llround(p * 100.0), 0, 0, t ? t : "");
  view_changed(v);
}

static void on_title_notify(GObject *obj, GParamSpec *pspec, gpointer data) {
  (void)pspec;
  SimView *v = (SimView *)data;
  if (v->destroyed) return;
  if (!v->load_active && g_hash_table_size(v->decisions) > 0) return;
  double p = webkit_web_view_get_estimated_load_progress(WEBKIT_WEB_VIEW(obj));
  const char *t = webkit_web_view_get_title(WEBKIT_WEB_VIEW(obj));
  emit1(EV_STATE, v->ident, (int64_t)llround(p * 100.0), 0, 0, t ? t : "");
  view_changed(v);
}

static void view_decide_all(SimView *v) {
  if (!v || !v->decisions) return;
  GHashTableIter it;
  gpointer k, val;
  g_hash_table_iter_init(&it, v->decisions);
  while (g_hash_table_iter_next(&it, &k, &val)) {
    DecisionItem *di = (DecisionItem *)val;
    if (di->decision) webkit_policy_decision_ignore(di->decision);
    g_hash_table_iter_remove(&it);
  }
}

static gboolean view_settled_idle(gpointer data) {
  int64_t id = (int64_t)(intptr_t)data;
  SimView *v = view_find(id);
  if (!v || v->destroyed) return G_SOURCE_REMOVE;
  v->starting = FALSE;
  v->begun = FALSE;
  WorkFn fn = v->held_fn;
  void *arg = v->held_arg;
  v->held_fn = NULL;
  v->held_arg = NULL;
  v->held_free = NULL;
  if (fn) fn(arg);
  return G_SOURCE_REMOVE;
}

static void view_settled(SimView *v) {
  if (!v || v->destroyed) return;
  if (!v->held_fn) {
    v->starting = FALSE;
    v->begun = FALSE;
    return;
  }
  g_idle_add(view_settled_idle, (gpointer)(intptr_t)v->ident);
}

typedef struct ReleaseArg {
  int64_t view_id;
  uint64_t wait;
  int left;
} ReleaseArg;

static gboolean view_release_cb(gpointer data) {
  ReleaseArg *r = (ReleaseArg *)data;
  SimView *v = view_find(r->view_id);
  if (!v || v->destroyed || !v->held_fn || v->waits != r->wait) {
    free(r);
    return G_SOURCE_REMOVE;
  }
  if (r->left > 2 && webkit_web_view_is_loading(v->web)) {
    r->left -= 2;
    return G_SOURCE_CONTINUE;
  }
  free(r);
  view_settled(v);
  return G_SOURCE_REMOVE;
}

static void view_load_queue(SimView *v, WorkFn fn, void *arg, WorkFn arg_free) {
  view_decide_all(v);
  if (!v->starting) {
    fn(arg);
    return;
  }
  gboolean first = (v->held_fn == NULL);
  if (v->held_fn && v->held_free) v->held_free(v->held_arg);
  v->held_fn = fn;
  v->held_arg = arg;
  v->held_free = arg_free;
  if (!first) return;
  if (v->begun) webkit_web_view_stop_loading(v->web);
  ReleaseArg *r = malloc(sizeof(ReleaseArg));
  r->view_id = v->ident;
  r->wait = ++v->waits;
  r->left = 20;
  g_timeout_add(2000, view_release_cb, r);
}

static gboolean view_superseded(SimView *v) {
  return v->held_fn != NULL || (v->active_seq != v->load_seq);
}

static void install_user_scripts(SimView *v, const char *bridge_js, const char *place_js);

/** Tells the app's side the size that is kept, which is not one measured of the page before or during a tap. */
static void kept_size(SimView *v, int64_t *cw, int64_t *ch) {
  view_content(v, *cw, *ch);
  if ((v->old_facts || v->tap_resized) && v->content_h > 0) {
    *cw = v->content_w;
    *ch = v->content_h;
  }
}

static void finished_facts_cb(SimView *v, const char *title, int64_t cw, int64_t ch, void *arg) {
  char *url = (char *)arg;
  if (!v->destroyed && !view_superseded(v)) {
    kept_size(v, &cw, &ch);
    emit2(EV_FINISHED, v->ident, cw, ch, 0, url, title);
    v->force_frame = TRUE;
    view_changed(v);
  }
  free(url);
}

static char *normalize_file_url(const char *uri) {
  if (!uri) return strdup("");
  if (starts_ci(uri, "apksim-file://")) return g_strconcat("file://", uri + 14, NULL);
  return g_strdup(uri);
}

static void write_page_file(SimView *v, const char *prefix, const char *value) {
  if (!v || !v->web || !rules_dir) return;
  guint64 pid = webkit_web_view_get_page_id(v->web);
  char *path = g_strdup_printf("%s/%s-%" G_GUINT64_FORMAT, rules_dir, prefix, pid);
  if (value && value[0]) g_file_set_contents(path, value, -1, NULL);
  else unlink(path);
  g_free(path);
}

static void tag_item_doc_gen(WebKitBackForwardListItem *item, uint64_t gen) {
  if (item && gen) g_object_set_data(G_OBJECT(item), "apksim-doc-gen", (gpointer)(uintptr_t)gen);
}

static uint64_t get_item_doc_gen(WebKitBackForwardListItem *item) {
  return item ? (uint64_t)(uintptr_t)g_object_get_data(G_OBJECT(item), "apksim-doc-gen") : 0;
}

static void handle_same_doc_move(SimView *v, WebKitBackForwardListItem *cur, const char *uri, gboolean from_bfl) {
  if (!v || v->destroyed || !uri || !uri[0]) return;
  // Ignore cleared history entries if WebKit moves into them before policy cancels.
  if (from_bfl && cur && !v->is_app_load && v->cleared_items && g_hash_table_size(v->cleared_items) > 0) {
    int64_t cid = item_number(cur);
    if (cid && g_hash_table_contains(v->cleared_items, &cid)) return;
  }
  uint64_t cur_gen = get_item_doc_gen(cur);
  // Skip cross-document back/forward switches (WEBKIT_LOAD_STARTED/COMMITTED will handle them).
  if (from_bfl && cur_gen != 0 && cur_gen != v->doc_gen) return;
  // Skip if this is a full-page load about to commit (WEBKIT_LOAD_COMMITTED will handle it).
  if (v->load_active && !v->committed && v->loading_uri && urls_same_ignoring_slash(uri, v->loading_uri)) return;
  if (from_bfl && v->is_app_load && v->starting && !v->begun &&
      (v->to_item_move || (v->address && urls_same_ignoring_slash(uri, v->address)))) {
    int ptype = v->to_item_move ? 3 : 0;
    v->to_item_move = FALSE;
    v->last_bfl_item = cur;
    tag_item_doc_gen(cur, v->doc_gen);
    v->is_app_load = FALSE;
    v->app_undecided = FALSE;
    free(v->there_url);
    v->there_url = strdup(uri);
    view_settled(v);
    emit1(EV_PLACE, v->ident, v->load_token, ptype, current_item_code(v), uri);
    v->force_frame = TRUE;
    view_changed(v);
    return;
  }
  if (!v->there_from_text && !v->unsaid_url &&
      (is_web_url(uri) || starts_ci(uri, "file://") || starts_ci(uri, "content://"))) {
    gboolean differs = !v->there_url || strcmp(uri, v->there_url) != 0;
    if (!differs && !from_bfl) return;
    gboolean same_base = FALSE;
    if (v->there_url && differs) {
      char *old_base = without_fragment(v->there_url);
      char *new_base = without_fragment(uri);
      same_base = (strcmp(old_base, new_base) == 0);
      free(old_base);
      free(new_base);
    }
    v->last_bfl_item = cur;
    tag_item_doc_gen(cur, v->doc_gen);
    free(v->there_url);
    v->there_url = strdup(uri);
    emit1(EV_PLACE, v->ident, -1, same_base ? 0 : 1, current_item_code(v), uri);
  }
}

static void on_bfl_changed(WebKitBackForwardList *bfl, WebKitBackForwardListItem *added,
                           gpointer removed, gpointer data) {
  (void)added;
  (void)removed;
  SimView *v = (SimView *)data;
  if (!v || v->destroyed) return;
  WebKitBackForwardListItem *cur = webkit_back_forward_list_get_current_item(bfl);
  if (!cur || cur == v->last_bfl_item) return;
  const char *raw = webkit_back_forward_list_item_get_uri(cur);
  if (!raw || !raw[0]) return;
  char *uri = normalize_file_url(raw);
  handle_same_doc_move(v, cur, uri, TRUE);
  g_free(uri);
}

static void on_uri_notify(GObject *obj, GParamSpec *pspec, gpointer data) {
  (void)pspec;
  SimView *v = (SimView *)data;
  if (!v || v->destroyed || v->to_item_move) return;
  WebKitBackForwardList *bfl = webkit_web_view_get_back_forward_list(WEBKIT_WEB_VIEW(obj));
  WebKitBackForwardListItem *cur = webkit_back_forward_list_get_current_item(bfl);
  // Handle in-place URI updates (history.replaceState) and pushState on load_bytes pages (no BFL item);
  // BFL item switches go via on_bfl_changed.
  if (cur && cur != v->last_bfl_item) return;
  if (!cur && v->load_active) return;
  const char *raw = cur ? webkit_back_forward_list_item_get_uri(cur) : webkit_web_view_get_uri(WEBKIT_WEB_VIEW(obj));
  if (!raw || !raw[0]) return;
  char *uri = normalize_file_url(raw);
  handle_same_doc_move(v, cur, uri, FALSE);
  g_free(uri);
}

static gboolean on_user_message_received(WebKitWebView *wv, WebKitUserMessage *message, gpointer data) {
  (void)wv;
  SimView *v = (SimView *)data;
  if (!v || v->destroyed) return TRUE;
  const char *name = webkit_user_message_get_name(message);
  if (g_strcmp0(name, "page") == 0) {
    GVariant *params = webkit_user_message_get_parameters(message);
    const char *s = params ? g_variant_get_string(params, NULL) : NULL;
    if (s) emit1(EV_PAGE, v->ident, 0, 0, 0, s);
    return TRUE;
  }
  return FALSE;
}

static void on_load_changed(WebKitWebView *wv, WebKitLoadEvent ev, gpointer data) {
  SimView *v = (SimView *)data;
  if (v->destroyed) return;
  const char *raw = webkit_web_view_get_uri(wv);
  // At WEBKIT_LOAD_STARTED, webkit_web_view_get_uri() still returns the previous committed page's URI;
  // prefer v->address (set by run_load_now or do_decide_ready) until COMMITTED.
  char *uri = ((ev == WEBKIT_LOAD_STARTED || v->place_active) && v->address && v->address[0])
      ? g_strdup(v->address)
      : normalize_file_url(raw ? raw : (v->address ? v->address : "about:blank"));

  if (ev == WEBKIT_LOAD_STARTED) {
    v->load_active = TRUE;
    v->begun = TRUE;
    v->committed = FALSE;
    v->to_item_move = FALSE;
    free(v->loading_uri);
    v->loading_uri = strdup(uri);
    if (v->mark_val) write_page_file(v, "mark", v->mark_val);
    if (!view_superseded(v)) {
      emit1(EV_STARTED, v->ident, v->is_app_load ? 0 : v->cur_decision_of, v->load_token, 0, uri);
    } else if (v->held_fn) {
      webkit_web_view_stop_loading(wv);
    }
  } else if (ev == WEBKIT_LOAD_COMMITTED) {
    gboolean old = view_superseded(v);
    gboolean of_app = v->is_app_load;
    int64_t which = of_app ? 0 : v->cur_decision_of;
    v->committed = TRUE;
    v->to_item_move = FALSE;
    free(v->loading_uri);
    v->loading_uri = NULL;
    if (v->begun && !v->app_undecided) v->is_app_load = FALSE;
    WebKitBackForwardList *bfl = webkit_web_view_get_back_forward_list(wv);
    v->last_bfl_item = webkit_back_forward_list_get_current_item(bfl);
    v->doc_gen++;
    // The next page is measured as a first one is: at the view's height, 100vh and a footer would stay longer than the view.
    // So is one after a page that settled on being pictured whole: without that, it counts as longer than the view, whose window is not as high.
    gboolean was_giant = view_is_giant(v);
    v->leaving = v->stays_giant = v->by_view = FALSE;
    v->left = 0;
    if (was_giant || view_is_giant(v)) {
      v->content_w = v->content_h = 0;
      v->remeasure = TRUE;
      apply_size(v);
    }
    tag_item_doc_gen(v->last_bfl_item, v->doc_gen);
    if (v->place_active) {
      v->place_active = FALSE;
      install_user_scripts(v, v->bridge_js, NULL);
    }
    free(v->there_url);
    v->there_url = strdup(uri);
    v->there_from_text = of_app && v->from_text;
    v->composing_len = 0;
    if (v->starting) view_settled(v);
    if (!old) {
      int64_t item = current_item_code(v);
      emit1(EV_COMMITTED, v->ident, of_app ? 1 : 0, 0, item, uri);
      free(v->unsaid_url); v->unsaid_url = NULL;
    } else {
      free(v->unsaid_url);
      v->unsaid_url = strdup(uri);
      v->unsaid_of = which;
      v->unsaid_app = of_app;
    }
  } else if (ev == WEBKIT_LOAD_FINISHED) {
    v->load_active = FALSE;
    v->to_item_move = FALSE;
    free(v->loading_uri);
    v->loading_uri = NULL;
    // If a main-frame policy decision is currently open, defer EV_FINISHED until Java answers it:
    // if allowed, the old page ends via endsWithout after the new load's 204/download; if rejected, emit it then.
    if (v->committed && g_hash_table_size(v->decisions) > 0) {
      GHashTableIter it;
      gpointer k, val;
      g_hash_table_iter_init(&it, v->decisions);
      while (g_hash_table_iter_next(&it, &k, &val)) {
        DecisionItem *di = (DecisionItem *)val;
        if (di && di->is_main) {
          v->deferred_finish = TRUE;
          g_free(uri);
          return;
        }
      }
    }
    // If a new navigation was already queued/started (v->starting && !v->begun) or has not committed yet,
    // this FINISHED belongs to a previous/aborted page and must not emit EV_FINISHED ahead of EV_ERROR.
    gboolean stale = (v->starting && !v->begun) || !v->committed;
    if (v->starting && !stale) view_settled(v);
    if (!stale && !view_superseded(v)) {
      char *copy = strdup(v->there_url ? v->there_url : uri);
      view_facts(v, finished_facts_cb, copy);
    }
  }
  g_free(uri);
}

static gboolean on_load_failed(WebKitWebView *wv, WebKitLoadEvent ev, const char *failing_uri, GError *err, gpointer data) {
  (void)wv;
  SimView *v = (SimView *)data;
  if (v->destroyed) return TRUE;
  v->load_active = FALSE;
  v->to_item_move = FALSE;
  free(v->loading_uri);
  v->loading_uri = NULL;
  gboolean before = (ev == WEBKIT_LOAD_STARTED || ev == WEBKIT_LOAD_REDIRECTED);
  char *uri = normalize_file_url(failing_uri ? failing_uri : "");
  if (v->no_content_url && err && err->domain == WEBKIT_POLICY_ERROR) {
    g_free(uri);
    uri = g_strdup(v->no_content_url);
    free(v->no_content_url);
    v->no_content_url = NULL;
  }
  if (v->download_pending && err && err->domain == WEBKIT_POLICY_ERROR) {
    v->download_pending = FALSE;
    if (v->starting) view_settled(v);
    emit3(EV_DOWNLOAD, v->ident, v->download_len, 1, 0,
          v->download_url ? v->download_url : "",
          v->download_disp ? v->download_disp : "",
          v->download_mime ? v->download_mime : "");
    emit3(EV_ERROR, v->ident, 102, v->is_app_load ? 0 : v->cur_decision_of, 1,
          uri, "apksim.download", "");
    v->force_frame = TRUE;
    view_changed(v);
    g_free(uri);
    return TRUE;
  }
  const char *domain = NULL;
  int64_t code = 0;
  map_error(err, &domain, &code);
  if (!before && code == -999 && v->starting) {
    // Subresource cancellation on the previous page while a new navigation is starting (endsWithout finishes it).
    g_free(uri);
    return TRUE;
  }
  if (v->ignore_policy_cancel && code == 102) {
    v->ignore_policy_cancel = FALSE;
    g_free(uri);
    return TRUE;
  }
  gboolean old = view_superseded(v);
  if (v->starting) view_settled(v);
  if (old) {
    g_free(uri);
    return TRUE;
  }
  emit3(EV_ERROR, v->ident, code, v->is_app_load ? 0 : v->cur_decision_of, before ? 1 : 0,
        uri, domain, err && err->message ? err->message : "");
  g_free(uri);
  if (!before || code == -999 || code == 102) {
    v->force_frame = TRUE;
    view_changed(v);
  }
  return TRUE;
}

static gboolean on_web_process_terminated(WebKitWebView *wv, WebKitWebProcessTerminationReason reason, gpointer data) {
  (void)wv;
  (void)reason;
  SimView *v = (SimView *)data;
  if (!v->destroyed) emit0(EV_CRASHED, v->ident, 0, 0, 0);
  return TRUE;
}

static void free_decision_item(gpointer p) {
  DecisionItem *d = (DecisionItem *)p;
  if (!d) return;
  if (d->decision) g_object_unref(d->decision);
  free(d->url);
  free(d->method);
  free(d);
}

static gboolean is_download_mime(const char *mime) {
  if (!mime) return FALSE;
  return g_ascii_strcasecmp(mime, "application/pdf") == 0 ||
         g_ascii_strcasecmp(mime, "text/pdf") == 0 ||
         g_ascii_strcasecmp(mime, "application/octet-stream") == 0;
}

static void emit_http_error(SimView *v, WebKitURIResponse *resp, const char *method, gboolean is_main) {
  if (!resp) return;
  guint status = webkit_uri_response_get_status_code(resp);
  if (status < 400) return;
  const char *uri = webkit_uri_response_get_uri(resp);
  const char *mime = webkit_uri_response_get_mime_type(resp);
  SoupMessageHeaders *hdrs = webkit_uri_response_get_http_headers(resp);

  GPtrArray *arr = g_ptr_array_new();
  g_ptr_array_add(arr, (gpointer)(uri ? uri : ""));
  g_ptr_array_add(arr, (gpointer)(method ? method : "GET"));
  g_ptr_array_add(arr, (gpointer)(mime ? mime : ""));
  g_ptr_array_add(arr, (gpointer)"");
  if (hdrs) {
    SoupMessageHeadersIter iter;
    const char *name, *value;
    soup_message_headers_iter_init(&iter, hdrs);
    while (soup_message_headers_iter_next(&iter, &name, &value)) {
      g_ptr_array_add(arr, (gpointer)name);
      g_ptr_array_add(arr, (gpointer)value);
    }
  }
  emit_v(EV_HTTP_ERROR, v->ident, (int64_t)status, is_main ? 1 : 0, 0, (int)arr->len, (char **)arr->pdata);
  g_ptr_array_free(arr, TRUE);
}

typedef struct SubframePolicyCtx {
  int64_t view_id;
  WebKitPolicyDecision *decision;
  char *url;
  char *method;
  char *sch;
  gboolean is_redirect;
  gboolean is_gesture;
  gboolean is_history;
  gboolean is_new_win;
} SubframePolicyCtx;

static void emit_fetch_request(SimView *v, const char *url, WebKitURIRequest *req) {
  if (!v || v->destroyed || !url || !url[0]) return;
  GPtrArray *arr = g_ptr_array_new();
  g_ptr_array_add(arr, (gpointer)url);
  g_ptr_array_add(arr, (gpointer)"GET");
  gboolean has_ua = FALSE;
  SoupMessageHeaders *h = req ? webkit_uri_request_get_http_headers(req) : NULL;
  if (h) {
    SoupMessageHeadersIter it;
    const char *name, *value;
    soup_message_headers_iter_init(&it, h);
    while (soup_message_headers_iter_next(&it, &name, &value)) {
      if (g_ascii_strcasecmp(name, "X-Apksim-View") == 0) continue;
      if (g_ascii_strcasecmp(name, "User-Agent") == 0) has_ua = TRUE;
      g_ptr_array_add(arr, (gpointer)name);
      g_ptr_array_add(arr, (gpointer)value);
    }
  }
  WebKitSettings *s = webkit_web_view_get_settings(v->web);
  const char *ua = s ? webkit_settings_get_user_agent(s) : NULL;
  if (!has_ua && ua && ua[0]) {
    g_ptr_array_add(arr, (gpointer)"User-Agent");
    g_ptr_array_add(arr, (gpointer)ua);
  }
  emit_v(EV_FETCH, v->ident, 0, 0, 0, (int)arr->len, (char **)arr->pdata);
  g_ptr_array_free(arr, TRUE);
}

static void emit_policy_decision_ex(SimView *v, WebKitPolicyDecision *decision, const char *url, const char *method,
                                    const char *sch, gboolean is_main, gboolean is_redirect, gboolean is_gesture,
                                    gboolean is_history, gboolean is_new_win, const char *from_override,
                                    const char *post_body_raw) {
  if (!is_main && (strcmp(url, "about:blank") == 0 || strcmp(url, "about:srcdoc") == 0)) {
    if (decision) webkit_policy_decision_use(decision);
    return;
  }
  int64_t dec_id = next_call_id++;
  if (decision) {
    DecisionItem *di = calloc(1, sizeof(DecisionItem));
    di->decision = g_object_ref(decision);
    di->dec_id = dec_id;
    di->is_main = is_main;
    di->is_redirect = is_redirect;
    di->is_file_nav = is_main && strcmp(sch, "file") == 0;
    di->url = strdup(url ? url : "");
    di->method = strdup(method ? method : "GET");

    int64_t *kp = malloc(sizeof(int64_t));
    *kp = dec_id;
    g_hash_table_insert(v->decisions, kp, di);
  }

  gchar *body_b64 = NULL;
  if (is_main && method && g_ascii_strcasecmp(method, "POST") == 0) {
    PostForm *pf = calloc(1, sizeof(PostForm));
    pf->url = strdup(url ? url : "");
    if (post_body_raw) {
      pf->body_len = strlen(post_body_raw);
      pf->body = malloc(pf->body_len + 1);
      memcpy(pf->body, post_body_raw, pf->body_len + 1);
      body_b64 = g_base64_encode(pf->body, pf->body_len);
    }
    int64_t *fkp = malloc(sizeof(int64_t));
    *fkp = dec_id;
    g_hash_table_insert(v->forms, fkp, pf);
  }

  int flags = (is_main ? GOES_MAIN : 0) |
              (is_redirect ? GOES_REDIRECT : 0) |
              (is_gesture ? GOES_GESTURE : 0) |
              (is_history ? GOES_HISTORY : 0) |
              (is_new_win ? GOES_NEW_WINDOW : 0);

  char *from_sch = from_override ? strdup(from_override) : scheme_of(v->there_url);
  if (body_b64) {
    char *arr[4] = {(char *)(url ? url : ""), (char *)(method ? method : "GET"), from_sch, body_b64};
    emit_v(EV_POLICY, v->ident, dec_id, flags, 0, 4, arr);
    g_free(body_b64);
  } else {
    emit3(EV_POLICY, v->ident, dec_id, flags, 0, url ? url : "", method ? method : "GET", from_sch);
  }
  free(from_sch);
}

static void emit_policy_decision(SimView *v, WebKitPolicyDecision *decision, const char *url, const char *method,
                                 const char *sch, gboolean is_main, gboolean is_redirect, gboolean is_gesture,
                                 gboolean is_history, gboolean is_new_win) {
  emit_policy_decision_ex(v, decision, url, method, sch, is_main, is_redirect, is_gesture, is_history, is_new_win,
                          NULL, NULL);
}

static void on_subframe_check_done(GObject *obj, GAsyncResult *res, gpointer data) {
  SubframePolicyCtx *c = (SubframePolicyCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  SimView *v = view_find(c->view_id);
  if (!v || v->destroyed) {
    if (c->decision) webkit_policy_decision_ignore(c->decision);
  } else {
    const char *ans = "main";
    if (reply) {
      GVariant *params = webkit_user_message_get_parameters(reply);
      if (params) g_variant_get(params, "(&s)", &ans);
    }
    if (g_strcmp0(ans, "download") == 0) {
      if (is_web_url(c->url)) {
        WebKitURIRequest *req = NULL;
        if (c->decision) {
          WebKitNavigationPolicyDecision *nd = WEBKIT_NAVIGATION_POLICY_DECISION(c->decision);
          WebKitNavigationAction *act = webkit_navigation_policy_decision_get_navigation_action(nd);
          req = act ? webkit_navigation_action_get_request(act) : NULL;
          v->ignore_policy_cancel = TRUE;
          webkit_policy_decision_ignore(c->decision);
        }
        if (web_open) {
          emit_fetch_request(v, c->url, req);
        } else {
          int64_t dec_id = next_call_id++;
          DecisionItem *di = calloc(1, sizeof(DecisionItem));
          di->dec_id = dec_id;
          di->is_download_file = TRUE;
          di->url = strdup(c->url ? c->url : "");
          di->method = strdup("GET");
          int64_t *kp = malloc(sizeof(int64_t));
          *kp = dec_id;
          g_hash_table_insert(v->decisions, kp, di);
          emit3(EV_POLICY, v->ident, dec_id, GOES_FILE, 0, c->url ? c->url : "", "GET", "");
        }
      } else if (c->decision) {
        webkit_policy_decision_download(c->decision);
      }
    } else if (g_strcmp0(ans, "sub-same") == 0) {
      if (c->decision) webkit_policy_decision_use(c->decision);
    } else if (g_strcmp0(ans, "from-web") == 0) {
      emit_policy_decision_ex(v, c->decision, c->url, c->method, c->sch, TRUE,
                              c->is_redirect, c->is_gesture, c->is_history, c->is_new_win, "https", NULL);
    } else if (g_str_has_prefix(ans, "post\n") || g_strcmp0(ans, "post") == 0) {
      const char *body = g_str_has_prefix(ans, "post\n") ? (ans + 5) : "";
      emit_policy_decision_ex(v, c->decision, c->url, "POST", c->sch, TRUE,
                              c->is_redirect, c->is_gesture, c->is_history, c->is_new_win, NULL, body);
    } else {
      gboolean is_main = g_strcmp0(ans, "sub") != 0;
      emit_policy_decision_ex(v, c->decision, c->url, c->method, c->sch, is_main,
                              c->is_redirect, c->is_gesture, c->is_history, c->is_new_win, NULL, NULL);
    }
  }
  if (reply) g_object_unref(reply);
  if (c->decision) g_object_unref(c->decision);
  free(c->url);
  free(c->method);
  free(c->sch);
  free(c);
}

static gboolean on_decide_policy(WebKitWebView *wv, WebKitPolicyDecision *decision,
                                 WebKitPolicyDecisionType type, gpointer data) {
  (void)wv;
  SimView *v = (SimView *)data;
  if (v->destroyed) {
    webkit_policy_decision_ignore(decision);
    return TRUE;
  }

  if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
    WebKitResponsePolicyDecision *rd = WEBKIT_RESPONSE_POLICY_DECISION(decision);
    WebKitURIResponse *resp = webkit_response_policy_decision_get_response(rd);
    WebKitURIRequest *req = webkit_response_policy_decision_get_request(rd);
    gboolean is_main = webkit_response_policy_decision_is_main_frame_main_resource(rd);
    guint status = resp ? webkit_uri_response_get_status_code(resp) : 200;
    const char *mime = resp ? webkit_uri_response_get_mime_type(resp) : "";
    SoupMessageHeaders *hdrs = resp ? webkit_uri_response_get_http_headers(resp) : NULL;
    const char *disp = hdrs ? soup_message_headers_get_one(hdrs, "Content-Disposition") : NULL;
    const char *clen = hdrs ? soup_message_headers_get_one(hdrs, "Content-Length") : NULL;
    const char *method = req ? webkit_uri_request_get_http_method(req) : "GET";

    if (is_main && status >= 400) emit_http_error(v, resp, method, TRUE);
    gboolean none = (status == 204 || status == 205);
    gboolean attach = disp && g_ascii_strncasecmp(disp, "attachment", 10) == 0;
    gboolean supported = webkit_response_policy_decision_is_mime_type_supported(rd);
    gboolean is_file = !none && (!supported || is_download_mime(mime) || attach);
    if (!none && !is_file) {
      webkit_policy_decision_use(decision);
      return TRUE;
    }
    if (is_file) {
      int64_t len = clen ? atoll(clen) : (resp ? (int64_t)webkit_uri_response_get_content_length(resp) : -1);
      const char *url = resp ? webkit_uri_response_get_uri(resp) : "";
      if (is_main) {
        v->download_pending = TRUE;
        free(v->download_url); v->download_url = strdup(url ? url : "");
        free(v->download_disp); v->download_disp = strdup(disp ? disp : "");
        free(v->download_mime); v->download_mime = strdup(mime ? mime : "");
        v->download_len = len;
      } else {
        emit3(EV_DOWNLOAD, v->ident, len, 0, 0, url ? url : "", disp ? disp : "", mime ? mime : "");
      }
    }
    if (none && is_main) {
      const char *url = resp ? webkit_uri_response_get_uri(resp) : "";
      free(v->no_content_url);
      v->no_content_url = strdup(url ? url : "");
    }
    webkit_policy_decision_ignore(decision);
    return TRUE;
  }

  if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION ||
      type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) {
    WebKitNavigationPolicyDecision *nd = WEBKIT_NAVIGATION_POLICY_DECISION(decision);
    WebKitNavigationAction *action = webkit_navigation_policy_decision_get_navigation_action(nd);
    WebKitURIRequest *req = webkit_navigation_action_get_request(action);
    const char *raw_url = req ? webkit_uri_request_get_uri(req) : "";
    char *url = normalize_file_url(raw_url);
    const char *method = req ? webkit_uri_request_get_http_method(req) : "GET";
    if (!method) method = "GET";
    WebKitNavigationType nav_type = webkit_navigation_action_get_navigation_type(action);
    gboolean is_new_win = (type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION);
    gboolean is_redirect = webkit_navigation_action_is_redirect(action);
    gboolean is_gesture = !is_redirect && webkit_navigation_action_is_user_gesture(action);
    gboolean is_history = (nav_type == WEBKIT_NAVIGATION_TYPE_BACK_FORWARD);

    // about:srcdoc is always a subframe and never asked of Java.
    if (!is_new_win && strcmp(url, "about:srcdoc") == 0) {
      g_free(url);
      webkit_policy_decision_use(decision);
      return TRUE;
    }

    if (!is_new_win && v->loading_file_bytes && starts_ci(url, "file://")) {
      v->loading_file_bytes = FALSE;
      v->app_undecided = FALSE;  // the latest load is the app's file, asked about here
      g_free(url);
      webkit_policy_decision_use(decision);
      return TRUE;
    }

    char *sch = scheme_of(url);
    gboolean is_script = strcmp(sch, "javascript") == 0;
    // Match our own app load (including reload, back/forward, and trailing-slash normalization).
    gboolean url_matches_app = FALSE;
    if (v->is_app_load && v->address) {
      char *a = without_fragment(url), *b = without_fragment(v->address);
      url_matches_app = urls_same_ignoring_slash(a, b) || (starts_ci(v->address, "data:") && starts_ci(url, "data:"));
      free(a); free(b);
    }
    gboolean app_nav_type = (nav_type == WEBKIT_NAVIGATION_TYPE_OTHER ||
                             nav_type == WEBKIT_NAVIGATION_TYPE_BACK_FORWARD ||
                             nav_type == WEBKIT_NAVIGATION_TYPE_RELOAD ||
                             nav_type == WEBKIT_NAVIGATION_TYPE_FORM_RESUBMITTED);
    gboolean is_mine = !is_new_win && !is_redirect && v->is_app_load && app_nav_type &&
                       (url_matches_app || (v->starting && !v->begun));
    gboolean is_in_page = FALSE;
    if (!is_new_win && !is_redirect && url && strchr(url, '#') && v->there_url) {
      char *a = without_fragment(url), *b = without_fragment(v->there_url);
      is_in_page = strcmp(a, b) == 0;
      free(a); free(b);
    }

    // Reject page-initiated history.back()/forward() into entries cleared by clearHistory().
    if (is_history && !v->is_app_load && v->cleared_items && g_hash_table_size(v->cleared_items) > 0) {
      WebKitBackForwardList *bfl = webkit_web_view_get_back_forward_list(v->web);
      WebKitBackForwardListItem *items[3] = {
          webkit_back_forward_list_get_current_item(bfl),
          webkit_back_forward_list_get_back_item(bfl),
          webkit_back_forward_list_get_forward_item(bfl),
      };
      for (int i = 0; i < 3; i++) {
        if (!items[i]) continue;
        int64_t id = item_number(items[i]);
        if (id && g_hash_table_contains(v->cleared_items, &id) &&
            urls_same_ignoring_slash(url, webkit_back_forward_list_item_get_uri(items[i]))) {
          free(sch);
          g_free(url);
          webkit_policy_decision_ignore(decision);
          return TRUE;
        }
      }
    }

    // Only its own address ends the wait: an earlier load's question may still arrive, and is the app's too. A reload
    // may be of another address than the one kept (after pushState).
    if (is_mine && (url_matches_app || nav_type == WEBKIT_NAVIGATION_TYPE_RELOAD)) v->app_undecided = FALSE;

    if (!is_new_win && (is_mine || is_in_page || is_script)) {
      free(sch);
      g_free(url);
      webkit_policy_decision_use(decision);
      return TRUE;
    }

    // If an app load is currently starting, drop stale navigations from the old page (mirroring webview.m).
    if (!is_new_win && !is_redirect && !is_gesture && v->starting && v->is_app_load && !url_matches_app) {
      free(sch);
      g_free(url);
      webkit_policy_decision_ignore(decision);
      return TRUE;
    }

    SoupMessageHeaders *hdrs = req ? webkit_uri_request_get_http_headers(req) : NULL;
    const char *dest = hdrs ? soup_message_headers_get_one(hdrs, "Sec-Fetch-Dest") : NULL;
    if (dest && g_ascii_strcasecmp(dest, "document") == 0 && v->mark_val) {
      char *val = g_strdup_printf("%s.1", v->mark_val);
      soup_message_headers_replace(hdrs, "X-Apksim-View", val);
      g_free(val);
    }
    if (is_history || is_redirect) {
      gboolean is_main = is_history || (dest && g_ascii_strcasecmp(dest, "document") == 0) || (is_redirect && (!v->committed || v->load_active));
      emit_policy_decision(v, decision, url, method, sch, is_main, is_redirect, is_gesture, is_history, is_new_win);
      free(sch);
      g_free(url);
      return TRUE;
    }
    if (!is_new_win && dest && (g_ascii_strcasecmp(dest, "iframe") == 0 || g_ascii_strcasecmp(dest, "frame") == 0)) {
      emit_policy_decision(v, decision, url, method, sch, FALSE, is_redirect, is_gesture, is_history, FALSE);
      free(sch);
      g_free(url);
      return TRUE;
    }

    // Ask the WebProcess whether this navigation targets an <iframe>/<frame> in the document.
    gboolean is_form = (nav_type == WEBKIT_NAVIGATION_TYPE_FORM_SUBMITTED ||
                        nav_type == WEBKIT_NAVIGATION_TYPE_FORM_RESUBMITTED ||
                        g_ascii_strcasecmp(method, "POST") == 0);
    SubframePolicyCtx *ctx = calloc(1, sizeof(SubframePolicyCtx));
    ctx->view_id = v->ident;
    ctx->decision = g_object_ref(decision);
    ctx->url = strdup(url ? url : "");
    ctx->method = strdup(method);
    ctx->sch = sch;  // transfers ownership
    ctx->is_redirect = is_redirect;
    ctx->is_gesture = is_gesture;
    ctx->is_history = is_history;
    ctx->is_new_win = is_new_win;
    WebKitUserMessage *msg = webkit_user_message_new("is-subframe", g_variant_new("(sb)", ctx->url, is_form));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, on_subframe_check_done, ctx);
    g_free(url);
    return TRUE;
  }

  return FALSE;
}

static GtkWidget *on_create_window(WebKitWebView *wv, WebKitNavigationAction *action, gpointer data) {
  (void)wv;
  SimView *v = (SimView *)data;
  if (v->destroyed) return NULL;
  WebKitURIRequest *req = webkit_navigation_action_get_request(action);
  const char *raw_url = req ? webkit_uri_request_get_uri(req) : "";
  const char *method = req ? webkit_uri_request_get_http_method(req) : "GET";
  if (!method) method = "GET";
  WebKitNavigationType nav_type = webkit_navigation_action_get_navigation_type(action);
  gboolean is_form = (nav_type == WEBKIT_NAVIGATION_TYPE_FORM_SUBMITTED ||
                      nav_type == WEBKIT_NAVIGATION_TYPE_FORM_RESUBMITTED ||
                      g_ascii_strcasecmp(method, "POST") == 0);
  char *url = normalize_file_url(raw_url);
  if (url && url[0] && !starts_ci(url, "about:")) {
    gboolean is_gesture = webkit_navigation_action_is_user_gesture(action);
    char *sch = scheme_of(url);
    SubframePolicyCtx *ctx = calloc(1, sizeof(SubframePolicyCtx));
    ctx->view_id = v->ident;
    ctx->decision = NULL;
    ctx->url = strdup(url);
    ctx->method = strdup(method);
    ctx->sch = sch;
    ctx->is_redirect = FALSE;
    ctx->is_gesture = is_gesture;
    ctx->is_history = FALSE;
    ctx->is_new_win = TRUE;
    WebKitUserMessage *msg = webkit_user_message_new("is-subframe", g_variant_new("(sb)", ctx->url, is_form));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, on_subframe_check_done, ctx);
  }
  g_free(url);
  return NULL;
}

static gboolean on_script_dialog(WebKitWebView *wv, WebKitScriptDialog *dialog, gpointer data) {
  (void)wv;
  SimView *v = (SimView *)data;
  if (v->destroyed) return TRUE;
  WebKitScriptDialogType dt = webkit_script_dialog_get_dialog_type(dialog);
  if (dt == WEBKIT_SCRIPT_DIALOG_BEFORE_UNLOAD_CONFIRM) {
    webkit_script_dialog_confirm_set_confirmed(dialog, FALSE);
    emit1(EV_DIALOG, v->ident, 0, 0, 0, "beforeunload");
    return TRUE;
  }
  const char *msg = webkit_script_dialog_get_message(dialog);
  if (!msg) msg = "";
  int64_t call_id = next_call_id++;
  BridgeCall *bc = malloc(sizeof(BridgeCall));
  bc->view_id = v->ident;
  bc->dialog = webkit_script_dialog_ref(dialog);  // the page's script waits until it is closed
  int64_t *kp = malloc(sizeof(int64_t));
  *kp = call_id;
  g_hash_table_insert(bridge_calls, kp, bc);
  const char *uri = webkit_web_view_get_uri(v->web);
  char *said[4] = {"prompt", (char *)(uri ? uri : ""), (char *)msg, ""};
  if (dt != WEBKIT_SCRIPT_DIALOG_PROMPT) {
    said[0] = dt == WEBKIT_SCRIPT_DIALOG_ALERT ? "alert" : "confirm";
    emit_v(EV_DIALOG, v->ident, call_id, 0, 0, 4, said);
  } else if (bridge_prefix && g_str_has_prefix(msg, bridge_prefix)) {
    emit1(EV_BRIDGE, v->ident, call_id, 0, 0, msg + strlen(bridge_prefix));
  } else {
    const char *text = webkit_script_dialog_prompt_get_default_text(dialog);
    if (text) said[3] = (char *)text;
    emit_v(EV_DIALOG, v->ident, call_id, 0, 0, 4, said);
  }
  return TRUE;
}

// NULL: cancelled. Frees the call.
static void answer_dialog(BridgeCall *bc, const char *result) {
  WebKitScriptDialogType dt = webkit_script_dialog_get_dialog_type(bc->dialog);
  if (dt == WEBKIT_SCRIPT_DIALOG_PROMPT) webkit_script_dialog_prompt_set_text(bc->dialog, result);
  else if (dt == WEBKIT_SCRIPT_DIALOG_CONFIRM) webkit_script_dialog_confirm_set_confirmed(bc->dialog, result != NULL);
  webkit_script_dialog_close(bc->dialog);
  webkit_script_dialog_unref(bc->dialog);
  free(bc);
}

typedef struct ResCtx {
  int64_t view_id;
  char *url;
  char *method;
  gboolean is_main;
} ResCtx;

static void on_res_response_notify(GObject *obj, GParamSpec *pspec, gpointer data) {
  (void)pspec;
  ResCtx *rc = (ResCtx *)data;
  SimView *v = view_find(rc->view_id);
  if (!v || v->destroyed || rc->is_main) return;
  WebKitURIResponse *resp = webkit_web_resource_get_response(WEBKIT_WEB_RESOURCE(obj));
  if (resp && webkit_uri_response_get_status_code(resp) >= 400) {
    emit_http_error(v, resp, rc->method, FALSE);
  }
}

static void on_res_failed(WebKitWebResource *res, GError *err, gpointer data) {
  (void)res;
  ResCtx *rc = (ResCtx *)data;
  SimView *v = view_find(rc->view_id);
  if (!v || v->destroyed || rc->is_main) return;
  const char *domain = NULL;
  int64_t code = 0;
  map_error(err, &domain, &code);
  if (code == -999 || code == 102) return;
  if (strcmp(domain, "WebKitErrorDomain") == 0 && code == 104) {
    emit1(EV_BLOCKED, v->ident, 0, 0, 0, rc->url);
    return;
  }
  emit3(EV_FAILED_PART, v->ident, code, 0, 0, rc->url, rc->method, domain);
}

static void on_res_finished(WebKitWebResource *res, gpointer data) {
  (void)res;
  ResCtx *rc = (ResCtx *)data;
  free(rc->url);
  free(rc->method);
  free(rc);
}

static void on_resource_load_started(WebKitWebView *wv, WebKitWebResource *res, WebKitURIRequest *req, gpointer data) {
  SimView *v = (SimView *)data;
  if (v->destroyed) return;
  const char *uri = req ? webkit_uri_request_get_uri(req) : webkit_web_resource_get_uri(res);
  if (!uri || starts_ci(uri, "apksim-file://")) return;
  const char *method = req ? webkit_uri_request_get_http_method(req) : "GET";
  gboolean is_main = (res == webkit_web_view_get_main_resource(wv)) ||
                     (v->load_active && !v->committed && v->address && strcmp(uri, v->address) == 0);
  gboolean skip_res = FALSE;
  if (is_main && v->again_url && strcmp(uri, v->again_url) == 0) {
    free(v->again_url);
    v->again_url = NULL;
    skip_res = TRUE;
  }
  if (!skip_res && !starts_ci(uri, "content://")) emit1(EV_RESOURCE, v->ident, 0, 0, 0, uri);
  ResCtx *rc = calloc(1, sizeof(ResCtx));
  rc->view_id = v->ident;
  rc->url = strdup(uri);
  rc->method = strdup(method ? method : "GET");
  rc->is_main = is_main;
  g_signal_connect(res, "notify::response", G_CALLBACK(on_res_response_notify), rc);
  g_signal_connect(res, "failed", G_CALLBACK(on_res_failed), rc);
  g_signal_connect(res, "finished", G_CALLBACK(on_res_finished), rc);
}

static void on_download_response(GObject *obj, GParamSpec *pspec, gpointer data) {
  (void)pspec;
  WebKitDownload *dl = WEBKIT_DOWNLOAD(obj);
  int64_t view_id = (int64_t)(intptr_t)data;
  SimView *v = view_find(view_id);
  WebKitURIResponse *resp = webkit_download_get_response(dl);
  if (v && !v->destroyed && resp && webkit_uri_response_get_status_code(resp) < 400) {
    SoupMessageHeaders *h = webkit_uri_response_get_http_headers(resp);
    const char *disp = h ? soup_message_headers_get_one(h, "Content-Disposition") : NULL;
    const char *clen = h ? soup_message_headers_get_one(h, "Content-Length") : NULL;
    int64_t len = clen ? atoll(clen) : (int64_t)webkit_uri_response_get_content_length(resp);
    emit3(EV_DOWNLOAD, v->ident, len, 0, 0,
          webkit_uri_response_get_uri(resp) ? webkit_uri_response_get_uri(resp) : "",
          disp ? disp : "",
          webkit_uri_response_get_mime_type(resp) ? webkit_uri_response_get_mime_type(resp) : "");
  }
  webkit_download_cancel(dl);
}

static void on_download_started(WebKitWebContext *ctx, WebKitDownload *dl, gpointer data) {
  (void)ctx;
  (void)data;
  WebKitWebView *wv = webkit_download_get_web_view(dl);
  SimView *v = view_for_web(wv);
  if (!v || v->destroyed) {
    webkit_download_cancel(dl);
    return;
  }
  WebKitURIRequest *req = webkit_download_get_request(dl);
  const char *uri = req ? webkit_uri_request_get_uri(req) : NULL;
  if (uri && is_web_url(uri)) {
    // Route HTTP/HTTPS <a download> through PageHandled.file (EV_FETCH) so shouldInterceptRequest works
    // and an immediate location.href navigation does not abort the download (matching webview.m).
    webkit_download_cancel(dl);
    if (web_open) {
      emit_fetch_request(v, uri, req);
    } else {
      int64_t dec_id = next_call_id++;
      DecisionItem *di = calloc(1, sizeof(DecisionItem));
      di->dec_id = dec_id;
      di->is_download_file = TRUE;
      di->url = strdup(uri);
      di->method = strdup("GET");
      int64_t *kp = malloc(sizeof(int64_t));
      *kp = dec_id;
      g_hash_table_insert(v->decisions, kp, di);
      emit3(EV_POLICY, v->ident, dec_id, GOES_FILE, 0, uri, "GET", "");
    }
    return;
  }
  if (webkit_download_get_response(dl)) {
    on_download_response(G_OBJECT(dl), NULL, (gpointer)(intptr_t)v->ident);
    return;
  }
  g_signal_connect(dl, "notify::response", G_CALLBACK(on_download_response), (gpointer)(intptr_t)v->ident);
}

// ---------------------------------------------------------------- input queue & helpers

static void finish_input(SimView *v, InputItem *item, const char *answer) {
  if (!v || v->destroyed) return;
  v->in_running = FALSE;
  int64_t done_count = (v->in_head == NULL) ? ++v->input_done : 0;
  emit1(EV_INPUT, v->ident, item->token, done_count, 0, answer ? answer : "");
  if (item->cleanup) item->cleanup(item);
  free(item);
  view_changed(v);
  view_next_input(v);
}

static void view_next_input(SimView *v) {
  if (!v || v->destroyed || v->in_running || !v->in_head) return;
  v->in_running = TRUE;
  InputItem *item = v->in_head;
  v->in_head = item->next;
  if (!v->in_head) v->in_tail = NULL;
  item->run(v, item);
}

static void queue_input(SimView *v, InputItem *item) {
  if (v->left <= MOST_LEFT) v->left = 0;  // what the user does may well make it fit, again and again
  item->next = NULL;
  if (v->in_tail) v->in_tail->next = item;
  else v->in_head = item;
  v->in_tail = item;
  view_next_input(v);
}

typedef struct AfterPageCtx {
  int64_t view_id;
  InputItem *item;
  char *answer;
  void (*extra)(SimView *v, InputItem *item);
} AfterPageCtx;

static void on_after_page_done(GObject *obj, GAsyncResult *res, gpointer data) {
  AfterPageCtx *c = (AfterPageCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  if (reply) g_object_unref(reply);
  SimView *v = view_find(c->view_id);
  if (v && !v->destroyed) {
    if (c->extra) c->extra(v, c->item);
    else finish_input(v, c->item, c->answer);
  } else {
    if (c->item && c->item->cleanup) c->item->cleanup(c->item);
    free(c->item);
  }
  free(c->answer);
  free(c);
}

static void after_page(SimView *v, const char *how, InputItem *item, const char *answer,
                       void (*extra)(SimView *, InputItem *)) {
  char *script = g_strdup_printf("window.apksimReport&&apksimReport(%s);''", how ? how : "");
  AfterPageCtx *c = calloc(1, sizeof(AfterPageCtx));
  c->view_id = v->ident;
  c->item = item;
  c->answer = answer ? strdup(answer) : NULL;
  c->extra = extra;
  WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", WATCH_WORLD, script, FALSE));
  webkit_web_view_send_message_to_page(v->web, msg, NULL, on_after_page_done, c);
  g_free(script);
}

// ---------------------------------------------------------------- GTK thread main & Xvfb

// Xvfb writes the digits and the newline separately. Closing after just the digits can
// make the second write fail with EPIPE, a fatal error for the server.
static gboolean read_display(int fd, char *display, size_t size, gint64 deadline) {
  struct pollfd p = { .fd = fd, .events = POLLIN };
  size_t used = 0;
  while (used < size) {
    gint64 left = deadline - g_get_monotonic_time();
    int rc = left > 0 ? poll(&p, 1, (left + 999) / 1000) : 0;
    if (rc < 0 && errno == EINTR) continue;
    if (rc <= 0) {
      fprintf(stderr, "[apksim] webview: waiting for Xvfb: %s\n", rc ? strerror(errno) : "timeout");
      return FALSE;
    }
    ssize_t n = read(fd, display + used, size - used);
    if (n < 0 && errno == EINTR) continue;
    if (n < 0) {
      fprintf(stderr, "[apksim] webview: reading Xvfb display number: %s\n", strerror(errno));
      return FALSE;
    }
    if (!n) break;
    used += n;
    if (display[used - 1] == '\n') {
      display[used - 1] = 0;
      if (used > 1 && strspn(display, "0123456789") == used - 1) return TRUE;
      break;
    }
  }
  fprintf(stderr, "[apksim] webview: incomplete or invalid Xvfb display number\n");
  return FALSE;
}

static gboolean start_xvfb(gint64 deadline) {
  int fds[2];
  if (pipe2(fds, O_CLOEXEC) != 0) {
    fprintf(stderr, "[apksim] webview: Xvfb pipe: %s\n", strerror(errno));
    return FALSE;
  }
  // Keep xkbcomp's routine warnings out of successful runs. Fall back to inherited stderr.
  int log = memfd_create("apksim-xvfb", MFD_CLOEXEC | MFD_ALLOW_SEALING);
  char fdstr[16];
  snprintf(fdstr, sizeof fdstr, "%d", fds[1]);
  pid_t pid = fork();
  if (pid == 0) {
    close(fds[0]);
    // stdout may carry instrumentation results. Keep the server and its helpers off it.
    int dn = open("/dev/null", O_WRONLY);
    if (dn >= 0 && dn != STDOUT_FILENO) {
      dup2(dn, STDOUT_FILENO);
      close(dn);
    }
    if (log >= 0) dup2(log, STDERR_FILENO);
    if (prctl(PR_SET_PDEATHSIG, SIGTERM) == 0 && fcntl(fds[1], F_SETFD, 0) == 0)
      execlp("Xvfb", "Xvfb", "-displayfd", fdstr, "-screen", "0", "4096x4096x24", "-nolisten", "tcp", (char *)NULL);
    static const char error[] = "could not launch Xvfb\n";
    ssize_t ignored = write(STDERR_FILENO, error, sizeof error - 1);
    (void)ignored;
    _exit(127);
  }
  if (pid < 0) fprintf(stderr, "[apksim] webview: Xvfb fork: %s\n", strerror(errno));
  close(fds[1]);
  char display[32] = ":";
  gboolean ok = pid > 0 && read_display(fds[0], display + 1, sizeof display - 1, deadline);
  close(fds[0]);
  if (ok) {
    if (setenv("DISPLAY", display, 1) != 0) {
      fprintf(stderr, "[apksim] webview: setting DISPLAY: %s\n", strerror(errno));
      ok = FALSE;
    } else if (!gtk_init_check(NULL, NULL)) {
      fprintf(stderr, "[apksim] webview: GTK could not open Xvfb display %s\n", display);
      unsetenv("DISPLAY");
      ok = FALSE;
    }
  }
  // Only reap failed attempts. Killing a connected server at exit triggers Xlib's
  // XIOError during System.exit(0); PR_SET_PDEATHSIG handles the successful one.
  if (!ok && pid > 0) {
    kill(pid, SIGKILL);
    while (waitpid(pid, NULL, 0) == -1 && errno == EINTR) {}
    if (log >= 0) {
      char tail[2048];
      off_t end = lseek(log, 0, SEEK_END);
      ssize_t n = pread(log, tail, sizeof tail, MAX(0, end - (off_t)sizeof tail));
      if (n > 0) fprintf(stderr, "[apksim] webview: Xvfb stderr: %.*s%s", (int)n, tail, tail[n - 1] == '\n' ? "" : "\n");
    }
  }
  if (log >= 0) {
    // The child keeps stderr for its lifetime. Retain no output after startup.
    fcntl(log, F_ADD_SEALS, F_SEAL_GROW);
    close(log);
  }
  return ok;
}

static gboolean init_gtk(void) {
  gtk_disable_setlocale();
  const char *disp = getenv("DISPLAY");
  if (disp && disp[0]) {
    if (gtk_init_check(NULL, NULL)) return TRUE;
    fprintf(stderr, "[apksim] webview: GTK could not open the supplied DISPLAY\n");
    return FALSE;
  }
  // The main thread waits for us. Share 3 s under its 5 s watchdog, reserving
  // 750 ms for a retry if the first child stalls. A fast failure costs only its actual time.
  gint64 deadline = g_get_monotonic_time() + 3 * G_TIME_SPAN_SECOND;
  if (start_xvfb(deadline - 750 * G_TIME_SPAN_MILLISECOND)) return TRUE;
  if (g_get_monotonic_time() >= deadline) return FALSE;
  fprintf(stderr, "[apksim] webview: retrying private Xvfb startup\n");
  return start_xvfb(deadline);
}

static void collect_clipboard(int64_t view_id);

static void on_clipboard_owner_change(GtkClipboard *cb, GdkEventOwnerChange *ev, gpointer data) {
  (void)cb; (void)data;
  if (setting_clipboard || !clipboard_view) return;
  if (ev && ev->reason != GDK_OWNER_CHANGE_NEW_OWNER) return;
  collect_clipboard(clipboard_view);
}

static void setup_web_context(void) {
  web_ctx = webkit_web_context_new_ephemeral();
  data_mgr = webkit_web_context_get_website_data_manager(web_ctx);
  webkit_web_context_set_cache_model(web_ctx, WEBKIT_CACHE_MODEL_WEB_BROWSER);
  g_signal_connect(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), "owner-change",
                   G_CALLBACK(on_clipboard_owner_change), NULL);
  if (ext_dir && ext_dir[0]) {
    webkit_web_context_set_web_extensions_directory(web_ctx, ext_dir);
    webkit_web_context_set_web_extensions_initialization_user_data(
        web_ctx, g_variant_new("(ss)", rules_dir ? rules_dir : "/tmp/apksim-webview-rules",
                               watch_script ? watch_script : ""));
  }
  WebKitSecurityManager *sec = webkit_web_context_get_security_manager(web_ctx);
  webkit_security_manager_register_uri_scheme_as_local(sec, "apksim-file");
  webkit_security_manager_register_uri_scheme_as_cors_enabled(sec, "apksim-file");
  webkit_security_manager_register_uri_scheme_as_cors_enabled(sec, "content");

  webkit_web_context_register_uri_scheme(web_ctx, "apksim-file", on_local_scheme, "apksim-file", NULL);
  webkit_web_context_register_uri_scheme(web_ctx, "content", on_local_scheme, "content", NULL);
  if (test_pages_enabled) {
    webkit_web_context_register_uri_scheme(web_ctx, "apksim-test", on_test_scheme, "apksim-test", NULL);
    webkit_web_context_register_uri_scheme(web_ctx, "apksim-test-hang", on_test_scheme, "apksim-test-hang", NULL);
  }
  g_signal_connect(web_ctx, "download-started", G_CALLBACK(on_download_started), NULL);
  // PageProxy verifies every upstream TLS certificate before signing a leaf with its ephemeral DeviceCa.
  webkit_website_data_manager_set_tls_errors_policy(data_mgr, WEBKIT_TLS_ERRORS_POLICY_IGNORE);
}

static void *gtk_thread_main(void *arg) {
  (void)arg;
  pthread_setname_np(pthread_self(), "apksim-webview-gtk");
  setenv("WEBKIT_DISABLE_DMABUF_RENDERER", "1", 0);
  setenv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS", "1", 0);
  setenv("LIBGL_ALWAYS_SOFTWARE", "1", 0);

  if (!init_gtk()) {
    pthread_mutex_lock(&init_mu);
    init_state = -1;
    pthread_cond_signal(&init_cv);
    pthread_mutex_unlock(&init_mu);
    return NULL;
  }

  views = g_hash_table_new_full(g_int64_hash, g_int64_equal, free, NULL);
  bridge_calls = g_hash_table_new_full(g_int64_hash, g_int64_equal, free, NULL);
  tasks = g_hash_table_new_full(g_int64_hash, g_int64_equal, free, NULL);
  filter_store = webkit_user_content_filter_store_new(rules_dir ? rules_dir : "/tmp/apksim-webview-rules");
  setup_web_context();
  close_network();

  pthread_mutex_lock(&init_mu);
  init_state = 1;
  pthread_cond_signal(&init_cv);
  pthread_mutex_unlock(&init_mu);

  gtk_main();
  return NULL;
}

// ---------------------------------------------------------------- JNI: Init & Network

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeInit(
    JNIEnv *env, jclass c, jstring jprefix, jstring jruleDir, jstring jkey,
    jstring jpageScript, jstring jwatchScript, jboolean testPages) {
  (void)c;
  bridge_prefix = jstr_dup(env, jprefix);
  rules_dir = jstr_dup(env, jruleDir);
  page_key = jstr_dup(env, jkey);
  page_script = jstr_dup(env, jpageScript);
  watch_script = jstr_dup(env, jwatchScript);
  test_pages_enabled = testPages ? TRUE : FALSE;

  Dl_info info;
  if (dladdr((void *)Java_dev_apksim_webview_Mac_nativeInit, &info) && info.dli_fname) {
    char *dir = g_path_get_dirname(info.dli_fname);
    ext_dir = g_build_filename(dir, "webview-ext", NULL);
    g_free(dir);
  }

  int err = pthread_create(&gtk_thread, NULL, gtk_thread_main, NULL);
  if (err) {
    fprintf(stderr, "[apksim] webview: starting GTK thread: %s\n", strerror(err));
    return JNI_FALSE;
  }
  pthread_mutex_lock(&init_mu);
  while (init_state == 0) pthread_cond_wait(&init_cv, &init_mu);
  int ok = (init_state == 1);
  pthread_mutex_unlock(&init_mu);
  return ok ? JNI_TRUE : JNI_FALSE;
}

static void do_opening_ready(void *arg) {
  (void)arg;
  ready = FALSE;
  opening = TRUE;
  if (open_now_fn) {
    WorkFn fn = open_now_fn;
    void *a = open_now_arg;
    open_now_fn = NULL;
    open_now_arg = NULL;
    fn(a);
  }
}

static void do_opening(void *arg) {
  (void)arg;
  when_ready(do_opening_ready, NULL);
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeOpening(JNIEnv *env, jclass c) {
  (void)env; (void)c;
  on_gtk(do_opening, NULL);
}

typedef struct OpenArg {
  char *why;
  int port;
  char *user;
  char *password;
  int reach;
} OpenArg;

static void on_open_filter_done(WebKitUserContentFilter *f, void *arg) {
  (void)arg;
  if (active_net_filter) webkit_user_content_filter_unref(active_net_filter);
  active_net_filter = f;
  web_open = TRUE;
  if (views) {
    GHashTableIter it;
    gpointer k, val;
    g_hash_table_iter_init(&it, views);
    while (g_hash_table_iter_next(&it, &k, &val)) apply_net_filter_to_view((SimView *)val);
  }
  pages_are_ready();
}

static void run_open(void *arg) {
  OpenArg *a = (OpenArg *)arg;
  if (a->why && a->why[0]) {
    fprintf(stderr, "[apksim] webview: pages have no network: %s\n", a->why);
    free(a->why); free(a->user); free(a->password); free(a);
    pages_are_ready();
    return;
  }
  no_network = a->reach != 0;
  names_alone = a->reach == 2;
  free(proxy_pass);
  proxy_pass = a->password ? strdup(a->password) : NULL;

  char *u_enc = g_uri_escape_string(a->user ? a->user : "", NULL, FALSE);
  char *p_enc = g_uri_escape_string(a->password ? a->password : "", NULL, FALSE);
  char *proxy_uri = g_strdup_printf("socks5://%s:%s@127.0.0.1:%d", u_enc, p_enc, a->port);
  g_free(u_enc);
  g_free(p_enc);

  WebKitNetworkProxySettings *ps = webkit_network_proxy_settings_new(proxy_uri, NULL);
  webkit_website_data_manager_set_network_proxy_settings(data_mgr, WEBKIT_NETWORK_PROXY_MODE_CUSTOM, ps);
  webkit_network_proxy_settings_free(ps);
  g_free(proxy_uri);

  free(a->why); free(a->user); free(a->password); free(a);

  // Remove the block-all filter (replace with a harmless no-op filter so every scheme flows through PageProxy).
  on_open_filter_done(NULL, NULL);
}

static void do_open(void *arg) {
  if (opening) {
    run_open(arg);
  } else {
    open_now_fn = run_open;
    open_now_arg = arg;
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeOpen(
    JNIEnv *env, jclass c, jstring jwhy, jint port, jstring juser, jstring jpassword,
    jbyteArray jkey, jint reach, jobjectArray janswered) {
  (void)c; (void)jkey; (void)janswered;
  OpenArg *a = calloc(1, sizeof(OpenArg));
  a->why = jstr_dup(env, jwhy);
  a->port = (int)port;
  a->user = jstr_dup(env, juser);
  a->password = jstr_dup(env, jpassword);
  a->reach = (int)reach;
  on_gtk(do_open, a);
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeMarks(JNIEnv *env, jclass c) {
  (void)env; (void)c;
  return JNI_TRUE;
}

typedef struct MarkArg {
  int64_t ident;
  char *mark;
  char **own;
  int own_count;
} MarkArg;

static void do_mark_ready(void *arg) {
  MarkArg *a = (MarkArg *)arg;
  SimView *v = view_find(a->ident);
  if (!v || v->destroyed || v->mark_val) {
    free(a->mark);
    free_str_array(a->own, a->own_count);
    free(a);
    return;
  }
  v->mark_val = strdup(a->mark);
  write_page_file(v, "mark", v->mark_val);
  WebKitUserMessage *msg = webkit_user_message_new("set-mark", g_variant_new("(s)", v->mark_val));
  webkit_web_view_send_message_to_page(v->web, msg, NULL, NULL, NULL);
  free(a->mark);
  free_str_array(a->own, a->own_count);
  free(a);
}

static void do_mark(void *arg) { when_ready(do_mark_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeMark(
    JNIEnv *env, jclass c, jlong ident, jstring jmark, jobjectArray jown) {
  (void)c;
  MarkArg *a = calloc(1, sizeof(MarkArg));
  a->ident = (int64_t)ident;
  a->mark = jstr_dup(env, jmark);
  a->own = jstr_array_dup(env, jown, &a->own_count);
  on_gtk(do_mark, a);
}

static void on_clear_data_done(GObject *obj, GAsyncResult *res, gpointer data) {
  (void)data;
  webkit_website_data_manager_clear_finish(WEBKIT_WEBSITE_DATA_MANAGER(obj), res, NULL);
  pages_are_ready();
}

static void do_reset_ready(void *arg) {
  (void)arg;
  ready = FALSE;
  webkit_website_data_manager_clear(data_mgr, WEBKIT_WEBSITE_DATA_ALL, 0, NULL, on_clear_data_done, NULL);
}

static void do_reset(void *arg) { when_ready(do_reset_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeReset(JNIEnv *env, jclass c) {
  (void)env; (void)c;
  cookie_filled = 0;
  on_gtk(do_reset, NULL);
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeOnlyItsOwn(JNIEnv *env, jclass c, jstring jhost) {
  (void)env; (void)c; (void)jhost;
  return JNI_FALSE;
}

// ---------------------------------------------------------------- JNI: Cookies

typedef struct CookieArg {
  gboolean gone;
  char *name, *value, *domain, *path, *same_site;
  gboolean secure, http_only;
  double expires;
} CookieArg;

static void do_cookie_ready(void *arg) {
  CookieArg *a = (CookieArg *)arg;
  SoupCookie *ck = soup_cookie_new(a->name, a->value, a->domain, a->path, -1);
  soup_cookie_set_secure(ck, a->secure);
  soup_cookie_set_http_only(ck, a->http_only);
  if (a->same_site && g_ascii_strcasecmp(a->same_site, "lax") == 0)
    soup_cookie_set_same_site_policy(ck, SOUP_SAME_SITE_POLICY_LAX);
  else if (a->same_site && g_ascii_strcasecmp(a->same_site, "strict") == 0)
    soup_cookie_set_same_site_policy(ck, SOUP_SAME_SITE_POLICY_STRICT);
  else if (a->same_site && g_ascii_strcasecmp(a->same_site, "none") == 0)
    soup_cookie_set_same_site_policy(ck, SOUP_SAME_SITE_POLICY_NONE);
  if (a->expires != 0.0) {
    GDateTime *dt = g_date_time_new_from_unix_utc((gint64)llround(a->expires));
    if (dt) {
      soup_cookie_set_expires(ck, dt);
      g_date_time_unref(dt);
    }
  }
  WebKitCookieManager *cm = webkit_website_data_manager_get_cookie_manager(data_mgr);
  if (a->gone) webkit_cookie_manager_delete_cookie(cm, ck, NULL, NULL, NULL);
  else webkit_cookie_manager_add_cookie(cm, ck, NULL, NULL, NULL);
  soup_cookie_free(ck);
  free(a->name); free(a->value); free(a->domain); free(a->path); free(a->same_site);
  free(a);
}

static void do_cookie(void *arg) { when_ready(do_cookie_ready, arg); }

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeCookie(
    JNIEnv *env, jclass c, jboolean gone, jstring jname, jstring jvalue, jstring jdomain,
    jstring jpath, jboolean secure, jboolean httpOnly, jstring jsameSite, jdouble expires, jlong profile) {
  (void)profile;
  (void)c;
  char *name = jstr_dup(env, jname);
  if (!name || !name[0]) { free(name); return JNI_FALSE; }
  CookieArg *a = calloc(1, sizeof(CookieArg));
  a->gone = gone ? TRUE : FALSE;
  a->name = name;
  a->value = jstr_dup(env, jvalue);
  a->domain = jstr_dup(env, jdomain);
  a->path = jstr_dup(env, jpath);
  a->same_site = jstr_dup(env, jsameSite);
  a->secure = secure ? TRUE : FALSE;
  a->http_only = httpOnly ? TRUE : FALSE;
  a->expires = expires;
  on_gtk(do_cookie, a);
  return JNI_TRUE;
}

static void do_accept_cookies_ready(void *arg) {
  gboolean accept = (gboolean)(intptr_t)arg;
  WebKitCookieManager *cm = webkit_website_data_manager_get_cookie_manager(data_mgr);
  webkit_cookie_manager_set_accept_policy(cm, accept ? WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY : WEBKIT_COOKIE_POLICY_ACCEPT_NEVER);
}

static void do_accept_cookies(void *arg) { when_ready(do_accept_cookies_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeAcceptCookies(JNIEnv *env, jclass c, jboolean accept, jlong profile) {
  (void)profile;
  (void)env; (void)c;
  if (!accept) cookie_filled = 0;
  on_gtk(do_accept_cookies, (void *)(intptr_t)(accept ? 1 : 0));
}

static void on_filled_cookies(GObject *obj, GAsyncResult *res, gpointer data) {
  int fill = (int)(intptr_t)data;
  GList *list = webkit_cookie_manager_get_all_cookies_finish(WEBKIT_COOKIE_MANAGER(obj), res, NULL);
  if (list) g_list_free_full(list, (GDestroyNotify)soup_cookie_free);
  if (fill == cookie_fills) cookie_filled = 1;
}

static void do_cookies_filled_ready(void *arg) {
  WebKitCookieManager *cm = webkit_website_data_manager_get_cookie_manager(data_mgr);
  webkit_cookie_manager_get_all_cookies(cm, NULL, on_filled_cookies, arg);
}

static void do_cookies_filled(void *arg) { when_ready(do_cookies_filled_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeCookiesFilled(JNIEnv *env, jclass c, jlong profile) {
  (void)profile;
  (void)env; (void)c;
  cookie_filled = 0;
  int fill = ++cookie_fills;
  on_gtk(do_cookies_filled, (void *)(intptr_t)fill);
}

typedef struct CookieQuery {
  pthread_mutex_t mu;
  pthread_cond_t cv;
  int done;
  int abandoned;
  GPtrArray *fields;
} CookieQuery;

static void on_query_cookies(GObject *obj, GAsyncResult *res, gpointer data) {
  CookieQuery *q = (CookieQuery *)data;
  GList *list = webkit_cookie_manager_get_all_cookies_finish(WEBKIT_COOKIE_MANAGER(obj), res, NULL);
  pthread_mutex_lock(&q->mu);
  if (!q->abandoned) {
    for (GList *l = list; l; l = l->next) {
      SoupCookie *ck = (SoupCookie *)l->data;
      const char *name = soup_cookie_get_name(ck);
      const char *val = soup_cookie_get_value(ck);
      const char *dom = soup_cookie_get_domain(ck);
      const char *path = soup_cookie_get_path(ck);
      SoupSameSitePolicy ss = soup_cookie_get_same_site_policy(ck);
      const char *ss_str = ss == SOUP_SAME_SITE_POLICY_LAX ? "lax" : ss == SOUP_SAME_SITE_POLICY_STRICT ? "strict" : "";
      GDateTime *exp = soup_cookie_get_expires(ck);
      char exp_buf[32] = "";
      if (exp) snprintf(exp_buf, sizeof exp_buf, "%lld", (long long)g_date_time_to_unix(exp) * 1000LL);
      g_ptr_array_add(q->fields, strdup(name ? name : ""));
      g_ptr_array_add(q->fields, strdup(val ? val : ""));
      g_ptr_array_add(q->fields, strdup(dom ? dom : ""));
      g_ptr_array_add(q->fields, strdup(path ? path : "/"));
      g_ptr_array_add(q->fields, strdup(soup_cookie_get_secure(ck) ? "1" : ""));
      g_ptr_array_add(q->fields, strdup(soup_cookie_get_http_only(ck) ? "1" : ""));
      g_ptr_array_add(q->fields, strdup(ss_str));
      g_ptr_array_add(q->fields, strdup(exp_buf));
    }
    q->done = 1;
    pthread_cond_signal(&q->cv);
    pthread_mutex_unlock(&q->mu);
  } else {
    pthread_mutex_unlock(&q->mu);
    g_ptr_array_free(q->fields, TRUE);
    pthread_mutex_destroy(&q->mu);
    pthread_cond_destroy(&q->cv);
    free(q);
  }
  if (list) g_list_free_full(list, (GDestroyNotify)soup_cookie_free);
}

static void do_query_cookies_ready(void *arg) {
  WebKitCookieManager *cm = webkit_website_data_manager_get_cookie_manager(data_mgr);
  webkit_cookie_manager_get_all_cookies(cm, NULL, on_query_cookies, arg);
}

static void do_query_cookies(void *arg) { when_ready(do_query_cookies_ready, arg); }

JNIEXPORT jobjectArray JNICALL Java_dev_apksim_webview_Mac_nativeCookies(JNIEnv *env, jclass c, jint ms, jlong profile) {
  (void)profile;
  (void)c;
  if (!cookie_filled) return NULL;
  CookieQuery *q = calloc(1, sizeof(CookieQuery));
  pthread_mutex_init(&q->mu, NULL);
  pthread_cond_init(&q->cv, NULL);
  q->fields = g_ptr_array_new_with_free_func(free);
  on_gtk(do_query_cookies, q);

  struct timespec ts;
  clock_gettime(CLOCK_REALTIME, &ts);
  ts.tv_sec += ms / 1000;
  ts.tv_nsec += (long)(ms % 1000) * 1000000L;
  if (ts.tv_nsec >= 1000000000L) { ts.tv_sec++; ts.tv_nsec -= 1000000000L; }

  pthread_mutex_lock(&q->mu);
  while (!q->done) {
    if (pthread_cond_timedwait(&q->cv, &q->mu, &ts) == ETIMEDOUT) break;
  }
  if (!q->done) {
    q->abandoned = 1;
    pthread_mutex_unlock(&q->mu);
    return NULL;
  }
  pthread_mutex_unlock(&q->mu);

  jclass str_cls = (*env)->FindClass(env, "java/lang/String");
  jobjectArray out = (*env)->NewObjectArray(env, (jsize)q->fields->len, str_cls, NULL);
  for (guint i = 0; out && i < q->fields->len; i++) {
    jstring js = jstr_from_utf8(env, (const char *)g_ptr_array_index(q->fields, i));
    (*env)->SetObjectArrayElement(env, out, (jsize)i, js);
    (*env)->DeleteLocalRef(env, js);
  }
  g_ptr_array_free(q->fields, TRUE);
  pthread_mutex_destroy(&q->mu);
  pthread_cond_destroy(&q->cv);
  free(q);
  return out;
}

// ---------------------------------------------------------------- JNI: Event loop & pixels

JNIEXPORT jobjectArray JNICALL Java_dev_apksim_webview_Mac_nativeNextEvent(JNIEnv *env, jclass c) {
  (void)c;
  pthread_mutex_lock(&queue_mu);
  while (!queue_head) pthread_cond_wait(&queue_cv, &queue_mu);
  Ev *e = queue_head;
  queue_head = e->next;
  if (!queue_head) queue_tail = NULL;
  pthread_mutex_unlock(&queue_mu);

  jlong nums[7] = {e->type, e->view, e->n[0], e->n[1], e->n[2],
                   (jlong)(intptr_t)e->pixels, (jlong)e->pixel_bytes};
  jlongArray jn = (*env)->NewLongArray(env, 7);
  (*env)->SetLongArrayRegion(env, jn, 0, 7, nums);

  jclass str_cls = (*env)->FindClass(env, "java/lang/String");
  jobjectArray js = (*env)->NewObjectArray(env, e->str_count, str_cls, NULL);
  for (int i = 0; i < e->str_count; i++) {
    jstring s = jstr_from_utf8(env, e->strs[i]);
    (*env)->SetObjectArrayElement(env, js, i, s);
    (*env)->DeleteLocalRef(env, s);
  }

  jclass obj_cls = (*env)->FindClass(env, "java/lang/Object");
  jobjectArray out = (*env)->NewObjectArray(env, 3, obj_cls, NULL);
  (*env)->SetObjectArrayElement(env, out, 0, jn);
  (*env)->SetObjectArrayElement(env, out, 1, js);
  if (e->pixels) {
    jobject buf = (*env)->NewDirectByteBuffer(env, e->pixels, (jlong)e->pixel_bytes);
    (*env)->SetObjectArrayElement(env, out, 2, buf);
    (*env)->DeleteLocalRef(env, buf);
  }
  (*env)->DeleteLocalRef(env, jn);
  (*env)->DeleteLocalRef(env, js);
  free_ev(e);
  return out;
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeFree(JNIEnv *env, jclass c, jlong address, jlong length) {
  (void)env; (void)c;
  if (address && length > 0) munmap((void *)(intptr_t)address, (size_t)length);
}

static void do_frame_done(void *arg) {
  SimView *v = view_find((int64_t)(intptr_t)arg);
  if (v) v->frame_out = FALSE;
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeFrameDone(JNIEnv *env, jclass c, jlong ident) {
  (void)env; (void)c;
  on_gtk(do_frame_done, (void *)(intptr_t)ident);
}

// ---------------------------------------------------------------- JNI: View lifecycle

static void apply_agent_dark(SimView *v, const char *ua, gboolean dark) {
  WebKitSettings *s = webkit_web_view_get_settings(v->web);
  if (ua && ua[0]) webkit_settings_set_user_agent(s, ua);
  GtkSettings *gs = gtk_settings_get_default();
  if (gs) g_object_set(gs, "gtk-application-prefer-dark-theme", dark, NULL);
}

static void apply_size(SimView *v) {
  float d = v->density > 0 ? v->density : 1.0f;
  int w = v->open_width > 0 ? v->open_width : (v->width_px > 0 ? v->width_px : 1);
  // For wrap_content / open_height views, keep the layout viewport at 1 CSS px tall (as Chromium and macOS's
  // _setFixedLayoutSize do) so 100vh / height:100% pages never grow in a feedback loop; snapshots use FULL_DOCUMENT
  // unless the document is longer than the view or 16000 device px (view_is_giant): then the viewport is the view, and VISIBLE.
  gboolean giant = view_is_giant(v);
  int h = (v->open_height && !giant) ? (int)ceilf(d) : (v->height_px > 0 ? v->height_px : 1);
  if (w > WINDOW_SIDE) w = WINDOW_SIDE;
  if (h > WINDOW_SIDE) h = WINDOW_SIDE;
  gtk_widget_set_size_request(v->window, w, h);
  gtk_window_resize(GTK_WINDOW(v->window), w, h);
  webkit_web_view_set_zoom_level(v->web, (gdouble)d);
}

typedef struct CreateArg {
  int64_t ident;
  int w, h, open_width;
  gboolean open_height;
  float density;
  char *user_agent;
  gboolean dark;
  int64_t before;
} CreateArg;

static gboolean on_web_keynav_failed(GtkWidget *w, GtkDirectionType dir, gpointer data) {
  (void)w;
  SimView *v = (SimView *)data;
  if (!v || v->destroyed) return FALSE;
  gboolean back = (dir == GTK_DIR_TAB_BACKWARD || dir == GTK_DIR_UP || dir == GTK_DIR_LEFT);
  emit0(EV_TAKE_FOCUS, v->ident, back ? 1 : 0, 0, 0);
  return TRUE;
}

static gboolean on_window_key_press(GtkWidget *w, GdkEventKey *ev, gpointer data) {
  (void)w; (void)ev;
  SimView *v = (SimView *)data;
  if (v && !v->destroyed) v->key_unhandled = TRUE;
  return FALSE;
}

static gboolean on_authenticate(WebKitWebView *wv, WebKitAuthenticationRequest *req, gpointer data) {
  (void)wv; (void)data;
  // Proceed without credentials so WebKit renders the server's 401 page (matching webview.m).
  webkit_authentication_request_authenticate(req, NULL);
  return TRUE;
}

static gboolean on_run_file_chooser(WebKitWebView *wv, WebKitFileChooserRequest *req, gpointer data) {
  (void)wv; (void)data;
  // Never open a native GTK file-chooser modal dialog on Xvfb (which would swallow subsequent XTest clicks).
  webkit_file_chooser_request_cancel(req);
  return TRUE;
}

static gboolean on_run_color_chooser(WebKitWebView *wv, WebKitColorChooserRequest *req, gpointer data) {
  (void)wv; (void)data;
  webkit_color_chooser_request_cancel(req);
  return TRUE;
}

static gboolean on_context_menu(WebKitWebView *wv, WebKitContextMenu *menu, GdkEvent *ev,
                                WebKitHitTestResult *hit, gpointer data) {
  (void)wv; (void)menu; (void)ev; (void)hit; (void)data;
  return TRUE;  // suppress native GTK context menu popups
}

static void disable_webview_features(WebKitSettings *s) {
  static const char *const OFF[] = {
      "InputTypeDate", "InputTypeTime", "InputTypeDateTimeLocal",
      "InputTypeColor", "InputTypeColorEnhancements", "DataListElement",
      "LinkDNSPrefetch", "LinkPreconnect", "LinkPreconnectEarlyHints",
      "LinkPrefetch", "SpeculationRulesPrefetch",
      "Notifications", "NotificationEvent", "WebShare", "WebShareFileAPI",
      "SharedWorker", NULL
  };
  WebKitFeatureList *list = webkit_settings_get_all_features();
  if (!list) return;
  gsize n = webkit_feature_list_get_length(list);
  for (gsize i = 0; i < n; i++) {
    WebKitFeature *f = webkit_feature_list_get(list, i);
    const char *id = f ? webkit_feature_get_identifier(f) : NULL;
    if (!id) continue;
    for (int j = 0; OFF[j]; j++) {
      if (strcmp(id, OFF[j]) == 0) {
        webkit_settings_set_feature_enabled(s, f, FALSE);
        break;
      }
    }
  }
  webkit_feature_list_unref(list);
}

static gboolean on_web_button_release(GtkWidget *w, GdkEventButton *ev, gpointer data);

static void do_create_ready(void *arg) {
  CreateArg *a = (CreateArg *)arg;
  SimView *v = calloc(1, sizeof(SimView));
  v->ident = a->ident;
  v->width_px = a->w > 0 ? a->w : 1;
  v->height_px = a->h > 0 ? a->h : 1;
  v->open_width = a->open_width;
  v->open_height = a->open_height;
  v->density = a->density > 0 ? a->density : 1.0f;
  v->room = v->next_room = TRUE;  // (SimWebView.make)
  v->java_script = TRUE;
  v->decisions = g_hash_table_new_full(g_int64_hash, g_int64_equal, free, free_decision_item);
  v->forms = g_hash_table_new_full(g_int64_hash, g_int64_equal, free, NULL);
  v->cleared_items = g_hash_table_new_full(g_int64_hash, g_int64_equal, free, NULL);

  v->ucm = webkit_user_content_manager_new();

  WebKitUserStyleSheet *bars = webkit_user_style_sheet_new(
      "::-webkit-scrollbar{width:0;height:0}", WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES,
      WEBKIT_USER_STYLE_LEVEL_USER, NULL, NULL);
  webkit_user_content_manager_add_style_sheet(v->ucm, bars);
  webkit_user_style_sheet_unref(bars);

  apply_net_filter_to_view(v);

  v->web = WEBKIT_WEB_VIEW(g_object_new(WEBKIT_TYPE_WEB_VIEW,
      "web-context", web_ctx,
      "user-content-manager", v->ucm,
      NULL));

  WebKitSettings *s = webkit_web_view_get_settings(v->web);
  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  webkit_settings_set_enable_dns_prefetching(s, FALSE);
  G_GNUC_END_IGNORE_DEPRECATIONS
  webkit_settings_set_enable_webrtc(s, FALSE);
  webkit_settings_set_javascript_can_open_windows_automatically(s, TRUE);
  webkit_settings_set_allow_universal_access_from_file_urls(s, TRUE);
  webkit_settings_set_allow_file_access_from_file_urls(s, TRUE);
  webkit_settings_set_allow_top_navigation_to_data_urls(s, TRUE);
  webkit_settings_set_media_playback_requires_user_gesture(s, TRUE);
  webkit_settings_set_enable_smooth_scrolling(s, FALSE);
  webkit_settings_set_enable_page_cache(s, FALSE);  // a page left is gone, as on a Mac and a device: going back loads it again
  webkit_settings_set_default_charset(s, "utf-8");
  disable_webview_features(s);
  webkit_web_view_set_is_muted(v->web, TRUE);

  apply_agent_dark(v, a->user_agent, a->dark);

  g_signal_connect(v->web, "notify::estimated-load-progress", G_CALLBACK(on_progress_notify), v);
  g_signal_connect(v->web, "notify::title", G_CALLBACK(on_title_notify), v);
  g_signal_connect(v->web, "notify::uri", G_CALLBACK(on_uri_notify), v);
  g_signal_connect(v->web, "user-message-received", G_CALLBACK(on_user_message_received), v);
  g_signal_connect(v->web, "load-changed", G_CALLBACK(on_load_changed), v);
  g_signal_connect(v->web, "load-failed", G_CALLBACK(on_load_failed), v);
  g_signal_connect(v->web, "web-process-terminated", G_CALLBACK(on_web_process_terminated), v);
  g_signal_connect(v->web, "decide-policy", G_CALLBACK(on_decide_policy), v);
  g_signal_connect(v->web, "create", G_CALLBACK(on_create_window), v);
  g_signal_connect(v->web, "script-dialog", G_CALLBACK(on_script_dialog), v);
  g_signal_connect(v->web, "resource-load-started", G_CALLBACK(on_resource_load_started), v);
  g_signal_connect(v->web, "authenticate", G_CALLBACK(on_authenticate), v);
  g_signal_connect(v->web, "run-file-chooser", G_CALLBACK(on_run_file_chooser), v);
  g_signal_connect(v->web, "run-color-chooser", G_CALLBACK(on_run_color_chooser), v);
  g_signal_connect(v->web, "context-menu", G_CALLBACK(on_context_menu), v);
  g_signal_connect(v->web, "keynav-failed", G_CALLBACK(on_web_keynav_failed), v);
  g_signal_connect_after(v->web, "button-release-event", G_CALLBACK(on_web_button_release), v);
  g_signal_connect(webkit_web_view_get_back_forward_list(v->web), "changed", G_CALLBACK(on_bfl_changed), v);

  v->window = gtk_window_new(GTK_WINDOW_POPUP);
  g_signal_connect_after(v->window, "key-press-event", G_CALLBACK(on_window_key_press), v);
  gtk_window_move(GTK_WINDOW(v->window), 0, 0);
  gtk_container_add(GTK_CONTAINER(v->window), GTK_WIDGET(v->web));
  apply_size(v);
  gtk_widget_show_all(v->window);

  int64_t *kp = malloc(sizeof(int64_t));
  *kp = v->ident;
  g_hash_table_insert(views, kp, v);

  free(a->user_agent);
  free(a);
}

static void do_create(void *arg) { when_ready(do_create_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeCreate(
    JNIEnv *env, jclass c, jlong ident, jint w, jint h, jint openWidth, jboolean openHeight,
    jfloat density, jstring juserAgent, jboolean dark, jobjectArray jhandled, jlong before, jlong profile) {
  (void)profile;
  (void)c; (void)jhandled;
  CreateArg *a = calloc(1, sizeof(CreateArg));
  a->ident = (int64_t)ident;
  a->w = (int)w;
  a->h = (int)h;
  a->open_width = (int)openWidth;
  a->open_height = openHeight ? TRUE : FALSE;
  a->density = density;
  a->user_agent = jstr_dup(env, juserAgent);
  a->dark = dark ? TRUE : FALSE;
  a->before = (int64_t)before;
  on_gtk(do_create, a);
}

static void do_destroy_ready(void *arg) {
  int64_t ident = (int64_t)(intptr_t)arg;
  SimView *v = view_find(ident);
  if (!v || v->destroyed) return;
  v->destroyed = TRUE;
  g_hash_table_remove(views, &ident);

  // Close what this view's page still waits for: a @JavascriptInterface call, or a dialog.
  GHashTableIter it;
  gpointer k, val;
  g_hash_table_iter_init(&it, bridge_calls);
  while (g_hash_table_iter_next(&it, &k, &val)) {
    BridgeCall *bc = (BridgeCall *)val;
    if (bc->view_id == ident) {
      answer_dialog(bc, NULL);
      g_hash_table_iter_remove(&it);
    }
  }

  // Ignore any pending policy decisions.
  g_hash_table_iter_init(&it, v->decisions);
  while (g_hash_table_iter_next(&it, &k, &val)) {
    DecisionItem *di = (DecisionItem *)val;
    if (di->decision) webkit_policy_decision_ignore(di->decision);
  }
  g_hash_table_destroy(v->decisions);

  g_hash_table_iter_init(&it, v->forms);
  while (g_hash_table_iter_next(&it, &k, &val)) {
    PostForm *pf = (PostForm *)val;
    free(pf->url);
    free(pf->body);
    free(pf);
  }
  g_hash_table_destroy(v->forms);

  while (v->in_head) {
    InputItem *ii = v->in_head;
    v->in_head = ii->next;
    if (ii->cleanup) ii->cleanup(ii);
    free(ii);
  }

  if (v->held_fn && v->held_free) v->held_free(v->held_arg);
  v->held_fn = NULL; v->held_arg = NULL; v->held_free = NULL;
  write_page_file(v, "mark", NULL);
  write_page_file(v, "file", NULL);
  g_signal_handlers_disconnect_by_data(v->web, v);
  g_signal_handlers_disconnect_by_data(webkit_web_view_get_back_forward_list(v->web), v);
  g_signal_handlers_disconnect_by_data(v->ucm, v);
  g_signal_handlers_disconnect_by_data(v->window, v);
  webkit_web_view_stop_loading(v->web);
  gtk_widget_destroy(v->window);
  if (v->net_filter) webkit_user_content_filter_unref(v->net_filter);
  if (v->mark_filter) webkit_user_content_filter_unref(v->mark_filter);
  g_object_unref(v->ucm);
  g_free(v->mark_id);
  free_pending_tap(v);
  if (v->cleared_items) g_hash_table_destroy(v->cleared_items);
  free(v->mark_val);
  free(v->bridge_js);
  free(v->app_headers_host);
  free(v->again_url);
  free(v->no_content_url);
  free(v->loading_uri);
  free(v->unsaid_url);
  free(v->address);
  free(v->there_url);
  free(v->download_url);
  free(v->download_disp);
  free(v->download_mime);
  free(v);
}

static void do_destroy(void *arg) { when_ready(do_destroy_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeDestroy(JNIEnv *env, jclass c, jlong ident) {
  (void)env; (void)c;
  on_gtk(do_destroy, (void *)(intptr_t)ident);
}

typedef struct ResizeArg {
  int64_t ident;
  int w, h, open_width;
  gboolean open_height;
  float density;
} ResizeArg;

static void do_resize_ready(void *arg) {
  ResizeArg *a = (ResizeArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    // The page's own size comes back as the view's: its width in a view of open width, its height a pixel or two off by rounding.
    gboolean wider = a->open_width > 0 ? v->open_width != a->open_width : v->open_width > 0 || v->width_px != MAX(a->w, 1);
    gboolean was_giant = view_is_giant(v);
    if (wider || abs(v->height_px - MAX(a->h, 1)) > ceilf(v->density)) v->leaving = v->stays_giant = FALSE;
    // At another width it may be another page (@media), whatever its height was due to.
    gboolean more_room = was_giant && (wider || (v->by_view && a->h - v->height_px > ceilf(v->density)));
    if (wider) v->left = 0;
    v->room = v->next_room;
    v->width_px = a->w > 0 ? a->w : 1;
    v->height_px = a->h > 0 ? a->h : 1;
    v->open_width = a->open_width;
    gboolean opened = a->open_height && !v->open_height;
    v->open_height = a->open_height;
    if (a->density > 0) v->density = a->density;
    if (opened || more_room) {  // as for a page's first measurement: what is known is its height at the view's
      v->leaving = v->stays_giant = v->by_view = FALSE;
      v->content_w = v->content_h = 0;
      v->remeasure = TRUE;
    }
    apply_size(v);
    if (view_is_giant(v)) v->remeasure = FALSE;
    else if (was_giant) v->remeasure = TRUE;
    v->force_frame = TRUE;
    view_measure(v);
    view_changed(v);
  }
  free(a);
}

static void do_resize(void *arg) { when_ready(do_resize_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeResize(
    JNIEnv *env, jclass c, jlong ident, jint w, jint h, jint openWidth, jboolean openHeight, jfloat density) {
  (void)env; (void)c;
  ResizeArg *a = calloc(1, sizeof(ResizeArg));
  a->ident = (int64_t)ident;
  a->w = (int)w; a->h = (int)h;
  a->open_width = (int)openWidth;
  a->open_height = openHeight ? TRUE : FALSE;
  a->density = density;
  on_gtk(do_resize, a);
}

typedef struct BoolArg {
  int64_t ident;
  gboolean val;
} BoolArg;

static void do_room_ready(void *arg) {
  BoolArg *a = (BoolArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) v->next_room = a->val;
  free(a);
}

static void do_room(void *arg) { when_ready(do_room_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeRoom(JNIEnv *env, jclass c, jlong ident, jboolean enough) {
  (void)env; (void)c;
  BoolArg *a = calloc(1, sizeof(BoolArg));
  a->ident = (int64_t)ident;
  a->val = enough ? TRUE : FALSE;
  on_gtk(do_room, a);
}

static void do_shown_ready(void *arg) {
  BoolArg *a = (BoolArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    v->shown = a->val;
    v->force_frame = TRUE;
    view_changed(v);
  }
  free(a);
}

static void do_shown(void *arg) { when_ready(do_shown_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeShown(JNIEnv *env, jclass c, jlong ident, jboolean shown) {
  (void)env; (void)c;
  BoolArg *a = malloc(sizeof(BoolArg));
  a->ident = (int64_t)ident; a->val = shown ? TRUE : FALSE;
  on_gtk(do_shown, a);
}

static void do_transparent_ready(void *arg) {
  BoolArg *a = (BoolArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    GdkRGBA bg = a->val ? (GdkRGBA){0, 0, 0, 0} : (GdkRGBA){1, 1, 1, 1};
    webkit_web_view_set_background_color(v->web, &bg);
    view_changed(v);
  }
  free(a);
}

static void do_transparent(void *arg) { when_ready(do_transparent_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeTransparent(JNIEnv *env, jclass c, jlong ident, jboolean transparent) {
  (void)env; (void)c;
  BoolArg *a = malloc(sizeof(BoolArg));
  a->ident = (int64_t)ident; a->val = transparent ? TRUE : FALSE;
  on_gtk(do_transparent, a);
}

// ---------------------------------------------------------------- JNI: Load, Post, Stop, Decide

static void install_user_scripts(SimView *v, const char *bridge_js, const char *place_js) {
  webkit_user_content_manager_remove_all_scripts(v->ucm);
  if (place_js && place_js[0]) {
    WebKitUserScript *s = webkit_user_script_new(place_js, WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
                                                 WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, NULL, NULL);
    webkit_user_content_manager_add_script(v->ucm, s);
    webkit_user_script_unref(s);
  }
  if (page_script && page_script[0]) {
    WebKitUserScript *s = webkit_user_script_new(page_script, WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES,
                                                 WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, NULL, NULL);
    webkit_user_content_manager_add_script(v->ucm, s);
    webkit_user_script_unref(s);
  }
  if (bridge_js && bridge_js[0]) {
    WebKitUserScript *s = webkit_user_script_new(bridge_js, WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES,
                                                 WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, NULL, NULL);
    webkit_user_content_manager_add_script(v->ucm, s);
    webkit_user_script_unref(s);
  }
}

static char *encode_data_url(const char *url) {
  if (!url) return strdup("");
  if (starts_ci(url, "data:")) {
    GString *out = g_string_sized_new(strlen(url) + 16);
    for (const char *p = url; *p; p++) {
      if (*p == '<') g_string_append(out, "%3C");
      else if (*p == '>') g_string_append(out, "%3E");
      else if (*p == '"') g_string_append(out, "%22");
      else if (*p == ' ') g_string_append(out, "%20");
      else g_string_append_c(out, *p);
    }
    char *res = strdup(out->str);
    g_string_free(out, TRUE);
    return res;
  }
  if (!is_web_url(url)) return strdup(url);
  // Normalize non-ASCII hostnames to punycode and percent-encode non-ASCII UTF-8 bytes in path/query
  // so libsoup/WebKitGTK does not treat UTF-8 bytes as Latin-1 and double-encode them.
  const char *sep = strstr(url, "://");
  if (!sep) return strdup(url);
  const char *host_start = sep + 3;
  const char *host_end = host_start;
  while (*host_end && *host_end != '/' && *host_end != ':' && *host_end != '?' && *host_end != '#') host_end++;
  GString *out = g_string_sized_new(strlen(url) + 32);
  g_string_append_len(out, url, (gssize)(host_start - url));
  char *raw_host = g_strndup(host_start, (gsize)(host_end - host_start));
  gboolean host_non_ascii = FALSE;
  for (const unsigned char *p = (const unsigned char *)raw_host; *p; p++) if (*p >= 0x80) { host_non_ascii = TRUE; break; }
  if (host_non_ascii) {
    char *ascii = g_hostname_to_ascii(raw_host);
    g_string_append(out, ascii ? ascii : raw_host);
    g_free(ascii);
  } else {
    g_string_append(out, raw_host);
  }
  g_free(raw_host);
  for (const unsigned char *p = (const unsigned char *)host_end; *p; p++) {
    if (*p >= 0x80) g_string_append_printf(out, "%%%02X", *p);
    else g_string_append_c(out, (char)*p);
  }
  char *res = strdup(out->str);
  g_string_free(out, TRUE);
  return res;
}

static char *js_escape_string(const char *s) {
  GString *out = g_string_new("'");
  for (const char *p = s; p && *p; p++) {
    if (*p == '\\' || *p == '\'') g_string_append_c(out, '\\');
    if (*p == '\n') g_string_append(out, "\\n");
    else if (*p == '\r') g_string_append(out, "\\r");
    else g_string_append_c(out, *p);
  }
  g_string_append_c(out, '\'');
  char *res = strdup(out->str);
  g_string_free(out, TRUE);
  return res;
}

static void view_load_file_main_ex(SimView *v, const char *url, int64_t token, gboolean of_app, int64_t dec_of) {
  v->load_token = token;
  v->is_app_load = of_app;
  v->app_undecided = of_app;
  v->cur_decision_of = dec_of;
  v->from_text = FALSE;
  v->starting = TRUE;
  v->begun = TRUE;
  v->load_active = TRUE;
  v->committed = FALSE;
  free(v->address);
  v->address = strdup(url);
  PageTask *t = calloc(1, sizeof(PageTask));
  t->view_id = v->ident;
  t->req = NULL;
  t->main_file = TRUE;
  t->url = strdup(url);
  t->buf = g_byte_array_new();
  t->status = 200;
  int64_t key = begin_task(t);
  emit1(EV_STARTED, v->ident, of_app ? 0 : dec_of, token, 0, url);
  emit2(EV_TASK, v->ident, key, 1, 0, url, "");
}

static void view_load_file_main(SimView *v, const char *url, int64_t token) {
  view_load_file_main_ex(v, url, token, TRUE, 0);
}

typedef struct LoadArg {
  int64_t ident;
  int64_t token;
  uint8_t *data;
  size_t data_len;
  char *mime;
  char *base;
  char *user_agent;
  char *script;
  gboolean java_script;
  gboolean dark;
  int64_t form;
  int64_t item;
  gboolean anew;
  char **headers;
  int headers_count;
  char *encoding;
} LoadArg;

static void free_load_arg(LoadArg *a) {
  free(a->data); free(a->mime); free(a->base); free(a->user_agent);
  free(a->script); free(a->encoding);
  free_str_array(a->headers, a->headers_count);
  free(a);
}

static void run_load_now(void *arg) {
  LoadArg *a = (LoadArg *)arg;
  SimView *v = view_find(a->ident);
  if (!v || v->destroyed) { free_load_arg(a); return; }

  v->java_script = a->java_script;
  WebKitSettings *s = webkit_web_view_get_settings(v->web);
  // Disable only page <script> markup when javaScriptEnabled==false so PageScripts.PAGE/WATCH still drive input.
  webkit_settings_set_enable_javascript(s, TRUE);
  webkit_settings_set_enable_javascript_markup(s, a->java_script);
  webkit_settings_set_default_charset(s, (a->encoding && a->encoding[0]) ? a->encoding : "utf-8");
  apply_agent_dark(v, a->user_agent, a->dark);

  WebKitBackForwardList *bfl = webkit_web_view_get_back_forward_list(v->web);
  WebKitBackForwardListItem *cur_item = webkit_back_forward_list_get_current_item(bfl);
  WebKitBackForwardListItem *to = find_item(v, a->item);
  if (v->there_from_text && to != cur_item) {
    to = NULL;
  }

  free(v->bridge_js);
  v->bridge_js = a->script ? strdup(a->script) : NULL;
  v->load_token = a->token;
  v->is_app_load = TRUE;
  v->app_undecided = TRUE;
  v->cur_decision_of = 0;
  v->from_text = (a->base != NULL);
  v->place_active = FALSE;
  free(v->unsaid_url); v->unsaid_url = NULL;
  v->load_seq++;
  v->active_seq = v->load_seq;
  if (v->mark_val) write_page_file(v, "mark", v->mark_val);

  if (to && to == cur_item && a->data) {
    // Going back/forward to an item WebKit already considers current (e.g. after a text or failed load):
    // load the address directly from a->data rather than reloading the text/stale page.
    to = NULL;
  }

  if (to) {
    v->starting = TRUE;
    v->begun = FALSE;
    uint64_t to_gen = get_item_doc_gen(to);
    v->to_item_move = (to != cur_item && to_gen != 0 && to_gen == v->doc_gen);
    install_user_scripts(v, a->script, NULL);
    const char *u = webkit_back_forward_list_item_get_uri(to);
    free(v->address); v->address = strdup(u ? u : "");
    if (to == cur_item) {
      webkit_web_view_reload(v->web);
    } else {
      webkit_web_view_go_to_back_forward_list_item(v->web, to);
    }
  } else if (!a->data) {
    v->to_item_move = FALSE;
    install_user_scripts(v, a->script, NULL);
    if (v->there_url && starts_ci(v->there_url, "file://")) {
      view_load_file_main(v, v->there_url, a->token);
    } else {
      v->starting = TRUE;
      v->begun = FALSE;
      webkit_web_view_reload(v->web);
    }
  } else if (a->base) {
    if (starts_ci(a->base, "javascript:")) {
      emit1(EV_STARTED, v->ident, 0, a->token, 0, a->base);
      emit3(EV_ERROR, v->ident, -1, 0, 1, a->base, "NSURLErrorDomain", "Unsupported base URL");
      v->app_undecided = FALSE;
      free_load_arg(a);
      return;
    }
    v->starting = TRUE;
    v->begun = FALSE;
    free(v->address); v->address = strdup(a->base);
    const char *hash = strchr(a->base, '#');
    char *base_no_hash = hash ? strndup(a->base, (size_t)(hash - a->base)) : strdup(a->base);
    char *place_js = NULL;
    if (hash) {
      char *esc = js_escape_string(hash);
      place_js = g_strdup_printf("try{history.replaceState(null,'',%s)}catch(e){}", esc);
      free(esc);
      v->place_active = TRUE;
    }
    install_user_scripts(v, a->script, place_js);
    g_free(place_js);
    if (starts_ci(base_no_hash, "file://")) write_page_file(v, "file", base_no_hash);
    GBytes *gb = g_bytes_new(a->data, a->data_len);
    const char *raw_mime = (a->mime && a->mime[0]) ? a->mime : "text/html";
    const char *semi = strchr(raw_mime, ';');
    char *mime = semi ? strndup(raw_mime, (size_t)(semi - raw_mime)) : strdup(raw_mime);
    webkit_web_view_load_bytes(v->web, gb, mime, "UTF-8", base_no_hash);
    free(mime);
    free(base_no_hash);
    g_bytes_unref(gb);
  } else {
    char *raw_url = strndup((const char *)a->data, a->data_len);
    char *url = encode_data_url(raw_url);
    free(raw_url);
    free(v->address); v->address = strdup(url);

    // Same-document #fragment move when URL differs from v->there_url only behind '#' (and not a text page or anew).
    if (!a->form && !a->anew && !v->there_from_text && v->there_url && strcmp(url, v->there_url) != 0 && strchr(url, '#')) {
      char *a_base = without_fragment(url);
      char *b_base = without_fragment(v->there_url);
      gboolean same = strcmp(a_base, b_base) == 0;
      free(a_base); free(b_base);
      if (same) {
        const char *hash = strchr(url, '#');
        char *esc = js_escape_string(hash);
        char *js = g_strdup_printf("location.hash=%s;''", esc);
        free(esc);
        WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", "", js, FALSE));
        webkit_web_view_send_message_to_page(v->web, msg, NULL, NULL, NULL);
        g_free(js);
        free(v->there_url); v->there_url = strdup(url);
        v->app_undecided = FALSE;
        emit1(EV_PLACE, v->ident, a->token, 0, current_item_code(v), url);
        v->force_frame = TRUE;
        view_changed(v);
        free(url);
        free_load_arg(a);
        return;
      }
    }

    // Loading a #fragment URL when the current document is a text page or a failed page (anew) must
    // load a fresh document (without the fragment) and apply the fragment via history.replaceState.
    if (!a->form && (v->there_from_text || a->anew) && v->there_url && strchr(url, '#')) {
      char *a_base = without_fragment(url);
      char *b_base = without_fragment(v->there_url);
      gboolean same = urls_same_ignoring_slash(a_base, b_base);
      free(b_base);
      if (same) {
        v->starting = TRUE;
        v->begun = FALSE;
        const char *hash = strchr(url, '#');
        char *esc = js_escape_string(hash);
        char *place_js = g_strdup_printf("try{history.replaceState(null,'',%s)}catch(e){}", esc);
        free(esc);
        v->place_active = TRUE;
        install_user_scripts(v, a->script, place_js);
        g_free(place_js);
        if (starts_ci(a_base, "about:blank")) {
          static const char EMPTY_DOC[] = "<!doctype html><html><body></body></html>";
          GBytes *gb = g_bytes_new(EMPTY_DOC, sizeof(EMPTY_DOC) - 1);
          webkit_web_view_load_bytes(v->web, gb, "text/html", "UTF-8", "about:blank");
          g_bytes_unref(gb);
        } else {
          WebKitURIRequest *req = webkit_uri_request_new(a_base);
          webkit_web_view_load_request(v->web, req);
          g_object_unref(req);
        }
        free(a_base);
        free(url);
        view_changed(v);
        free_load_arg(a);
        return;
      }
      free(a_base);
    }

    // Validate web URLs: an all-digit host > UINT32_MAX (e.g. https://999999999999/) is an invalid URL.
    if (is_web_url(url)) {
      char *h = host_of(url);
      gboolean all_digits = h[0] != '\0';
      for (const char *p = h; *p; p++) if (*p < '0' || *p > '9') { all_digits = FALSE; break; }
      if (all_digits) {
        errno = 0;
        unsigned long long num = strtoull(h, NULL, 10);
        if (errno == ERANGE || num > 0xFFFFFFFFULL) {
          free(h);
          emit1(EV_STARTED, v->ident, 0, a->token, 0, url);
          emit3(EV_ERROR, v->ident, -1000, 0, 1, url, "NSURLErrorDomain", "Bad URL");
          free(url);
          free_load_arg(a);
          return;
        }
      }
      free(h);
    }

    install_user_scripts(v, a->script, NULL);
    if (starts_ci(url, "file://")) {
      view_load_file_main(v, url, a->token);
    } else if (a->form) {
      PostForm *pf = g_hash_table_lookup(v->forms, &a->form);
      if (pf) {
        v->starting = TRUE;
        v->begun = FALSE;
        WebKitURIRequest *req = webkit_uri_request_new(pf->url);
        SoupMessageHeaders *h = webkit_uri_request_get_http_headers(req);
        if (h && proxy_pass) {
          char *fid = g_strdup_printf("%s:%" G_GINT64_FORMAT, proxy_pass, (gint64)a->form);
          soup_message_headers_replace(h, "X-Apksim-Post", fid);
          soup_message_headers_replace(h, "Cache-Control", "no-cache");
          g_free(fid);
        }
        webkit_web_view_load_request(v->web, req);
        g_object_unref(req);
      } else {
        emit3(EV_ERROR, v->ident, -1000, 0, 1, url, "NSURLErrorDomain", "Bad URL");
      }
    } else if (url[0] && strchr(url, ':')) {
      v->starting = TRUE;
      v->begun = FALSE;
      free(v->app_headers_host);
      v->app_headers_host = NULL;
      WebKitURIRequest *req = webkit_uri_request_new(url);
      if (is_web_url(url) && a->headers_count >= 2) {
        v->app_headers_host = host_of(url);
        SoupMessageHeaders *h = webkit_uri_request_get_http_headers(req);
        if (h) {
          for (int i = 0; i + 1 < a->headers_count; i += 2) {
            soup_message_headers_replace(h, a->headers[i], a->headers[i + 1]);
          }
        }
      }
      webkit_web_view_load_request(v->web, req);
      g_object_unref(req);
    } else {
      emit3(EV_ERROR, v->ident, -1000, 0, 1, url, "NSURLErrorDomain", "Bad URL");
    }
    free(url);
  }
  view_changed(v);
  free_load_arg(a);
}

static void free_load_arg_cb(void *arg) { free_load_arg((LoadArg *)arg); }

static void do_load_ready(void *arg) {
  LoadArg *a = (LoadArg *)arg;
  SimView *v = view_find(a->ident);
  if (!v || v->destroyed) { free_load_arg(a); return; }
  view_load_queue(v, run_load_now, a, free_load_arg_cb);
}

static void do_load(void *arg) { when_ready(do_load_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeLoad(
    JNIEnv *env, jclass c, jlong ident, jlong token, jbyteArray jdata, jstring jmime,
    jstring jbase, jstring juserAgent, jstring jscript, jboolean javaScript, jboolean dark,
    jlong form, jlong item, jboolean anew, jobjectArray jheaders, jstring jencoding) {
  (void)c;
  LoadArg *a = calloc(1, sizeof(LoadArg));
  a->ident = (int64_t)ident;
  a->token = (int64_t)token;
  if (jdata) {
    jsize len = (*env)->GetArrayLength(env, jdata);
    a->data_len = (size_t)len;
    a->data = malloc(a->data_len + 1);
    if (len > 0) (*env)->GetByteArrayRegion(env, jdata, 0, len, (jbyte *)a->data);
    a->data[a->data_len] = 0;
  }
  a->mime = jstr_dup(env, jmime);
  a->base = jstr_dup(env, jbase);
  a->user_agent = jstr_dup(env, juserAgent);
  a->script = jstr_dup(env, jscript);
  a->java_script = javaScript ? TRUE : FALSE;
  a->dark = dark ? TRUE : FALSE;
  a->form = (int64_t)form;
  a->item = (int64_t)item;
  a->anew = anew ? TRUE : FALSE;
  a->headers = jstr_array_dup(env, jheaders, &a->headers_count);
  a->encoding = jstr_dup(env, jencoding);
  on_gtk(do_load, a);
}

typedef struct PostArg {
  int64_t ident;
  int64_t form;
  char *url;
  uint8_t *body;
  size_t body_len;
} PostArg;

static void do_post_ready(void *arg) {
  PostArg *a = (PostArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    PostForm *pf = calloc(1, sizeof(PostForm));
    pf->url = a->url; a->url = NULL;
    pf->body = a->body; a->body = NULL;
    pf->body_len = a->body_len;
    int64_t *kp = malloc(sizeof(int64_t));
    *kp = a->form;
    g_hash_table_insert(v->forms, kp, pf);
  }
  free(a->url); free(a->body); free(a);
}

static void do_post(void *arg) { when_ready(do_post_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativePost(
    JNIEnv *env, jclass c, jlong ident, jlong form, jbyteArray jurl, jbyteArray jbody) {
  (void)c;
  PostArg *a = calloc(1, sizeof(PostArg));
  a->ident = (int64_t)ident;
  a->form = (int64_t)form;
  if (jurl) {
    jsize n = (*env)->GetArrayLength(env, jurl);
    a->url = malloc((size_t)n + 1);
    (*env)->GetByteArrayRegion(env, jurl, 0, n, (jbyte *)a->url);
    a->url[n] = 0;
  }
  if (jbody) {
    jsize n = (*env)->GetArrayLength(env, jbody);
    a->body_len = (size_t)n;
    a->body = malloc((size_t)n + 1);
    if (n > 0) (*env)->GetByteArrayRegion(env, jbody, 0, n, (jbyte *)a->body);
    a->body[n] = 0;
  }
  on_gtk(do_post, a);
}

static void do_clear_history_ready(void *arg) {
  SimView *v = view_find((int64_t)(intptr_t)arg);
  if (!v || v->destroyed || !v->cleared_items) return;
  WebKitBackForwardList *bfl = webkit_web_view_get_back_forward_list(v->web);
  GList *back = webkit_back_forward_list_get_back_list(bfl);
  for (GList *l = back; l; l = l->next) {
    int64_t id = item_number((WebKitBackForwardListItem *)l->data);
    if (id && !g_hash_table_contains(v->cleared_items, &id)) {
      int64_t *kp = malloc(sizeof(int64_t));
      *kp = id;
      g_hash_table_insert(v->cleared_items, kp, kp);
    }
  }
  g_list_free(back);
  GList *fwd = webkit_back_forward_list_get_forward_list(bfl);
  for (GList *l = fwd; l; l = l->next) {
    int64_t id = item_number((WebKitBackForwardListItem *)l->data);
    if (id && !g_hash_table_contains(v->cleared_items, &id)) {
      int64_t *kp = malloc(sizeof(int64_t));
      *kp = id;
      g_hash_table_insert(v->cleared_items, kp, kp);
    }
  }
  g_list_free(fwd);
}

static void do_clear_history(void *arg) { when_ready(do_clear_history_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeClearHistory(JNIEnv *env, jclass c, jlong ident) {
  (void)env; (void)c;
  on_gtk(do_clear_history, (void *)(intptr_t)ident);
}

typedef struct StopArg {
  int64_t ident;
  int64_t token;
  gboolean say;
} StopArg;

static void stop_facts_cb(SimView *v, const char *title, int64_t cw, int64_t ch, void *arg) {
  (void)arg;
  if (v->destroyed) return;
  emit1(EV_STATE, v->ident, 0, 0, 0, title);
  kept_size(v, &cw, &ch);
  emit0(EV_SIZE, v->ident, cw, ch, 0);
}

static void run_stop_now(void *arg) {
  StopArg *a = (StopArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    v->load_seq++;
    if (v->place_active) {
      v->place_active = FALSE;
      install_user_scripts(v, v->bridge_js, NULL);
    }
    if (a->say && v->unsaid_url) {
      emit1(EV_STARTED, v->ident, v->unsaid_of, a->token, 0, v->unsaid_url);
      emit1(EV_COMMITTED, v->ident, v->unsaid_app ? 1 : 0, 0, current_item_code(v), v->unsaid_url);
    }
    free(v->unsaid_url); v->unsaid_url = NULL;
    emit1(EV_STOPPED, v->ident, a->token, 0, 0, v->there_url ? v->there_url : "");
    webkit_web_view_stop_loading(v->web);
    view_facts(v, stop_facts_cb, NULL);
    v->force_frame = TRUE;
    view_changed(v);
  }
  free(a);
}

static void do_stop_ready(void *arg) {
  StopArg *a = (StopArg *)arg;
  SimView *v = view_find(a->ident);
  if (!v || v->destroyed) { free(a); return; }
  view_load_queue(v, run_stop_now, a, free);
}

static void do_stop(void *arg) { when_ready(do_stop_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeStop(JNIEnv *env, jclass c, jlong ident, jlong token, jboolean say) {
  (void)env; (void)c;
  StopArg *a = malloc(sizeof(StopArg));
  a->ident = (int64_t)ident; a->token = (int64_t)token; a->say = say ? TRUE : FALSE;
  on_gtk(do_stop, a);
}

typedef struct DecideArg {
  int64_t ident;
  int64_t decision;
  gboolean allow;
} DecideArg;

typedef struct ExpectCtx {
  int64_t view_id;
  int64_t dec_id;
  char *url;
} ExpectCtx;

static gboolean expect_start_cb(gpointer data) {
  ExpectCtx *e = (ExpectCtx *)data;
  SimView *v = view_find(e->view_id);
  if (v && !v->destroyed && !v->load_active && v->cur_decision_of == e->dec_id && !v->is_app_load) {
    v->cur_decision_of = 0;
    emit3(EV_ERROR, v->ident, -999, e->dec_id, 1, e->url, "NSURLErrorDomain", "Cancelled");
    v->force_frame = TRUE;
    view_changed(v);
  }
  free(e->url);
  free(e);
  return G_SOURCE_REMOVE;
}

static void do_decide_ready(void *arg) {
  DecideArg *a = (DecideArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    DecisionItem *di = g_hash_table_lookup(v->decisions, &a->decision);
    if (di) {
      if (di->is_download_file) {
        char *url = strdup(di->url ? di->url : "");
        g_hash_table_remove(v->decisions, &a->decision);
        if (a->allow) emit_fetch_request(v, url, NULL);
        free(url);
      } else if (a->allow && di->is_file_nav) {
        char *url = strdup(di->url);
        int64_t dec_id = di->dec_id;
        v->active_seq = v->load_seq;
        v->ignore_policy_cancel = TRUE;
        webkit_policy_decision_ignore(di->decision);
        g_hash_table_remove(v->decisions, &a->decision);
        view_load_file_main_ex(v, url, v->load_token, FALSE, dec_id);
        free(url);
      } else if (a->allow && di->is_main && di->is_redirect && v->app_headers_host) {
        char *target_host = host_of(di->url);
        gboolean same_site = same_site_hosts(target_host, v->app_headers_host);
        free(target_host);
        if (!same_site) {
          // Drop custom loadUrl headers on cross-site redirects (matching Chromium and webview.m).
          char *url = strdup(di->url);
          free(v->app_headers_host);
          v->app_headers_host = NULL;
          free(v->again_url);
          v->again_url = strdup(url);
          v->ignore_policy_cancel = TRUE;
          webkit_policy_decision_ignore(di->decision);
          g_hash_table_remove(v->decisions, &a->decision);
          free(v->address);
          v->address = strdup(url);
          v->is_app_load = TRUE;
          v->starting = TRUE;
          v->begun = FALSE;
          WebKitURIRequest *req = webkit_uri_request_new(url);
          webkit_web_view_load_request(v->web, req);
          g_object_unref(req);
          free(url);
        } else {
          webkit_policy_decision_use(di->decision);
          g_hash_table_remove(v->decisions, &a->decision);
        }
      } else if (a->allow && di->is_main && !di->is_redirect && starts_ci(di->url, "data:")) {
        // Page-initiated top-level navigation to data: is refused (matching WKWebView/Chromium).
        char *url = strdup(di->url);
        int64_t dec_id = di->dec_id;
        v->ignore_policy_cancel = TRUE;
        webkit_policy_decision_ignore(di->decision);
        g_hash_table_remove(v->decisions, &a->decision);
        emit3(EV_ERROR, v->ident, -999, dec_id, 1, url, "NSURLErrorDomain", "Cancelled");
        // Java waits for a picture after cancellation even when the page hasn't changed.
        v->force_frame = TRUE;
        view_changed(v);
        free(url);
      } else if (a->allow) {
        if (di->is_main && !di->is_redirect) {
          v->deferred_finish = FALSE;
          v->active_seq = v->load_seq;
          v->is_app_load = FALSE;
          v->app_undecided = FALSE;
          v->starting = TRUE;
          v->begun = FALSE;
          v->cur_decision_of = a->decision;
          free(v->address);
          v->address = strdup(di->url ? di->url : "");
          ExpectCtx *ec = malloc(sizeof(ExpectCtx));
          ec->view_id = v->ident;
          ec->dec_id = a->decision;
          ec->url = strdup(di->url ? di->url : "");
          g_timeout_add(450, expect_start_cb, ec);
        } else if (di->is_main && di->is_redirect && di->url) {
          free(v->address);
          v->address = strdup(di->url);
        }
        webkit_policy_decision_use(di->decision);
        g_hash_table_remove(v->decisions, &a->decision);
      } else {
        gboolean was_main = di->is_main;
        webkit_policy_decision_ignore(di->decision);
        g_hash_table_remove(v->decisions, &a->decision);
        if (was_main && v->deferred_finish && !view_superseded(v)) {
          v->deferred_finish = FALSE;
          char *copy = strdup(v->there_url ? v->there_url : "");
          view_facts(v, finished_facts_cb, copy);
        }
      }
    }
  }
  free(a);
}

static void do_decide(void *arg) { when_ready(do_decide_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeDecide(JNIEnv *env, jclass c, jlong ident, jlong decision, jboolean allow) {
  (void)env; (void)c;
  DecideArg *a = malloc(sizeof(DecideArg));
  a->ident = (int64_t)ident; a->decision = (int64_t)decision; a->allow = allow ? TRUE : FALSE;
  on_gtk(do_decide, a);
}

// ---------------------------------------------------------------- JNI: Tasks (PageFiles / PageHandled)

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeTaskResponse(
    JNIEnv *env, jclass c, jlong key, jstring jtype, jlong length, jstring jpart) {
  (void)c; (void)length; (void)jpart;
  char *type = jstr_dup(env, jtype);
  pthread_mutex_lock(&tasks_mu);
  PageTask *t = lookup_task_locked((int64_t)key);
  gboolean ok = (t != NULL && !t->cancelled);
  if (ok) {
    free(t->mime);
    t->mime = type;
    type = NULL;
  }
  pthread_mutex_unlock(&tasks_mu);
  free(type);
  return ok ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeTaskAnswer(
    JNIEnv *env, jclass c, jlong key, jint status, jobjectArray jheaders) {
  (void)c;
  int n = 0;
  char **hdrs = jstr_array_dup(env, jheaders, &n);
  pthread_mutex_lock(&tasks_mu);
  PageTask *t = lookup_task_locked((int64_t)key);
  gboolean ok = (t != NULL && !t->cancelled);
  if (ok) {
    t->status = (int)status;
    if (t->resp_headers) soup_message_headers_unref(t->resp_headers);
    t->resp_headers = soup_message_headers_new(SOUP_MESSAGE_HEADERS_RESPONSE);
    for (int i = 0; i + 1 < n; i += 2) {
      soup_message_headers_append(t->resp_headers, hdrs[i], hdrs[i + 1]);
      if (g_ascii_strcasecmp(hdrs[i], "Content-Type") == 0) {
        free(t->mime);
        const char *semi = strchr(hdrs[i + 1], ';');
        t->mime = semi ? strndup(hdrs[i + 1], (size_t)(semi - hdrs[i + 1])) : strdup(hdrs[i + 1]);
      }
    }
  }
  pthread_mutex_unlock(&tasks_mu);
  free_str_array(hdrs, n);
  return ok ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeTaskData(
    JNIEnv *env, jclass c, jlong key, jbyteArray jdata, jint length) {
  (void)c;
  if (length <= 0) return JNI_TRUE;
  uint8_t *tmp = malloc((size_t)length);
  (*env)->GetByteArrayRegion(env, jdata, 0, length, (jbyte *)tmp);
  pthread_mutex_lock(&tasks_mu);
  PageTask *t = lookup_task_locked((int64_t)key);
  gboolean ok = (t != NULL && !t->cancelled);
  if (ok) g_byte_array_append(t->buf, tmp, (guint)length);
  pthread_mutex_unlock(&tasks_mu);
  free(tmp);
  return ok ? JNI_TRUE : JNI_FALSE;
}

typedef struct TaskEndArg {
  PageTask *task;
  int failed;
} TaskEndArg;

static void do_task_end(void *arg) {
  TaskEndArg *a = (TaskEndArg *)arg;
  PageTask *t = a->task;
  int failed = a->failed;
  free(a);
  if (!t) return;

  if (t->main_file) {
    SimView *v = view_find(t->view_id);
    if (v && !v->destroyed) {
      if (failed == 0) {
        const char *hash = strchr(t->url, '#');
        char *base_no_hash = hash ? strndup(t->url, (size_t)(hash - t->url)) : strdup(t->url);
        char *place_js = NULL;
        if (hash) {
          char *esc = js_escape_string(hash);
          place_js = g_strdup_printf("try{history.replaceState(null,'',%s)}catch(e){}", esc);
          free(esc);
          v->place_active = TRUE;
          install_user_scripts(v, v->bridge_js, place_js);
          g_free(place_js);
        }
        write_page_file(v, "file", base_no_hash);
        v->loading_file_bytes = TRUE;
        GBytes *gb = g_bytes_new(t->buf->data, t->buf->len);
        const char *raw_mime = (t->mime && t->mime[0]) ? t->mime : "text/html";
        const char *semi = strchr(raw_mime, ';');
        char *mime = semi ? strndup(raw_mime, (size_t)(semi - raw_mime)) : strdup(raw_mime);
        webkit_web_view_load_bytes(v->web, gb, mime, "", base_no_hash);
        free(mime);
        free(base_no_hash);
        g_bytes_unref(gb);
      } else {
        v->load_active = FALSE;
        if (v->starting) view_settled(v);
        const char *domain = failed < 0 ? "NSURLErrorDomain" : "apksim.file";
        emit3(EV_ERROR, v->ident, failed, v->is_app_load ? 0 : v->cur_decision_of, 1, t->url, domain, "File load failed");
      }
    }
    free_task(t);
    return;
  }

  if (failed == 0) {
    gsize len = t->buf->len;
    guint8 *copy = len > 0 ? g_memdup2(t->buf->data, len) : g_strdup("");
    GInputStream *in = g_memory_input_stream_new_from_data(copy, (gssize)len, g_free);
    WebKitURISchemeResponse *resp = webkit_uri_scheme_response_new(in, (gint64)len);
    webkit_uri_scheme_response_set_content_type(resp, (t->mime && t->mime[0]) ? t->mime : "application/octet-stream");
    webkit_uri_scheme_response_set_status(resp, (guint)(t->status > 0 ? t->status : 200), NULL);
    if (t->resp_headers) {
      webkit_uri_scheme_response_set_http_headers(resp, t->resp_headers);
      t->resp_headers = NULL;  // ownership transferred
    }
    webkit_uri_scheme_request_finish_with_response(t->req, resp);
    g_object_unref(resp);
    g_object_unref(in);
  } else {
    // webkit_uri_scheme_request_finish_error triggers on_res_failed (subresources) or on_load_failed (main frame).
    GError *err = g_error_new(G_IO_ERROR, failed == 1 ? G_IO_ERROR_PERMISSION_DENIED : G_IO_ERROR_NOT_FOUND, "Task failed (%d)", failed);
    webkit_uri_scheme_request_finish_error(t->req, err);
    g_error_free(err);
  }
  free_task(t);
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeTaskEnd(JNIEnv *env, jclass c, jlong key, jint failed) {
  (void)env; (void)c;
  PageTask *t = take_task((int64_t)key);
  if (!t) return;
  TaskEndArg *a = malloc(sizeof(TaskEndArg));
  a->task = t;
  a->failed = (int)failed;
  on_gtk(do_task_end, a);
}

JNIEXPORT jbyteArray JNICALL Java_dev_apksim_webview_Mac_nativeTaskBody(JNIEnv *env, jclass c, jlong key) {
  (void)env; (void)c; (void)key;
  return NULL;
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeTaskRedirect(
    JNIEnv *env, jclass c, jlong key, jint status, jobjectArray jheaders, jstring jto) {
  (void)env; (void)c; (void)status; (void)jheaders; (void)jto;
  Java_dev_apksim_webview_Mac_nativeTaskEnd(env, c, key, -1000);
}

// ---------------------------------------------------------------- JNI: Evaluate & Bridge Answer

typedef struct EvalArg {
  int64_t ident;
  char *script;
  int64_t callback;
  gboolean watch;
} EvalArg;

typedef struct EvalDoneCtx {
  int64_t ident;
  int64_t callback;
  gboolean watch;
  char *fallback_script;
} EvalDoneCtx;

static void on_eval_fallback_done(GObject *obj, GAsyncResult *res, gpointer data) {
  EvalDoneCtx *ctx = (EvalDoneCtx *)data;
  GError *err = NULL;
  JSCValue *val = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  SimView *v = view_find(ctx->ident);
  if (v && !v->destroyed && !ctx->watch) view_changed(v);
  if (ctx->callback) {
    char *json = NULL;
    if (val && !jsc_value_is_undefined(val)) json = jsc_value_to_json(val, 0);
    emit1(EV_EVAL, ctx->ident, ctx->callback, 0, 0, json ? json : "null");
    g_free(json);
  }
  if (val) g_object_unref(val);
  free(ctx->fallback_script);
  free(ctx);
}

static void on_eval_msg_done(GObject *obj, GAsyncResult *res, gpointer data) {
  EvalDoneCtx *ctx = (EvalDoneCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  SimView *v = view_find(ctx->ident);
  if (err || !reply) {
    if (err) g_error_free(err);
    if (v && !v->destroyed && ctx->fallback_script) {
      webkit_web_view_evaluate_javascript(v->web, ctx->fallback_script, -1,
                                          ctx->watch ? WATCH_WORLD : NULL, NULL, NULL, on_eval_fallback_done, ctx);
      return;
    }
    if (ctx->callback) emit1(EV_EVAL, ctx->ident, ctx->callback, 0, 0, "null");
    free(ctx->fallback_script);
    free(ctx);
    return;
  }
  if (v && !v->destroyed && !ctx->watch) view_changed(v);
  if (ctx->callback) {
    const char *json = "null";
    GVariant *params = webkit_user_message_get_parameters(reply);
    if (params) g_variant_get(params, "(&s)", &json);
    emit1(EV_EVAL, ctx->ident, ctx->callback, 0, 0, json ? json : "null");
  }
  g_object_unref(reply);
  free(ctx->fallback_script);
  free(ctx);
}

static void do_eval_ready(void *arg) {
  EvalArg *a = (EvalArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed && (a->watch || v->java_script)) {
    EvalDoneCtx *ctx = calloc(1, sizeof(EvalDoneCtx));
    ctx->ident = a->ident;
    ctx->callback = a->callback;
    ctx->watch = a->watch;
    ctx->fallback_script = strdup(a->script);
    WebKitUserMessage *msg = webkit_user_message_new(
        "eval", g_variant_new("(ssb)", a->watch ? WATCH_WORLD : "", a->script, TRUE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, on_eval_msg_done, ctx);
  } else if (a->callback) {
    emit1(EV_EVAL, a->ident, a->callback, 0, 0, "null");
  }
  free(a->script);
  free(a);
}

static void do_eval(void *arg) { when_ready(do_eval_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeEvaluate(
    JNIEnv *env, jclass c, jlong ident, jstring jscript, jlong callback, jboolean watch) {
  (void)c;
  EvalArg *a = calloc(1, sizeof(EvalArg));
  a->ident = (int64_t)ident;
  a->script = jstr_dup(env, jscript);
  a->callback = (int64_t)callback;
  a->watch = watch ? TRUE : FALSE;
  on_gtk(do_eval, a);
}

typedef struct AnswerArg {
  int64_t call_id;
  char *result;
} AnswerArg;

static void do_answer(void *arg) {
  AnswerArg *a = (AnswerArg *)arg;
  BridgeCall *bc = g_hash_table_lookup(bridge_calls, &a->call_id);
  if (bc) {
    answer_dialog(bc, a->result);
    g_hash_table_remove(bridge_calls, &a->call_id);
  }
  free(a->result);
  free(a);
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeAnswer(JNIEnv *env, jclass c, jlong call, jstring jresult) {
  (void)c;
  AnswerArg *a = malloc(sizeof(AnswerArg));
  a->call_id = (int64_t)call;
  a->result = jstr_dup(env, jresult);
  on_gtk(do_answer, a);
}

// ---------------------------------------------------------------- JNI: Input (Call, Tap, Text, Command, Key, Focus)

typedef struct CallData {
  char *script;
  gboolean watch;
  gboolean touch;
} CallData;

static void cleanup_call_data(InputItem *item) {
  CallData *d = (CallData *)item->data;
  if (d) { free(d->script); free(d); }
}

typedef struct CallDoneCtx {
  int64_t view_id;
  InputItem *item;
} CallDoneCtx;

static void on_call_eval_done(GObject *obj, GAsyncResult *res, gpointer data) {
  CallDoneCtx *ctx = (CallDoneCtx *)data;
  GError *err = NULL;
  JSCValue *val = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  char *ans = NULL;
  if (val && jsc_value_is_string(val)) ans = jsc_value_to_string(val);
  SimView *v = view_find(ctx->view_id);
  if (v && !v->destroyed) finish_input(v, ctx->item, ans ? ans : "");
  else { cleanup_call_data(ctx->item); free(ctx->item); }
  g_free(ans);
  if (val) g_object_unref(val);
  free(ctx);
}

static void on_call_msg_done(GObject *obj, GAsyncResult *res, gpointer data) {
  CallDoneCtx *ctx = (CallDoneCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  SimView *v = view_find(ctx->view_id);
  if (err || !reply) {
    if (err) g_error_free(err);
    if (v && !v->destroyed) {
      CallData *d = (CallData *)ctx->item->data;
      webkit_web_view_evaluate_javascript(v->web, d->script, -1, d->watch ? WATCH_WORLD : NULL,
                                          NULL, NULL, on_call_eval_done, ctx);
      return;
    }
    cleanup_call_data(ctx->item);
    free(ctx->item);
    free(ctx);
    return;
  }
  const char *ans = "";
  GVariant *params = webkit_user_message_get_parameters(reply);
  if (params) g_variant_get(params, "(&s)", &ans);
  if (v && !v->destroyed) finish_input(v, ctx->item, ans ? ans : "");
  else { cleanup_call_data(ctx->item); free(ctx->item); }
  g_object_unref(reply);
  free(ctx);
}

static void on_call_own_done(GObject *obj, GAsyncResult *res, gpointer data) {
  CallDoneCtx *ctx = (CallDoneCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  const char *own = "";
  if (reply) {
    GVariant *params = webkit_user_message_get_parameters(reply);
    if (params) g_variant_get(params, "(&s)", &own);
  }
  gboolean touched = (own && strcmp(own, "true") == 0);
  if (reply) g_object_unref(reply);

  SimView *v = view_find(ctx->view_id);
  if (!v || v->destroyed) {
    cleanup_call_data(ctx->item);
    free(ctx->item);
    free(ctx);
    return;
  }
  CallData *d = (CallData *)ctx->item->data;
  if (touched) {
    clipboard_view = v->ident;
    webkit_web_view_evaluate_javascript(v->web, d->script, -1, d->watch ? WATCH_WORLD : NULL,
                                        NULL, NULL, on_call_eval_done, ctx);
  } else {
    WebKitUserMessage *msg = webkit_user_message_new(
        "eval", g_variant_new("(ssb)", d->watch ? WATCH_WORLD : "", d->script, FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, on_call_msg_done, ctx);
  }
}

static void run_call_input(SimView *v, InputItem *item) {
  CallData *d = (CallData *)item->data;
  CallDoneCtx *ctx = malloc(sizeof(CallDoneCtx));
  ctx->view_id = v->ident;
  ctx->item = item;
  if (d->touch && !d->watch && page_key) {
    char *ask = g_strdup_printf("window.%s?String(%s.own()):''", page_key, page_key);
    WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", "", ask, FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, on_call_own_done, ctx);
    g_free(ask);
  } else if (d->touch) {
    clipboard_view = v->ident;
    webkit_web_view_evaluate_javascript(v->web, d->script, -1, d->watch ? WATCH_WORLD : NULL,
                                        NULL, NULL, on_call_eval_done, ctx);
  } else {
    WebKitUserMessage *msg = webkit_user_message_new(
        "eval", g_variant_new("(ssb)", d->watch ? WATCH_WORLD : "", d->script, FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, on_call_msg_done, ctx);
  }
}

typedef struct CallArg {
  int64_t ident, token;
  char *script;
  gboolean watch, touch;
} CallArg;

static void do_call_ready(void *arg) {
  CallArg *a = (CallArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    InputItem *item = calloc(1, sizeof(InputItem));
    CallData *d = calloc(1, sizeof(CallData));
    d->script = a->script; a->script = NULL;
    d->watch = a->watch;
    d->touch = a->touch;
    item->token = a->token;
    item->run = run_call_input;
    item->cleanup = cleanup_call_data;
    item->data = d;
    queue_input(v, item);
  }
  free(a->script);
  free(a);
}

static void do_call(void *arg) { when_ready(do_call_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeCall(
    JNIEnv *env, jclass c, jlong ident, jlong token, jstring jscript, jboolean watch, jboolean touch) {
  (void)c;
  CallArg *a = calloc(1, sizeof(CallArg));
  a->ident = (int64_t)ident; a->token = (int64_t)token;
  a->script = jstr_dup(env, jscript);
  a->watch = watch ? TRUE : FALSE;
  a->touch = touch ? TRUE : FALSE;
  on_gtk(do_call, a);
}

// ---- Tap (touch-end JS + trusted XTest mouse click)

typedef struct TapData {
  char *script;
  float x, y;
} TapData;

static void cleanup_tap_data(InputItem *item) {
  TapData *d = (TapData *)item->data;
  if (d) { free(d->script); free(d); }
}

typedef struct TapClickCtx {
  int64_t view_id;
  uint64_t seq;
  InputItem *item;
  char *answer;
  int px, py;
  int waits;
} TapClickCtx;

typedef struct TapResizeReplyCtx {
  int64_t view_id;
  uint64_t seq;
} TapResizeReplyCtx;

static uint64_t next_tap_seq = 1;

/** The window as it was before a tap, and what the page's size came to meanwhile. */
static void end_tap_size(SimView *v) {
  v->tap_resized = FALSE;
  if (v->open_height && !view_is_giant(v)) v->remeasure = TRUE;
  apply_size(v);
  view_measure(v);
}

static void free_pending_tap(SimView *v) {
  if (v->pending_tap_click_id) {
    g_source_remove(v->pending_tap_click_id);
    v->pending_tap_click_id = 0;
  }
  if (v->pending_tap_timer) {
    g_source_remove(v->pending_tap_timer);
    v->pending_tap_timer = 0;
  }
  if (v->pending_tap) {
    TapClickCtx *tc = (TapClickCtx *)v->pending_tap;
    v->pending_tap = NULL;
    if (tc->item) {
      cleanup_tap_data(tc->item);
      free(tc->item);
    }
    free(tc->answer);
    free(tc);
  }
}

static gboolean finish_tap_click_cb(gpointer data) {
  TapClickCtx *c = (TapClickCtx *)data;
  SimView *v = view_find(c->view_id);
  if (v && !v->destroyed) {
    if (v->pending_tap == c) {
      v->pending_tap = NULL;
      v->pending_tap_timer = 0;
      if (v->pending_tap_click_id) {
        g_source_remove(v->pending_tap_click_id);
        v->pending_tap_click_id = 0;
      }
    }
    if (v->tap_resized) end_tap_size(v);
    after_page(v, "true", c->item, c->answer, NULL);
  } else {
    cleanup_tap_data(c->item);
    free(c->item);
  }
  free(c->answer);
  free(c);
  return G_SOURCE_REMOVE;
}

static gboolean on_web_button_release(GtkWidget *w, GdkEventButton *ev, gpointer data) {
  (void)w;
  SimView *v = (SimView *)data;
  if (!v || v->destroyed || !v->pending_tap || ev->button != 1) return FALSE;
  TapClickCtx *tc = (TapClickCtx *)v->pending_tap;
  v->pending_tap = NULL;
  if (v->pending_tap_timer) {
    g_source_remove(v->pending_tap_timer);
    v->pending_tap_timer = 0;
  }
  g_idle_add(finish_tap_click_cb, tc);
  return FALSE;
}

static void dispatch_xtest_click(SimView *v, int px, int py) {
  gtk_window_present(GTK_WINDOW(v->window));
  gdk_display_sync(gdk_display_get_default());
  Display *dpy = GDK_DISPLAY_XDISPLAY(gdk_display_get_default());
  XTestFakeMotionEvent(dpy, 0, px, py, CurrentTime);
  XTestFakeButtonEvent(dpy, 1, True, CurrentTime);
  XTestFakeButtonEvent(dpy, 1, False, CurrentTime);
  XSync(dpy, False);
}

static void on_tap_resize_ready(GObject *obj, GAsyncResult *res, gpointer data) {
  TapResizeReplyCtx *rc = (TapResizeReplyCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  if (reply) g_object_unref(reply);
  SimView *v = view_find(rc->view_id);
  TapClickCtx *tc = (v && !v->destroyed) ? (TapClickCtx *)v->pending_tap : NULL;
  if (tc && tc->seq == rc->seq) {
    // Restart the fallback timer once the click is actually dispatched so slow resize/layout never cuts it short.
    if (v->pending_tap_timer) g_source_remove(v->pending_tap_timer);
    v->pending_tap_timer = g_timeout_add(250, finish_tap_click_cb, tc);
    dispatch_xtest_click(v, tc->px, tc->py);
  }
  free(rc);
}

static gboolean send_resized_tap_cb(gpointer data) {
  TapClickCtx *tc = (TapClickCtx *)data;
  SimView *v = view_find(tc->view_id);
  if (!v || v->destroyed || v->pending_tap != tc) return G_SOURCE_REMOVE;
  int alloc_h = gtk_widget_get_allocated_height(GTK_WIDGET(v->web));
  if (alloc_h <= tc->py && tc->waits < 12) {
    tc->waits++;
    return G_SOURCE_CONTINUE;
  }
  v->pending_tap_click_id = 0;
  TapResizeReplyCtx *rc = malloc(sizeof(TapResizeReplyCtx));
  rc->view_id = v->ident;
  rc->seq = tc->seq;
  WebKitUserMessage *msg = webkit_user_message_new(
      "eval", g_variant_new("(ssb)", "", "document.body&&document.body.offsetHeight;''", FALSE));
  webkit_web_view_send_message_to_page(v->web, msg, NULL, on_tap_resize_ready, rc);
  return G_SOURCE_REMOVE;
}

static void on_tap_msg_done(GObject *obj, GAsyncResult *res, gpointer data) {
  CallDoneCtx *ctx = (CallDoneCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  const char *raw = "";
  if (reply) {
    GVariant *params = webkit_user_message_get_parameters(reply);
    if (params) g_variant_get(params, "(&s)", &raw);
  }
  char *ans = g_strdup(raw ? raw : "");
  if (reply) g_object_unref(reply);

  SimView *v = view_find(ctx->view_id);
  if (!v || v->destroyed) {
    cleanup_tap_data(ctx->item); free(ctx->item);
    g_free(ans); free(ctx);
    return;
  }
  if (ans[0] && !strstr(ans, "\"click\":true")) {
    finish_input(v, ctx->item, ans);
    g_free(ans); free(ctx);
    return;
  }
  TapData *d = (TapData *)ctx->item->data;
  int px = (int)llround(d->x * v->density);
  int py = (int)llround(d->y * v->density);

  TapClickCtx *tc = calloc(1, sizeof(TapClickCtx));
  tc->view_id = v->ident;
  tc->seq = next_tap_seq++;
  tc->item = ctx->item;
  tc->answer = strdup(ans);
  tc->px = px;
  tc->py = py;
  g_free(ans);
  free(ctx);

  // wrap_content views keep v->window at 1 CSS px tall so 100vh never grows in a feedback loop;
  // temporarily grow v->window to cover the tap point, wait for GTK allocation + WebProcess layout, then send XTest.
  int alloc_h = gtk_widget_get_allocated_height(GTK_WIDGET(v->web));
  gboolean need_resize = (v->open_height && py >= alloc_h);

  v->pending_tap = tc;
  v->pending_tap_timer = g_timeout_add(need_resize ? 1000 : 250, finish_tap_click_cb, tc);

  if (need_resize) {
    int cur_w = 0, cur_h = 0;
    gtk_window_get_size(GTK_WINDOW(v->window), &cur_w, &cur_h);
    int tap_w = cur_w > 0 ? cur_w : (v->width_px > 0 ? v->width_px : 1);
    int tap_h = v->height_px > py + 4 ? v->height_px : py + 4;
    if (tap_w > 4096) tap_w = 4096;
    if (tap_h > 4096) tap_h = 4096;
    v->tap_resized = TRUE;
    gtk_widget_set_size_request(v->window, tap_w, tap_h);
    gtk_window_resize(GTK_WINDOW(v->window), tap_w, tap_h);
    gdk_display_sync(gdk_display_get_default());
    v->pending_tap_click_id = g_timeout_add(10, send_resized_tap_cb, tc);
    return;
  }
  dispatch_xtest_click(v, px, py);
}

static void run_tap_input(SimView *v, InputItem *item) {
  TapData *d = (TapData *)item->data;
  clipboard_view = v->ident;
  CallDoneCtx *ctx = malloc(sizeof(CallDoneCtx));
  ctx->view_id = v->ident;
  ctx->item = item;
  // Run tap-end script without forced user activation so swipes never grant activation; real click below grants it.
  WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", "", d->script, FALSE));
  webkit_web_view_send_message_to_page(v->web, msg, NULL, on_tap_msg_done, ctx);
}

typedef struct TapArg {
  int64_t ident, token;
  char *script;
  float x, y;
} TapArg;

static void do_tap_ready(void *arg) {
  TapArg *a = (TapArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    InputItem *item = calloc(1, sizeof(InputItem));
    TapData *d = calloc(1, sizeof(TapData));
    d->script = a->script; a->script = NULL;
    d->x = a->x; d->y = a->y;
    item->token = a->token;
    item->run = run_tap_input;
    item->cleanup = cleanup_tap_data;
    item->data = d;
    queue_input(v, item);
  }
  free(a->script); free(a);
}

static void do_tap(void *arg) { when_ready(do_tap_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeTap(
    JNIEnv *env, jclass c, jlong ident, jlong token, jstring jscript, jfloat x, jfloat y) {
  (void)c;
  TapArg *a = calloc(1, sizeof(TapArg));
  a->ident = (int64_t)ident; a->token = (int64_t)token;
  a->script = jstr_dup(env, jscript);
  a->x = x; a->y = y;
  on_gtk(do_tap, a);
}

// ---- Text input (IME commit / compose)

typedef struct TextData {
  int what;
  char *text;
  int start, length;
} TextData;

static void cleanup_text_data(InputItem *item) {
  TextData *d = (TextData *)item->data;
  if (d) { free(d->text); free(d); }
}

static int utf16_len(const char *utf8) {
  if (!utf8 || !utf8[0]) return 0;
  glong len = 0;
  gunichar2 *u16 = g_utf8_to_utf16(utf8, -1, NULL, &len, NULL);
  g_free(u16);
  return (int)len;
}

static void finish_text_insert(SimView *v, InputItem *item) {
  TextData *d = (TextData *)item->data;
  gboolean was_composing = (v->composing_len > 0);
  if (d->what == 1 && !was_composing) {
    WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", "",
        "document.activeElement&&document.activeElement.dispatchEvent(new CompositionEvent('compositionstart',{bubbles:true,data:''}));''",
        FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, NULL, NULL);
  }
  if (d->what == 0 || d->what == 1) {
    webkit_web_view_execute_editing_command_with_argument(v->web, "InsertText", d->text ? d->text : "");
    v->composing_len = (d->what == 1) ? utf16_len(d->text) : 0;
  } else if (d->what == 2) {
    v->composing_len = 0;
  }
  if (d->what != 2 && page_key) {
    char *ku = g_strdup_printf("window.%s&&%s.composing('keyup');''", page_key, page_key);
    WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", "", ku, FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, NULL, NULL);
    g_free(ku);
  }
  if ((d->what == 0 || d->what == 2) && was_composing) {
    char *esc = js_escape_string(d->text ? d->text : "");
    char *ce = g_strdup_printf(
        "document.activeElement&&document.activeElement.dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,data:%s}));''",
        esc);
    free(esc);
    WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", "", ce, FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, NULL, NULL);
    g_free(ce);
  }
  after_page(v, "false,true", item, "", NULL);
}

static void on_text_prep_done(GObject *obj, GAsyncResult *res, gpointer data) {
  CallDoneCtx *ctx = (CallDoneCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  if (reply) g_object_unref(reply);
  SimView *v = view_find(ctx->view_id);
  if (v && !v->destroyed) finish_text_insert(v, ctx->item);
  else { cleanup_text_data(ctx->item); free(ctx->item); }
  free(ctx);
}

static void run_text_input(SimView *v, InputItem *item) {
  TextData *d = (TextData *)item->data;
  if (d->what != 2 && page_key) {
    char *kd = g_strdup_printf("window.%s&&%s.composing('keydown');''", page_key, page_key);
    WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", "", kd, FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, NULL, NULL);
    g_free(kd);
  }
  if ((d->what == 0 || d->what == 1) && ((d->what == 1 && d->start >= 0 && d->length > 0) || v->composing_len > 0)) {
    char *prep = (d->what == 1 && d->start >= 0 && d->length > 0)
        ? g_strdup_printf("window.apksimEdit&&apksimEdit('select',%d,%d);''", d->start, d->start + d->length)
        : g_strdup_printf("window.apksimDelete&&apksimDelete(%d,0);''", v->composing_len);
    CallDoneCtx *ctx = malloc(sizeof(CallDoneCtx));
    ctx->view_id = v->ident;
    ctx->item = item;
    WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", WATCH_WORLD, prep, FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, on_text_prep_done, ctx);
    g_free(prep);
    return;
  }
  finish_text_insert(v, item);
}

typedef struct TextArg {
  int64_t ident, token;
  int what, start, length;
  char *text;
} TextArg;

static void do_text_ready(void *arg) {
  TextArg *a = (TextArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    InputItem *item = calloc(1, sizeof(InputItem));
    TextData *d = calloc(1, sizeof(TextData));
    d->what = a->what; d->start = a->start; d->length = a->length;
    d->text = a->text; a->text = NULL;
    item->token = a->token;
    item->run = run_text_input;
    item->cleanup = cleanup_text_data;
    item->data = d;
    queue_input(v, item);
  }
  free(a->text); free(a);
}

static void do_text(void *arg) { when_ready(do_text_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeText(
    JNIEnv *env, jclass c, jlong ident, jlong token, jint what, jstring jtext, jint start, jint length) {
  (void)c;
  TextArg *a = calloc(1, sizeof(TextArg));
  a->ident = (int64_t)ident; a->token = (int64_t)token;
  a->what = (int)what; a->start = (int)start; a->length = (int)length;
  a->text = jstr_dup(env, jtext);
  on_gtk(do_text, a);
}

// ---- Editing commands & clipboard

static void collect_clipboard(int64_t view_id) {
  GtkClipboard *cb = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  char *txt = gtk_clipboard_wait_for_text(cb);
  if (txt && txt[0] && (!paste_text || strcmp(txt, paste_text) != 0)) {
    free(copied_text);
    copied_text = strdup(txt);
    copies_count++;
    emit1(EV_COPIED, view_id, 0, 0, 0, txt);
    setting_clipboard = TRUE;
    gtk_clipboard_set_text(cb, "", 0);
    setting_clipboard = FALSE;
  }
  g_free(txt);
}

typedef struct CmdData {
  char *name;
  char *clip;
  uint64_t as_of;
} CmdData;

static void cleanup_cmd_data(InputItem *item) {
  CmdData *d = (CmdData *)item->data;
  if (d) { free(d->name); free(d->clip); free(d); }
}

static void cmd_after_cb(SimView *v, InputItem *item) {
  int64_t vid = v->ident;
  CmdData *d = (CmdData *)item->data;
  if (strcmp(d->name, "Copy") == 0 || strcmp(d->name, "Cut") == 0) {
    collect_clipboard(vid);
    v = view_find(vid);
    if (!v || v->destroyed) {
      cleanup_cmd_data(item);
      free(item);
      return;
    }
  }
  if (d->clip) gtk_clipboard_set_text(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), "", 0);
  finish_input(v, item, "");
}

static void run_cmd_input(SimView *v, InputItem *item) {
  CmdData *d = (CmdData *)item->data;
  clipboard_view = v->ident;
  if (d->clip) {
    const char *use = (d->as_of == copies_count) ? d->clip : (copied_text ? copied_text : d->clip);
    gtk_clipboard_set_text(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), use, -1);
  }
  webkit_web_view_execute_editing_command(v->web, d->name);
  after_page(v, "", item, "", cmd_after_cb);
}

typedef struct CmdArg {
  int64_t ident, token;
  char *name, *clip;
  uint64_t as_of;
} CmdArg;

static void do_cmd_ready(void *arg) {
  CmdArg *a = (CmdArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    InputItem *item = calloc(1, sizeof(InputItem));
    CmdData *d = calloc(1, sizeof(CmdData));
    d->name = a->name; a->name = NULL;
    d->clip = a->clip; a->clip = NULL;
    d->as_of = a->as_of;
    item->token = a->token;
    item->run = run_cmd_input;
    item->cleanup = cleanup_cmd_data;
    item->data = d;
    queue_input(v, item);
  }
  free(a->name); free(a->clip); free(a);
}

static void do_cmd(void *arg) { when_ready(do_cmd_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeCommand(
    JNIEnv *env, jclass c, jlong ident, jlong token, jstring jname, jstring jclip) {
  (void)c;
  CmdArg *a = calloc(1, sizeof(CmdArg));
  a->ident = (int64_t)ident; a->token = (int64_t)token;
  a->name = jstr_dup(env, jname);
  a->clip = jstr_dup(env, jclip);
  a->as_of = copies_count;
  on_gtk(do_cmd, a);
}

// ---- Keyboard input

static guint mac_code_to_keysym(int code, const char *types) {
  switch (code) {
    case 36: return GDK_KEY_Return;
    case 76: return GDK_KEY_KP_Enter;
    case 48: return GDK_KEY_Tab;
    case 49: return GDK_KEY_space;
    case 51: return GDK_KEY_BackSpace;
    case 117: return GDK_KEY_Delete;
    case 53: return GDK_KEY_Escape;
    case 123: return GDK_KEY_Left;
    case 124: return GDK_KEY_Right;
    case 125: return GDK_KEY_Down;
    case 126: return GDK_KEY_Up;
    case 115: return GDK_KEY_Home;
    case 119: return GDK_KEY_End;
    case 116: return GDK_KEY_Page_Up;
    case 121: return GDK_KEY_Page_Down;
    case 114: return GDK_KEY_Insert;
    case 56: return GDK_KEY_Shift_L;
    case 60: return GDK_KEY_Shift_R;
    case 59: return GDK_KEY_Control_L;
    case 62: return GDK_KEY_Control_R;
    case 58: return GDK_KEY_Alt_L;
    case 61: return GDK_KEY_Alt_R;
    case 55: return GDK_KEY_Super_L;
    case 54: return GDK_KEY_Super_R;
    case 57: return GDK_KEY_Caps_Lock;
    case 122: return GDK_KEY_F1;
    case 120: return GDK_KEY_F2;
    case 99: return GDK_KEY_F3;
    case 118: return GDK_KEY_F4;
    case 96: return GDK_KEY_F5;
    case 97: return GDK_KEY_F6;
    case 98: return GDK_KEY_F7;
    case 100: return GDK_KEY_F8;
    case 101: return GDK_KEY_F9;
    case 109: return GDK_KEY_F10;
    case 103: return GDK_KEY_F11;
    case 111: return GDK_KEY_F12;
    default: break;
  }
  if (types && types[0]) {
    gunichar ch = g_utf8_get_char(types);
    if (ch >= 0x20 && ch < 0xf700) return gdk_unicode_to_keyval(ch);
  }
  return GDK_KEY_VoidSymbol;
}

static const char *mac_selector_to_webkit_cmd(const char *sel) {
  if (!sel || sel[0] != '@') return NULL;
  sel++;
  if (strcmp(sel, "deleteBackward:") == 0) return "DeleteBackward";
  if (strcmp(sel, "deleteWordBackward:") == 0) return "DeleteWordBackward";
  if (strcmp(sel, "deleteForward:") == 0) return "DeleteForward";
  if (strcmp(sel, "deleteWordForward:") == 0) return "DeleteWordForward";
  if (strcmp(sel, "moveLeft:") == 0) return "MoveLeft";
  if (strcmp(sel, "moveLeftAndModifySelection:") == 0) return "MoveLeftAndModifySelection";
  if (strcmp(sel, "moveWordLeft:") == 0) return "MoveWordLeft";
  if (strcmp(sel, "moveWordLeftAndModifySelection:") == 0) return "MoveWordLeftAndModifySelection";
  if (strcmp(sel, "moveRight:") == 0) return "MoveRight";
  if (strcmp(sel, "moveRightAndModifySelection:") == 0) return "MoveRightAndModifySelection";
  if (strcmp(sel, "moveWordRight:") == 0) return "MoveWordRight";
  if (strcmp(sel, "moveWordRightAndModifySelection:") == 0) return "MoveWordRightAndModifySelection";
  if (strcmp(sel, "moveUp:") == 0) return "MoveUp";
  if (strcmp(sel, "moveUpAndModifySelection:") == 0) return "MoveUpAndModifySelection";
  if (strcmp(sel, "moveDown:") == 0) return "MoveDown";
  if (strcmp(sel, "moveDownAndModifySelection:") == 0) return "MoveDownAndModifySelection";
  if (strcmp(sel, "moveToBeginningOfLine:") == 0) return "MoveToBeginningOfLine";
  if (strcmp(sel, "moveToBeginningOfLineAndModifySelection:") == 0) return "MoveToBeginningOfLineAndModifySelection";
  if (strcmp(sel, "moveToEndOfLine:") == 0) return "MoveToEndOfLine";
  if (strcmp(sel, "moveToEndOfLineAndModifySelection:") == 0) return "MoveToEndOfLineAndModifySelection";
  if (strcmp(sel, "moveToBeginningOfDocument:") == 0) return "MoveToBeginningOfDocument";
  if (strcmp(sel, "moveToEndOfDocument:") == 0) return "MoveToEndOfDocument";
  if (strcmp(sel, "insertNewline:") == 0) return "InsertNewline";
  if (strcmp(sel, "insertLineBreak:") == 0) return "InsertLineBreak";
  if (strcmp(sel, "insertTab:") == 0) return "InsertTab";
  if (strcmp(sel, "insertBacktab:") == 0) return "InsertBacktab";
  return NULL;
}

typedef struct KeyData {
  gboolean down;
  int code;
  char *types;
  int modifiers;
  gboolean repeat;
  char *command;
  char *clip;
  uint64_t as_of;
} KeyData;

static void cleanup_key_data(InputItem *item) {
  KeyData *d = (KeyData *)item->data;
  if (d) { free(d->types); free(d->command); free(d->clip); free(d); }
}

static void key_after_cb(SimView *v, InputItem *item) {
  int64_t vid = v->ident;
  KeyData *d = (KeyData *)item->data;
  if (d->down && d->command && d->command[0] == '!' && d->command[1]) {
    const char *cname = d->command + 1;
    if (strcmp(cname, "Copy") == 0 || strcmp(cname, "Cut") == 0) {
      collect_clipboard(vid);
      v = view_find(vid);
      if (!v || v->destroyed) {
        cleanup_key_data(item);
        free(item);
        return;
      }
    }
    if (d->clip) {
      free(paste_text);
      paste_text = NULL;
      setting_clipboard = TRUE;
      gtk_clipboard_set_text(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), "", 0);
      setting_clipboard = FALSE;
    }
  }
  const char *ans = v->key_unhandled ? "unhandled" : "";
  v->key_unhandled = FALSE;
  finish_input(v, item, ans);
}

static void send_gdk_key(SimView *v, KeyData *d, guint keyval) {
  GdkWindow *gwin = gtk_widget_get_window(GTK_WIDGET(v->web));
  if (!gwin || keyval == GDK_KEY_VoidSymbol) return;
  GdkEvent *ev = gdk_event_new(d->down ? GDK_KEY_PRESS : GDK_KEY_RELEASE);
  ev->key.window = g_object_ref(gwin);
  ev->key.send_event = TRUE;
  ev->key.time = GDK_CURRENT_TIME;
  ev->key.keyval = keyval;
  guint state = 0;
  if (d->modifiers & (1 << 17)) state |= GDK_SHIFT_MASK;
  if (d->modifiers & (1 << 18)) state |= GDK_CONTROL_MASK;
  if (d->modifiers & (1 << 19)) state |= GDK_MOD1_MASK;
  if (d->modifiers & (1 << 20)) state |= GDK_SUPER_MASK;
  if (d->modifiers & (1 << 16)) state |= GDK_LOCK_MASK;
  ev->key.state = state;
  GdkKeymap *km = gdk_keymap_get_for_display(gdk_display_get_default());
  GdkKeymapKey *keys = NULL;
  gint n_keys = 0;
  if (gdk_keymap_get_entries_for_keyval(km, keyval, &keys, &n_keys) && n_keys > 0) {
    ev->key.hardware_keycode = (guint16)keys[0].keycode;
    ev->key.group = (guint8)keys[0].group;
  }
  g_free(keys);
  gtk_main_do_event(ev);
  gdk_event_free(ev);
}

static void continue_key_input(SimView *v, InputItem *item, guint keyval) {
  KeyData *d = (KeyData *)item->data;
  gboolean is_shortcut_cmd = d->command && d->command[0] == '!' && d->command[1];
  if (!is_shortcut_cmd) send_gdk_key(v, d, keyval);
  if (d->down && d->command && d->command[0]) {
    if (is_shortcut_cmd) {
      const char *cname = d->command + 1;
      if (d->clip) {
        const char *use = (d->as_of == copies_count) ? d->clip : (copied_text ? copied_text : d->clip);
        free(paste_text);
        paste_text = strdup(use);
        setting_clipboard = TRUE;
        gtk_clipboard_set_text(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), use, -1);
        setting_clipboard = FALSE;
      }
      webkit_web_view_execute_editing_command(v->web, cname);
    } else if (d->command[0] == '@') {
      const char *wcmd = mac_selector_to_webkit_cmd(d->command);
      if (wcmd && keyval == GDK_KEY_VoidSymbol) webkit_web_view_execute_editing_command(v->web, wcmd);
    }
  }
  after_page(v, "", item, "", key_after_cb);
}

typedef struct KeyProbeCtx {
  int64_t view_id;
  InputItem *item;
  guint keyval;
  gboolean is_tab;
  gboolean back;
} KeyProbeCtx;

static void on_key_probe_done(GObject *obj, GAsyncResult *res, gpointer data) {
  KeyProbeCtx *c = (KeyProbeCtx *)data;
  GError *err = NULL;
  WebKitUserMessage *reply = webkit_web_view_send_message_to_page_finish(WEBKIT_WEB_VIEW(obj), res, &err);
  if (err) g_error_free(err);
  const char *ans = "";
  if (reply) {
    GVariant *params = webkit_user_message_get_parameters(reply);
    if (params) g_variant_get(params, "(&s)", &ans);
  }
  SimView *v = view_find(c->view_id);
  if (v && !v->destroyed) {
    if (c->is_tab && g_strcmp0(ans, "leave") == 0) {
      emit0(EV_TAKE_FOCUS, v->ident, c->back ? 1 : 0, 0, 0);
      after_page(v, "", c->item, "", key_after_cb);
    } else {
      if (!c->is_tab && g_strcmp0(ans, "unhandled") == 0) v->key_unhandled = TRUE;
      continue_key_input(v, c->item, c->keyval);
    }
  } else {
    cleanup_key_data(c->item);
    free(c->item);
  }
  if (reply) g_object_unref(reply);
  free(c);
}

static void run_key_input(SimView *v, InputItem *item) {
  KeyData *d = (KeyData *)item->data;
  clipboard_view = v->ident;
  v->key_unhandled = FALSE;
  gtk_window_present(GTK_WINDOW(v->window));
  gtk_widget_grab_focus(GTK_WIDGET(v->web));

  gboolean is_shortcut_cmd = d->command && d->command[0] == '!' && d->command[1];
  guint keyval = mac_code_to_keysym(d->code, d->types);

  if (!is_shortcut_cmd && d->down && (keyval == GDK_KEY_Tab || keyval == GDK_KEY_ISO_Left_Tab)) {
    gboolean back = (keyval == GDK_KEY_ISO_Left_Tab) || ((d->modifiers & (1 << 17)) != 0);
    KeyProbeCtx *pc = calloc(1, sizeof(KeyProbeCtx));
    pc->view_id = v->ident; pc->item = item; pc->keyval = keyval; pc->is_tab = TRUE; pc->back = back;
    const char *js = back
        ? "(function(){if(document.activeElement&&document.activeElement.tagName==='IFRAME')return 'stay';var a=Array.from(document.querySelectorAll('a[href],button,input,select,textarea,iframe,[tabindex]:not([tabindex=\"-1\"])')).filter(function(e){return !e.disabled&&e.tabIndex>=0&&e.offsetParent!==null;});if(!a.length)return 'leave';var i=a.indexOf(document.activeElement);return i===0?'leave':'stay';})()"
        : "(function(){if(document.activeElement&&document.activeElement.tagName==='IFRAME')return 'stay';var a=Array.from(document.querySelectorAll('a[href],button,input,select,textarea,iframe,[tabindex]:not([tabindex=\"-1\"])')).filter(function(e){return !e.disabled&&e.tabIndex>=0&&e.offsetParent!==null;});if(!a.length)return 'leave';var i=a.indexOf(document.activeElement);return i===a.length-1?'leave':'stay';})()";
    WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", WATCH_WORLD, js, FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, on_key_probe_done, pc);
    return;
  }

  if (!is_shortcut_cmd && d->down &&
      ((keyval >= GDK_KEY_F1 && keyval <= GDK_KEY_F12) ||
       keyval == GDK_KEY_Down || keyval == GDK_KEY_Up || keyval == GDK_KEY_Left || keyval == GDK_KEY_Right)) {
    KeyProbeCtx *pc = calloc(1, sizeof(KeyProbeCtx));
    pc->view_id = v->ident; pc->item = item; pc->keyval = keyval; pc->is_tab = FALSE;
    const char *js = (keyval >= GDK_KEY_F1 && keyval <= GDK_KEY_F12)
        ? "'unhandled'"
        : "(function(){var e=document.activeElement;if(e&&(e.isContentEditable||/^(INPUT|TEXTAREA|SELECT)$/.test(e.tagName)))return 'handled';"
          "var d=document.scrollingElement||document.documentElement;if(d&&(d.scrollHeight>window.innerHeight+1||d.scrollWidth>window.innerWidth+1))return 'handled';return 'unhandled';})()";
    WebKitUserMessage *msg = webkit_user_message_new("eval", g_variant_new("(ssb)", WATCH_WORLD, js, FALSE));
    webkit_web_view_send_message_to_page(v->web, msg, NULL, on_key_probe_done, pc);
    return;
  }

  continue_key_input(v, item, keyval);
}

typedef struct KeyArg {
  int64_t ident, token;
  gboolean down, repeat;
  int code, modifiers;
  char *types, *command, *clip;
  uint64_t as_of;
} KeyArg;

static void do_key_ready(void *arg) {
  KeyArg *a = (KeyArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed) {
    InputItem *item = calloc(1, sizeof(InputItem));
    KeyData *d = calloc(1, sizeof(KeyData));
    d->down = a->down; d->code = a->code; d->modifiers = a->modifiers; d->repeat = a->repeat;
    d->types = a->types; a->types = NULL;
    d->command = a->command; a->command = NULL;
    d->clip = a->clip; a->clip = NULL;
    d->as_of = a->as_of;
    item->token = a->token;
    item->run = run_key_input;
    item->cleanup = cleanup_key_data;
    item->data = d;
    queue_input(v, item);
  }
  free(a->types); free(a->command); free(a->clip); free(a);
}

static void do_key(void *arg) { when_ready(do_key_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeKey(
    JNIEnv *env, jclass c, jlong ident, jlong token, jboolean down, jint code, jstring jtypes,
    jint modifiers, jboolean repeat, jstring jcommand, jstring jclip) {
  (void)c;
  KeyArg *a = calloc(1, sizeof(KeyArg));
  a->ident = (int64_t)ident; a->token = (int64_t)token;
  a->down = down ? TRUE : FALSE; a->code = (int)code;
  a->types = jstr_dup(env, jtypes);
  a->modifiers = (int)modifiers; a->repeat = repeat ? TRUE : FALSE;
  a->command = jstr_dup(env, jcommand);
  a->clip = jstr_dup(env, jclip);
  a->as_of = copies_count;
  on_gtk(do_key, a);
}

static void do_focus_ready(void *arg) {
  BoolArg *a = (BoolArg *)arg;
  SimView *v = view_find(a->ident);
  if (v && !v->destroyed && v->focused != a->val) {
    v->focused = a->val;
    if (a->val) {
      gtk_window_present(GTK_WINDOW(v->window));
      gtk_widget_grab_focus(GTK_WIDGET(v->web));
    } else {
      gtk_window_set_focus(GTK_WINDOW(v->window), NULL);
      WebKitUserMessage *msg = webkit_user_message_new(
          "eval", g_variant_new("(ssb)", WATCH_WORLD,
                                "if(document.activeElement&&document.activeElement.blur)document.activeElement.blur();''",
                                FALSE));
      webkit_web_view_send_message_to_page(v->web, msg, NULL, NULL, NULL);
    }
    view_changed(v);
  }
  free(a);
}

static void do_focus(void *arg) { when_ready(do_focus_ready, arg); }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeFocus(JNIEnv *env, jclass c, jlong ident, jboolean on) {
  (void)env; (void)c;
  BoolArg *a = malloc(sizeof(BoolArg));
  a->ident = (int64_t)ident; a->val = on ? TRUE : FALSE;
  on_gtk(do_focus, a);
}
