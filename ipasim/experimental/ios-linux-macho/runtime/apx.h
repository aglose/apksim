// Services the ELF host gives the Mach-O frameworks (frameworks/), and the few entry points the host calls back.
// Included by both sides. Rules for anything that crosses this boundary:
//   - no variadic functions: Darwin arm64 passes variadic arguments on the stack, Linux in registers;
//   - no bool/char/short return values: Darwin callers expect them extended to 32 bits, so return int;
//   - callbacks into Mach-O code take int for BOOL, for the same reason.
#ifndef APX_H
#define APX_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// ---- Log and gaps ----
void apx_log(const char *line);  // one line to stderr, prefixed
// Something an app used that is not implemented. Logged once per name and listed by the `gaps` control command, which
// the app tests assert on: call it rather than silently doing nothing.
void apx_gap(const char *what);
long apx_gap_uses(char *last, size_t cap);  // how often a gap was met, each time it was, and which one last
// Work for the graphics processor begins (1) and has ended with its handlers (-1): `settle` waits for it, as what it draws is not on the
// screen before. Any thread.
void apx_drawing(int by);
// How often work was done that costs something, for the control command `counts`: a test asserts with it that a screen at rest does none, and
// that a change does no more than it has to. Any thread.
#define APX_COUNTS(X) \
  X(bodies)    /* a body or a modifier's body of SwiftUI was run */ \
  X(measured)  /* a node of SwiftUI worked out its size */ \
  X(placed)    /* a node of SwiftUI placed what is in it */ \
  X(turns)     /* rounds of a SwiftUI host */ \
  X(preferences) /* nodes that were asked for a preference */ \
  X(commits)   /* of the layers */ \
  X(layouts)   /* layoutSublayers of a layer that asked for it */ \
  X(displays)  /* a layer's own picture was drawn */ \
  X(texts)     /* a text was measured letter by letter and broken into lines */ \
  X(symbols)   /* a system symbol was drawn */ \
  X(pictures)  /* a PNG, a JPEG or a picture of an asset catalog was decoded */ \
  X(catalogs)  /* an asset catalog was opened */ \
  X(blurs)     /* of a picture or a shadow */ \
  X(frames)    /* the whole screen was drawn */
enum {
#define APX_COUNT_(name) APX_COUNT_##name,
  APX_COUNTS(APX_COUNT_)
#undef APX_COUNT_
  APX_COUNT_KINDS
};
void apx_count(int what);
// "Image`symbol + offset" of a code address, for call stacks.
// A function of a framework that is a library of its own (build.py's PARTS), "_Name"; NULL when it is not loaded and need not be.
void *apx_kit_part_symbol(const char *part, const char *symbol, int load);
void apx_symbolize(const void *pc, char *out, size_t cap);

// ---- Launch parameters ----
// Keys: bundlePath, bundleId, execName, dataDir (the app container: Documents, Library, tmp), locale, timezone,
// appearance (dark|light), proxy (host:port), caCert (PEM path), noNetwork ("1"), fontsDir. NULL when not set.
const char *apx_param(const char *key);
void apx_set_param(const char *key, const char *value);

// ---- The app under test (uitest.c), of the process that runs UI tests ----
const char *apx_target_id(int index);  // primary at 0, then each --xcui-app, NULL past the last
char *apx_target_launch(int index, const char *const *arguments, const char *const *variables, double seconds);
char *apx_target_command(const char *command, double seconds);
int apx_target_running(int *status);
void apx_target_end(void);
void apx_target_option(const char *name, const char *value);  // of every launch from now on

// ---- The results of tests (results.c) ----
// In the order in which it happens, on the main thread but for the issues. All text is as it has to be in XML.
typedef struct ApxCase ApxCase;
int apx_report_to(const char *path, const char *suite);  // path: of the JUnit file, or NULL. 0, or errno
ApxCase *apx_report_begin(const char *cls, const char *name);
void apx_report_issue(ApxCase *c, int error, const char *xml);
void apx_report_end(ApxCase *c, double seconds, const char *skipped, int keep);  // keep: it goes into the report
int apx_report_write(const char *ended);  // 0: it cannot be written. ended: see results.c

