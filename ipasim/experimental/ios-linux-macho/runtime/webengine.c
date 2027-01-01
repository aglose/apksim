// The plugin `web`, for the frameworks: its program is started and listened to on a thread of its own (webengine/client.c checks all that it
// says), and a view's pictures stay in the memory that the engine draws into. webengine/protocol.h has the messages.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "../webengine/client.h"
#include "host.h"
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include "plugin.h"

enum { QUIET = 2, ROUNDS = 10, QUITTING = 3 };  // seconds without a word before it is asked, rounds of that before it is ended; when it was to quit

typedef struct Map { int refs; ApxWebPictures p; } Map;
typedef struct View { uint32_t id, generation; Map *map; int shown, newest; struct View *next; } View;
typedef struct Waiting { ApxWebOut out; uint32_t view, wide, high; double scale; struct Waiting *next; } Waiting;  // out.p NULL: a size
struct ApxWeb {
  int refs;  // the thread's and the owner's
  const ApxPlugin *plugin;
  char **arguments, **languages, **schemes, *agent;
  apx_web_said said;
  void *ctx;
  ApxWebClient client;
  pthread_mutex_t out;  // of the order in which things are sent, and of the next four
  bool runs, over;
  Waiting *first, **last;
  atomic_bool quits;
  pthread_mutex_t lock;  // of the views
  View *views;
};

static void unmap(Map *m) {
  if (!m || __atomic_sub_fetch(&m->refs, 1, __ATOMIC_ACQ_REL)) return;
  apxweb_pictures_free(&m->p);
  free(m);
}
static char **copy_list(const char *const *list) {
  size_t n = 0;
  while (list && list[n]) n++;
  char **copy = calloc(n + 1, sizeof *copy);
  for (size_t i = 0; i < n; i++) copy[i] = strdup(list[i]);
  return copy;
}
static void free_list(char **list) {
  for (char **p = list; *p; p++) free(*p);
  free(list);
}
static View *view_of(ApxWeb *w, uint32_t id) {
  View *v = w->views;
  while (v && v->id != id) v = v->next;
  return v;
}
static void forget(ApxWeb *w, uint32_t id) {  // 0: all
  pthread_mutex_lock(&w->lock);
  for (View **at = &w->views; *at;) {
    View *v = *at;
    if (id && v->id != id) { at = &v->next; continue; }
    *at = v->next;
    unmap(v->map);
    free(v);
  }
  pthread_mutex_unlock(&w->lock);
}
static void release(ApxWeb *w) {
  if (__atomic_sub_fetch(&w->refs, 1, __ATOMIC_ACQ_REL)) return;
  forget(w, 0);
  for (Waiting *q = w->first, *next; q; q = next) { next = q->next; free(q->out.p); free(q); }
  free_list(w->arguments); free_list(w->languages); free_list(w->schemes);
  free(w->agent);
  pthread_mutex_destroy(&w->out);
  pthread_mutex_destroy(&w->lock);
  free(w);
}
static void send_done(ApxWeb *w, uint32_t view, int index, uint32_t generation) {
  ApxWebOut o = apxweb_begin(APXWEB_FRAME_DONE, view, 0);
  apxweb_put_u32(&o, (uint32_t)index);
  apxweb_put_u32(&o, generation);
  pthread_mutex_lock(&w->out);
  if (w->runs) apxweb_send(&w->client, &o, -1); else free(o.p);
  pthread_mutex_unlock(&w->out);
}
// `out` is held. The memory of the size before stays while a picture of it is still shown.
static bool resize(ApxWeb *w, uint32_t id, uint32_t wide, uint32_t high, double scale) {
  Map *m = calloc(1, sizeof *m);
  m->refs = 1;
  m->p.fd = -1;
  pthread_mutex_lock(&w->lock);
  View *v = view_of(w, id);
  if (!v) {
    v = calloc(1, sizeof *v);
    *v = (View){.id = id, .next = w->views};
    w->views = v;
  }
  m->p.generation = v->generation;
  pthread_mutex_unlock(&w->lock);
  bool ok = apxweb_size(&w->client, id, &m->p, wide, high, scale);
  pthread_mutex_lock(&w->lock);
  v = view_of(w, id);
  if (v) {
    unmap(v->map);
    *v = (View){id, m->p.generation, m, -1, -1, v->next};
  } else {
    unmap(m);
    ok = false;
  }
  pthread_mutex_unlock(&w->lock);
  return ok;
}
// What was asked for while the program started goes first.
static void begin(ApxWeb *w) {
  pthread_mutex_lock(&w->out);
  if (atomic_load(&w->quits)) w->client.asked_to_quit = true;
  for (Waiting *q = w->first, *next; q; q = next) {
    next = q->next;
    if (q->out.p) apxweb_send(&w->client, &q->out, -1); else resize(w, q->view, q->wide, q->high, q->scale);
    free(q);
  }
  w->first = NULL;
  w->last = &w->first;
  w->runs = true;
  pthread_mutex_unlock(&w->out);
}
static void hear(ApxWeb *w, ApxWebMessage *m) {
  const uint8_t *fields = m->in.at;
  size_t n = (size_t)(m->in.end - m->in.at);
  if (m->op == APXWEB_PONG) return;
  if (m->op == APXWEB_FRAME) {
    ApxWebFrame f;
    int old = -1;
    uint32_t generation = 0;
    pthread_mutex_lock(&w->lock);
    View *v = view_of(w, m->view);
    bool fine = v && v->map && apxweb_frame(&w->client, &v->map->p, m, &f);
    if (fine) {
      if (v->newest != v->shown && v->newest >= 0) old = v->newest;  // nobody has looked at that one
      generation = v->generation;
      v->newest = (int)f.index;
    }
    pthread_mutex_unlock(&w->lock);
    if (!fine) return;
    if (old >= 0 && old != (int)f.index) send_done(w, m->view, old, generation);
  } else if (m->op == APXWEB_GAP) {
    ApxWebIn in = m->in;
    ApxWebText t = apxweb_text(&in);
    char text[256];
    snprintf(text, sizeof text, "WKWebView: %.*s", (int)(t.n < 200 ? t.n : 200), t.p);
    for (char *p = text; *p; p++) if ((uint8_t)*p < 32 || *p == 127) *p = '?';
    apx_gap(text);
    return;
  } else if (m->op == APXWEB_ERROR) {
    ApxWebIn in = m->in;
    unsigned op = apxweb_u32(&in);
    ApxWebText t = apxweb_text(&in);
    char text[256];
    snprintf(text, sizeof text, "the web engine could not do %s: %.*s", apxweb_name(op), (int)(t.n < 180 ? t.n : 180), t.p);
    for (char *p = text; *p; p++) if ((uint8_t)*p < 32 || *p == 127) *p = '?';
    apx_log(text);
  }
  w->said(w->ctx, m->op, m->view, m->id, fields, n);
}
// Two engines must not have one storage folder: what the first writes at its end, cookies for one, the second would not see.
static pthread_mutex_t storing = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t stored = PTHREAD_COND_INITIALIZER;
static struct Storage { const char *folder; struct Storage *next; } *storages;
static const char *storage_of(ApxWeb *w) {
  for (char **a = w->arguments; *a; a++) if (!strcmp(*a, "--storage")) return a[1];
  return NULL;
}
static bool in_use(const char *folder) {
  for (struct Storage *o = storages; o; o = o->next) if (!strcmp(o->folder, folder)) return true;
  return false;
}
static void take_storage(struct Storage *s) {
  if (!s->folder) return;
  pthread_mutex_lock(&storing);
  while (in_use(s->folder)) pthread_cond_wait(&stored, &storing);
  s->next = storages;
  storages = s;
  pthread_mutex_unlock(&storing);
}
static void give_storage(struct Storage *s) {
  if (!s->folder) return;
  pthread_mutex_lock(&storing);
  for (struct Storage **at = &storages; *at; at = &(*at)->next) if (*at == s) { *at = s->next; break; }
  pthread_cond_broadcast(&stored);
  pthread_mutex_unlock(&storing);
}
// What the engine's program writes in the terminal, as lines of the log. A page can have a hand in it, so it has an end.
// No FILE: exit() waits for the lock of each, which who reads from it holds.
static void word(char *line, int *left) {
  // What is so by the way it is built in: no certificates of its own, no folder for fonts to keep, no video
  static const char *const known[] = {"GLib-Net-WARNING", "Fontconfig error: No writable cache", "/fontconfig", "GStreamer element"};
  for (size_t i = 0; i < sizeof known / sizeof *known; i++) if (strstr(line, known[i])) return;
  if (strspn(line, " \t\r") == strlen(line) || --*left < 0) return;
  char text[300];
  snprintf(text, sizeof text, "the web engine says: %s", line);
  for (char *c = text; *c; c++) if ((uint8_t)*c < 32 || *c == 127) *c = '?';
  apx_log(text);
}
static void listen_to_words(void *p) {
  int fd = (int)(intptr_t)p, left = 200;
  char line[1024], some[512];
  size_t n = 0;
  for (ssize_t got; (got = read(fd, some, sizeof some)) > 0 || (got < 0 && errno == EINTR);)
    for (ssize_t i = 0; i < got; i++) {
      if (some[i] != '\n') { if (n < sizeof line - 1) line[n++] = some[i] ? some[i] : ' '; continue; }
      line[n] = 0;
      n = 0;
      word(line, &left);
    }
  close(fd);
}
static void run(void *p) {
  ApxWeb *w = p;
  ApxWebClient *c = &w->client;
  struct Storage storage = {storage_of(w), NULL};
  take_storage(&storage);
  if (atomic_load(&w->quits)) {
    pthread_mutex_lock(&w->out);
    w->runs = false;
    w->over = true;
    pthread_mutex_unlock(&w->out);
    give_storage(&storage);
    static const char quit[] = "the web engine has quit";
    w->said(w->ctx, 0, 0, 1, (const uint8_t *)quit, sizeof quit - 1);
    release(w);
    return;
  }
  int words[2] = {-1, -1};
  if (!pipe2(words, O_CLOEXEC)) apx_worker(listen_to_words, (void *)(intptr_t)words[0]);
  bool started = apxweb_start(c, w->plugin->path, (const char *const *)w->arguments, w->agent, (const char *const *)w->languages, (const char *const *)w->schemes, words[1], 60);
  if (words[1] >= 0) close(words[1]);
  if (started) {
    char text[200];
    unsigned s = c->sandbox;
    snprintf(text, sizeof text, "the web engine runs: %s; walls: %s%s%s%s%s%s", c->version, s ? "" : "NONE", s & APXWEB_SANDBOX_FILES ? "files " : "",
             s & APXWEB_SANDBOX_TCP ? "TCP " : "", s & APXWEB_SANDBOX_CALLS ? "calls " : "", s & APXWEB_SANDBOX_NETWORK ? "network " : "", s & APXWEB_SANDBOX_SIGNALS ? "signals" : "");
    apx_log(text);
    apx_plugin_opened(w->plugin);
    begin(w);
    ApxWebMessage m;
    for (int quiet = 0, got; (got = apxweb_receive(c, &m, QUIET)) >= 0;) {
      if (got) { quiet = 0; hear(w, &m); continue; }
      // Counted, not timed: a process that was stopped for an hour has not waited
      if (++quiet == ROUNDS) apxweb_kill(c, APXWEB_HANGS, "the web engine did not answer for 20 seconds, and was ended");
      else if (quiet == QUITTING && atomic_load(&w->quits)) apxweb_kill(c, APXWEB_HANGS, "the web engine did not quit, and was ended");
      else apxweb_ping(c);
    }
  }
  pthread_mutex_lock(&w->out);
  w->runs = false;
  w->over = true;
  pthread_mutex_unlock(&w->out);
  apxweb_stop(c, 0);
  give_storage(&storage);
  if (c->state != APXWEB_HAS_QUIT) apx_log(c->why);
  if (c->state == APXWEB_NOT_STARTED || c->state == APXWEB_OTHER_API) {
    char text[300];
    snprintf(text, sizeof text, "web pages (%s)", c->why);
    apx_gap(text);
  }
  w->said(w->ctx, 0, 0, c->state == APXWEB_HAS_QUIT, (const uint8_t *)c->why, strlen(c->why));
  release(w);
}