// ---- Clock, main run loop ----
double apx_now(void);  // monotonic seconds
// The date, which clock_gettime(CLOCK_REALTIME) and all that is made of it tell, may be one that a test chose (runtime/clock.c). A wait in a
// framework counts on apx_now(), never on the date: that may stand still.
int apx_clock_stands(void);     // 1: the date is frozen
double apx_real_time(void);     // seconds since 1970 on the machine's own clock, for what has to do with the world outside
void apx_clock_observe(void (*fn)(double by));  // fn on the main thread after every change, with the seconds that the date jumped. One
int apx_is_main_thread(void);
typedef void (*apx_fn)(void *ctx);
void apx_main_async(apx_fn fn, void *ctx);  // any thread; same FIFO as dispatch_async(dispatch_get_main_queue())
// Main-loop timer. fire_at is on apx_now()'s clock; interval 0 fires once. Runs on the main thread.
typedef struct ApxTimer ApxTimer;
ApxTimer *apx_timer_start(double fire_at, double interval, apx_fn fn, void *ctx);
// One that comes once, when the app's date is `ns` since 1970: not while that stands still, and at once when it is set past it.
ApxTimer *apx_timer_start_at_date(int64_t ns, apx_fn fn, void *ctx);
void apx_timer_stop(ApxTimer *t);  // main thread; safe inside its own callback
// Runs main-loop work until apx_now() >= until (or, with once != 0, until one source was handled). Re-entrant.
// Returns the number of sources handled.
int apx_run_loop(double until, int once);
void apx_run_loop_wake(void);
// Ends the outermost apx_run_loop_forever and the process.
void apx_run_loop_forever(void);
void apx_exit(int code, const char *why);
void apx_crash_message(const char *why);  // what an abort() that follows is reported as; keeps the pointer

// ---- UIKit's side, called by the host on the main thread ----
typedef struct {
  // One control command this runner does not handle itself (runtime/main.c). Returns a malloc'd reply (may contain
  // newlines; the server folds them), or NULL when the command is unknown.
  char *(*command)(const char *raw, int argc, char **argv);
  // Lays out and draws the windows into premultiplied BGRA (cairo ARGB32), device pixels.
  void (*render)(uint8_t *pixels, int width, int height, int stride);
  int (*needs_render)(void);  // 1: something changed since the last render; 2: only an endless animation (a spinner) moved
  int (*busy)(void);          // an animation, a gesture or a transition is running (for `settle`)
  void (*screen_size)(int *width, int *height, double *scale);  // current device pixels, after rotation
  void (*commit)(void);       // takes in what has changed, as `render` does first
  void (*seen)(void);         // `needs_render` begins anew, though nothing was painted
  int (*late)(void);          // what was painted last lacks what was still being made then (a film's picture)
} ApxUI;
void apx_ui_register(const ApxUI *ui);

// ---- Text (runtime/gfx.c): FreeType shapes and metrics, drawn into a cairo context ----
typedef struct ApxFont ApxFont;  // immortal, cached by its key
// weight 100..900 (400 regular, 700 bold). family NULL = the system font (Inter), "monospace" = the mono system font.
// After a newline the family may go on with "stretch=0.84 vary=wght=350,opsz=20 feature=zero=1 feature=ss01=1": a width, a variable font's axes (fonts
// of files only) and OpenType features.
ApxFont *apx_font(const char *family, int weight, int italic);
// out: ascent, descent (positive), leading, capHeight, xHeight, for the size in points.
void apx_font_metrics(ApxFont *font, double size, double out[5]);
// A table of the font's file by its tag, to be freed; NULL when it has none. tag 0: the tags themselves, as uint32_t.
void *apx_font_table(ApxFont *font, uint32_t tag, size_t *size);
// Width of UTF-16 text on one line; advances (n entries, 0 for the 2nd half of a pair and for combining marks) optional.
double apx_text_width(ApxFont *font, double size, const uint16_t *text, size_t n, double *advances);
// Draws with cr's current source; (x, baseline) in user space.
void apx_text_draw(void *cr, ApxFont *font, double size, const uint16_t *text, size_t n, double x, double baseline);

// ---- Images (runtime/gfx.c) ----
// PNG/JPEG bytes to a new cairo ARGB32 image surface, or NULL.
void *apx_image_decode(const uint8_t *bytes, size_t len);
uint8_t *apx_jpeg_numbers(const uint8_t *bytes, size_t len, size_t most, int size[2], int *each);
// The same of JPEG 2000 (jp2.c). `each`: how many are wanted for a pixel, 0 when that is not known; then how many there are. `indexes`: they
// are places in a table that the caller has, so the file's own is not used. `bits`: those that count in each number, 8 or fewer. `alpha`: one for each pixel, 0 to 255, or NULL; both are
// for the caller to free.
uint8_t *apx_jp2_numbers(const uint8_t *bytes, size_t len, size_t most, int indexes, int size[2], int *each, int *bits, uint8_t **alpha);
// Textures (blocks.c) as rows of RGBA8, `stride` bytes apart. ASTC: blocks of bw x bh, `row` bytes from one row of them to the next. 1: some are of the HDR kind,
// and have the colour of an error.
int apx_astc_decode(const uint8_t *blocks, size_t row, int bw, int bh, int width, int height, int srgb, uint8_t *rgba, size_t stride);
void apx_astc_decode_half(const uint8_t *blocks, size_t row, int bw, int bh, int width, int height, uint8_t *rgba, size_t stride);  // as four half floats, HDR too
// PVRTC with four bits for a pixel, or two; of a format without alpha it is opaque, whatever its words say. The size of its data, 0 when a side is no power of two.
size_t apx_pvrtc_size(int width, int height, int two);
void apx_pvrtc_decode(const uint8_t *data, int width, int height, int two, int opaque, uint8_t *rgba, size_t stride);
// The same as apx_image_decode for a PNG of w by h as RGBA that is not premultiplied, so without what multiplying rounds away. 0: failed.
int apx_png_straight(const uint8_t *bytes, size_t len, uint8_t *rgba, size_t w, size_t h);
int apx_chinese_compare(const uint16_t *a, int an, const uint16_t *b, int bn);  // by pinyin: -1, 0, 1, or 2 without ICU
// A WebP picture (webp.c), its bare chunks, into width x height straight BGRA; 0 = it is broken or of another size.
int apx_webp_read(const uint8_t *bytes, size_t len, int width, int height, uint8_t *bgra);
// Malloc'd PNG/JPEG bytes of a cairo ARGB32 surface; *len set. quality 1..100.
uint8_t *apx_image_encode_png(void *surface, size_t *len);
uint8_t *apx_image_encode_jpeg(void *surface, int quality, size_t *len);

// ---- Films (runtime/media.c, the plugin "video") ----
// The table of media_decoder.h, from the plugin, which the first call opens; NULL without one, after a gap that names it. Any thread.
const struct ApxMediaDecoder *apx_media_decoder(void);
// Playback of interleaved stereo, signed 16-bit at 48 kHz. One worker owns a handle.
void *apx_sound_open(void);
int apx_sound_write(void *pcm, const int16_t *samples, int frames);
void apx_sound_close(void *pcm, int finished);
// Seconds that a picture of the screen may wait for a film's: a `shot` is to show the right one, what is streamed shows the newest there is, 0.
double apx_render_patience(void);