int apx_web_there(void) { return apx_plugin_for(APX_CAP_WEB_ENGINE) != NULL; }
void apx_web_missing(void) { apx_plugin_gap(APX_CAP_WEB_ENGINE); }
ApxWeb *apx_web_start(const char *const *arguments, const char *agent, const char *const *languages, const char *const *schemes, apx_web_said said, void *ctx) {
  const ApxPlugin *p = apx_plugin_for(APX_CAP_WEB_ENGINE);
  if (!p) return NULL;
  ApxWeb *w = calloc(1, sizeof *w);
  *w = (ApxWeb){.refs = 2, .plugin = p, .arguments = copy_list(arguments), .languages = copy_list(languages), .schemes = copy_list(schemes),
                .agent = strdup(agent ? agent : ""), .said = said, .ctx = ctx};
  w->last = &w->first;
  pthread_mutex_init(&w->out, NULL);
  pthread_mutex_init(&w->lock, NULL);
  apx_worker(run, w);
  return w;
}
static int wait_in_line(ApxWeb *w, Waiting q) {  // `out` is held
  if (w->over) { free(q.out.p); return 0; }
  Waiting *own = malloc(sizeof *own);
  *own = q;
  *w->last = own;
  w->last = &own->next;
  return 1;
}
int apx_web_send(ApxWeb *w, uint8_t *message, size_t n) {
  ApxWebOut o = {message, n, n};
  uint16_t op = 0;
  uint32_t view = 0;
  if (n >= APXWEB_HEAD) { memcpy(&op, message + 4, 2); memcpy(&view, message + 6, 4); }
  if (op == APXWEB_QUIT) atomic_store(&w->quits, true);
  pthread_mutex_lock(&w->out);
  if (op == APXWEB_QUIT && w->runs) w->client.asked_to_quit = true;
  int ok = w->runs ? apxweb_send(&w->client, &o, -1) : wait_in_line(w, (Waiting){.out = o});
  pthread_mutex_unlock(&w->out);
  if (op == APXWEB_CLOSE) forget(w, view);
  return ok;
}
int apx_web_size(ApxWeb *w, uint32_t view, uint32_t wide, uint32_t high, double scale) {
  if (!apxweb_picture_bytes(wide, high, scale)) return 0;
  pthread_mutex_lock(&w->out);
  int ok = w->runs ? resize(w, view, wide, high, scale) : wait_in_line(w, (Waiting){.view = view, .wide = wide, .high = high, .scale = scale});
  pthread_mutex_unlock(&w->out);
  return ok;
}
int apx_web_picture(ApxWeb *w, uint32_t view, ApxWebPicture *out) {
  int old = -1;
  uint32_t generation = 0;
  pthread_mutex_lock(&w->lock);
  View *v = view_of(w, view);
  bool any = v && v->map && v->map->p.memory && v->newest >= 0 && v->newest != v->shown;
  if (any) {
    old = v->shown;
    v->shown = v->newest;
    generation = v->generation;
    const ApxWebPictures *p = &v->map->p;
    __atomic_add_fetch(&v->map->refs, 1, __ATOMIC_RELAXED);
    *out = (ApxWebPicture){v->map, p->memory + (size_t)p->width * p->height * 4 * (size_t)v->shown, (int)p->width, (int)p->height, p->scale};
  }
  pthread_mutex_unlock(&w->lock);
  if (old >= 0) send_done(w, view, old, generation);
  return any;
}
void apx_web_picture_done(void *keep) { unmap(keep); }
void apx_web_stop(ApxWeb *w) {
  ApxWebOut o = apxweb_begin(APXWEB_QUIT, 0, 0);
  apxweb_end(&o);
  apx_web_send(w, o.p, o.n);
  release(w);
}