// ---- HTTP(S) (runtime/net.c, libcurl) ----
// Certificates (DER, one after the other, the own one first) and the private key of that one (DER). count 0: nobody.
typedef struct {
  const uint8_t *certificates, *key;
  const size_t *lengths;
  int count;
  size_t key_len;
} ApxIdentity;
typedef struct {
  const char *method, *url;
  const char *const *headers;  // "Name: value", NULL-terminated
  const uint8_t *body;
  size_t body_len;
  double timeout;  // seconds, 0 = 60
  int follow_redirects;
} ApxHttpRequest;
typedef struct {
  int status;           // 0 when no response arrived
  int error;            // 0, or an NSURLError code (-1001 timed out, -1003 no host, -1004 refused, -1009 offline...)
  char *error_text;
  char *final_url;
  char *headers;        // last response's header lines, "\n"-separated
  uint8_t *body;
  size_t body_len;
} ApxHttpResponse;
// Blocking: call from a worker thread. *cancel (may be NULL) polled during the transfer. Free with apx_http_free.
ApxHttpResponse *apx_http(const ApxHttpRequest *req, volatile int *cancel);
void apx_http_free(ApxHttpResponse *r);
// The same in pieces. Every callback runs on the calling thread and may block (that holds the transfer up without
// timing it out); one that returns other than 0 ends the transfer with -999. All but ctx may be NULL.
typedef struct {
  void *ctx;
  int64_t (*read)(void *ctx, uint8_t *to, size_t max);  // the body, when the request has none: 0 at its end, -1 failed
  int64_t read_len;                                     // its length, or -1 when it is not known
  int (*sent)(void *ctx, int64_t sent, int64_t total);  // body bytes so far; total -1 when not known
  // A new TLS connection whose certificate was verified, before anything is sent: what the server sent as PEM, its own
  // certificate first. The rest is a claim: apx_trust_check finds the path. After an answer other than 0 the connection
  // is not used again.
  int (*trust)(void *ctx, const char *const *pem, int count);
  // The server asks who this is, after `trust` was asked about it: `names` are the authorities (DER) that it takes certificates of. Fills *own, whose
  // memory has to stay until the request has ended, or leaves it to go on without. An answer other than 0 ends the connection.
  int (*identity)(void *ctx, const uint8_t *const *names, const size_t *lengths, int count, ApxIdentity *own);
  int unverified;   // 1: the certificate is not checked: trust, which must be there, is all that keeps a connection out
  // The response's header lines, "\n"-separated, the status line first.
  int (*response)(void *ctx, int status, const char *headers);
  int (*data)(void *ctx, const uint8_t *bytes, size_t n);  // decoded (gzip and so on)
  double resource_timeout;                                 // seconds for all of it, 0 = none
  const char *proxy;                                       // host:port, used when there is no launch parameter for one
  const char *user, *password;                             // for digest authentication
  int64_t connections;                                     // only requests with the same number share open connections
} ApxHttpStream;
// 0, or the NSURLError code. text (may be NULL) gets a message to log.
int apx_http_stream(const ApxHttpRequest *req, const ApxHttpStream *stream, volatile int *cancel, char *text, size_t cap);
// TLS over a connected socket, which stays the caller's. verify: 0 no, 1 the certificates, 2 also that they are peer's.
// chain is called with what the server sent. NULL on a failure: *error is the NSURLError code. send and recv: bytes, 0 at the end, -1 not now, -2 lost.
typedef struct ApxTls ApxTls;
ApxTls *apx_tls_open(int fd, const char *peer, int verify, int timeout_ms, void (*chain)(void *ctx, const char *const *pem, int count), void *ctx, int *error);
ApxTls *apx_tls_open_as(const ApxIdentity *own, int fd, const char *peer, int verify, int timeout_ms, void (*chain)(void *ctx, const char *const *pem, int count), void *ctx, int *error);
ApxTls *apx_tls_accept(const ApxIdentity *own, int fd, int timeout_ms);  // the server's side; NULL: no such identity, or no handshake
long apx_tls_send(ApxTls *tls, const void *bytes, size_t n);
long apx_tls_recv(ApxTls *tls, void *bytes, size_t n);
void apx_tls_close(ApxTls *tls);
int apx_tls_socket(ApxTls *tls);
// A web socket (websocket.h): connects as apx_http_stream does, sends the handshake with req's headers and tells `response` of the answer.
// The connection when that was a proper 101; its bytes are frames. NULL otherwise: *error is -1011 for any other answer.
ApxTls *apx_ws_open(const ApxHttpRequest *req, const ApxHttpStream *stream, volatile int *cancel, char *text, size_t cap, int *error);
void apx_worker(apx_fn fn, void *ctx);  // fn on a new thread
int apx_pipe(int fd[2]);  // pipe, closed on exec
int apx_fd_wait(int fd, int writing, int timeout_ms);  // poll: 1 when it can be read (or written) or has ended, 0 not yet, -1

// ---- Web pages (runtime/webengine.c): the engine of the plugin `web`, a program of its own ----
// webengine/protocol.h has the messages. Every message that comes has been checked against it, its fields fit; what they say is another program's word.
typedef struct ApxWeb ApxWeb;
// On the engine's own thread, which hears nothing else meanwhile. The fields are gone after the call. The last one has op 0: the engine has ended,
// id says whether as it was asked to, and the fields are a sentence that says how.
typedef void (*apx_web_said)(void *ctx, int op, uint32_t view, uint64_t id, const uint8_t *fields, size_t n);
int apx_web_there(void);      // the plugin was named for this launch
void apx_web_missing(void);   // the gap that names it
// NULL without the plugin. It starts later, on its thread; what is sent before waits for it. Lists end with NULL.
ApxWeb *apx_web_start(const char *const *arguments, const char *agent, const char *const *languages, const char *const *schemes, apx_web_said said, void *ctx);
int apx_web_send(ApxWeb *w, uint8_t *message, size_t n);  // one that apxweb_begin began: it is freed. 0: the engine has ended. Any thread
int apx_web_size(ApxWeb *w, uint32_t view, uint32_t wide, uint32_t high, double scale);  // points; memory for its pictures
// The newest picture of a view, premultiplied BGRA, if there is one since the last call: its FRAME comes to `said` first. The engine draws the
// one after it into the picture before, so that must not be shown any more. The memory stays until apx_web_picture_done(keep).
typedef struct { void *keep; uint8_t *pixels; int width, height; double scale; } ApxWebPicture;
int apx_web_picture(ApxWeb *w, uint32_t view, ApxWebPicture *out);
void apx_web_picture_done(void *keep);  // any thread
void apx_web_stop(ApxWeb *w);  // asks it to quit; w is the caller's no more. Once, also after its end

// ---- Certificates (runtime/trust.c, libcrypto) ----
enum { APX_TRUST_CHAIN = 16 };
enum { APX_TRUST_ANY, APX_TRUST_CLIENT, APX_TRUST_SERVER };  // what the first certificate has to be for
typedef struct {
  const uint8_t *certificates, *anchors;  // DER, one after the other, the server's own first
  const size_t *lengths, *anchor_lengths;
  int count, anchor_count, system, purpose;  // system: its CAs count too
  const char *host;                          // NULL: any
  double when;                               // seconds since 1970
} ApxTrust;
// What can be wrong, as bits: libcrypto's X509_V_ERR_* and, from 120 on, what only Apple asks for. Those of the first
// certificate and those of the ones above it. UNKNOWN: it could not be checked, so there may be anything.
enum { APX_TRUST_NO_PURPOSE = 120, APX_TRUST_TOO_LONG = 121, APX_TRUST_UNKNOWN = 122 };
typedef struct { uint64_t own[2], above[2]; } ApxTrustErrors;
typedef struct {
  ApxTrustErrors errors;
  // The path that was built from the first certificate, as far as each was signed by the next; free(certificates).
  uint8_t *certificates;
  size_t lengths[APX_TRUST_CHAIN];
  int count;
} ApxTrustPath;
int apx_trust_check(const ApxTrust *trust, ApxTrustPath *path);  // 0: no libcrypto here

// ---- Regular expressions (runtime/regex.c, PCRE2) ----
typedef struct ApxRegex ApxRegex;  // may be used by several threads at once
enum {
  APX_REGEX_CASELESS = 1, APX_REGEX_COMMENTS = 2, APX_REGEX_LITERAL = 4, APX_REGEX_DOTALL = 8, APX_REGEX_MULTILINE = 16,
  APX_REGEX_UNIX_LINES = 32, APX_REGEX_ANCHORED = 1, APX_REGEX_NO_ANCHORING_BOUNDS = 2, APX_REGEX_TRANSPARENT = 4
};
ApxRegex *apx_regex_compile(const uint16_t *pattern, size_t n, int options);  // NULL when the pattern is wrong
void apx_regex_free(ApxRegex *r);
int apx_regex_groups(const ApxRegex *r);
int apx_regex_group_number(const ApxRegex *r, const uint16_t *name, size_t n);  // -1 when there is none of that name
// The first match in s[from, to) that starts at `at` or later; len is the whole string's length. Fills ranges with
// 2 * (groups + 1) offsets into s, SIZE_MAX for a group that took no part. 1 matched, 0 none, -1 gave up (backtracking).
int apx_regex_match(const ApxRegex *r, const uint16_t *s, size_t len, size_t from, size_t to, size_t at, int options, size_t *ranges);

// ---- Compression. A step advances the cursors and returns -1 on error, 0 for more, 1 at the end. ----
void *apx_codec_new(int encode, int brotli);
int apx_codec_process(void *state, const uint8_t **src, size_t *src_size, uint8_t **dst, size_t *dst_size, int final);
void apx_codec_free(void *state);
void *apx_lz4_new(int encode);
int apx_lz4_process(void *state, const uint8_t **src, size_t *src_size, uint8_t **dst, size_t *dst_size, int final);
void apx_lz4_free(void *state);
size_t apx_lz4_raw(int encode, uint8_t *dst, size_t cap, const uint8_t *src, size_t n);

// ---- OpenGL ES (runtime/gles.c): contexts of Mesa's software renderer, which the first one opens ----
// api 2 or 3; NULL, with a gap, when the library is not installed or the version is another. The gl functions are names of their own.
void *apx_gl_create(int api, void *share);
int apx_gl_make_current(void *context);  // on this thread; NULL for none. 0: failed
void apx_gl_destroy(void *context);      // current on no thread
// Told of every texture that becomes (or, 0, ceases to be) the picture of the framebuffer that is drawn to, of each framebuffer that is bound
// for drawing, and of glFlush and glFinish, with the framebuffer that is bound then.
enum { APX_GL_ATTACHED, APX_GL_BOUND, APX_GL_FLUSHED };
typedef void (*ApxGlWatch)(int what, unsigned framebuffer, unsigned attachment, unsigned texture);
void apx_gl_set_watch(ApxGlWatch watch);

// ---- Runtime extras (runtime/objc.c), beyond <objc/runtime.h> ----
// Extra bytes after the ivars of an instance made with class_createInstance(cls, extra).
void *apx_extra_bytes(void *obj);
// Marks a class whose instances are constant data in an image and must never be retained, released or freed.
void apx_class_set_immortal(void *cls);

#ifdef __cplusplus
}
#endif
#endif
