// What the runner and the web engine's helper say to each other. Both sides include this file; tests/wire.py reads the table below from it.
//
// One stream socket. A message: u32 length of what follows, u16 op, u32 view, u64 id, then the fields of the op, little-endian. The format of the
// fields is part of the table, and apxweb_check() compares a whole message with it before anything looks at a field, on both sides:
//     u  u32      i  i32      q  u64      d  f64, never infinite or NaN      s  text: u32 length, UTF-8 without a zero byte      b  bytes: u32 length, bytes
//     L  list of texts: u32 count, texts      P  the same, in pairs (count is even)      v  a value of JavaScript, see below
// A message that does not fit its format, is longer than APXWEB_LIMIT or goes the wrong way: the other side is broken or hostile, and the
// connection ends. An op that is not in the table is answered with ERROR, so that a newer peer is told and not ignored.
// `view` is a number that the runner chooses (0: the engine itself). `id` ties an answer to its question; whoever asks chooses it.
#ifndef APXWEB_PROTOCOL_H
#define APXWEB_PROTOCOL_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define APXWEB_API 5                    // changes whenever a line of the table, or the meaning of one, does
#define APXWEB_HEAD 18                  // bytes before the fields, with the length itself
#define APXWEB_LIMIT (16u << 20)        // bytes of a message
#define APXWEB_PART (8u << 20)          // bytes of what is cut up in a PIECE or a BODY
#define APXWEB_WHOLE (256u << 20)       // bytes of a page that comes in pieces
#define APXWEB_UPLOAD (48u << 20)       // bytes of the body that a page may send
#define APXWEB_DEPTH 64                 // arrays and dictionaries in one another
#define APXWEB_WINDOW (1u << 20)        // bytes of an answer that the runner may send before the engine has taken them (TAKEN)
#define APXWEB_PIXELS 8192              // pixels of a side of a view
#define APXWEB_PICTURES 2               // pictures in a view's memory, one behind the other

// X(name, number, direction: 'e' to the engine or 'r' to the runner, format)
#define APXWEB_OPS(X) \
    X(START, 1, 'e', "usLL")            /* api, user agent, languages, the app's own schemes */ \
    X(OPEN, 2, 'e', "u")                /* the view whose page opens this one as a window (its POLICY of the kind OPEN is answered next), or 0. It draws after its first SIZE */ \
    X(SIZE, 3, 'e', "uuduq")            /* width, height in points; pixels per point; generation; bytes of memory, whose descriptor comes with it */ \
    X(CLOSE, 4, 'e', "") \
    X(QUIT, 5, 'e', "") \
    X(PING, 6, 'e', "")                 /* PONG with the same id: the helper's loop runs */ \
    X(SCHEMES, 7, 'e', "L")             /* more of the app's own schemes */ \
    X(SETTINGS, 8, 'e', "usd")          /* APXWEB_SETTING_ flags, user agent ("": that of START), smallest size of text */ \
    X(READS, 9, 'e', "s")               /* the folder (or file) that this view's file: pages may read, inside one of --read; "": none, as at the start */ \
    X(LOAD, 10, 'e', "ssPbq")           /* method, address, headers, body; not 0: the body is long and stays with the runner, under this number */ \
    X(LOAD_DATA, 11, 'e', "bsss")       /* contents (what is left of them after PIECE), MIME type, encoding, base address */ \
    X(RELOAD, 12, 'e', "u")             /* 1: without the cache */ \
    X(STOP, 13, 'e', "") \
    X(GO, 14, 'e', "u")                 /* steps in the list, as an i32 */ \
    X(HISTORY, 15, 'e', "")             /* HISTORY_IS */ \
    X(DECIDE, 16, 'e', "uu")            /* answers POLICY: 0 no, 1 yes; for one of the kind OPEN the view that it becomes, which was opened for it, or 0 */ \
    X(PIECE, 17, 'e', "b")              /* the next bytes of the contents of the LOAD_DATA that follows; all together at most APXWEB_WHOLE */ \
    X(RESPOND, 20, 'e', "usPq")         /* answers REQUEST: status, reason, headers, length or ~0; then DATA and END, or FAIL at any time */ \
    X(DATA, 21, 'e', "b") \
    X(END, 22, 'e', "") \
    X(FAIL, 23, 'e', "is")              /* an NSURLError's number, text: comes back in FAILED */ \
    X(EVAL, 30, 'e', "sqssv")           /* world ("": the page's), frame (0: main), source, its address, arguments (a dictionary: an async function's body) */ \
    X(HANDLERS, 31, 'e', "L")           /* all message handlers of the view, three texts each: name, world, "reply" if postMessage gives a promise, or "" */ \
    X(SCRIPT, 32, 'e', "sus")           /* one more user script: world, APXWEB_SCRIPT_ flags, source */ \
    X(SCRIPTS_CLEAR, 33, 'e', "") \
    X(NODES, 34, 'e', "")               /* RESULT with what can be read on the page: [[role, name, value, x, y, w, h, flags, frame], ...] */ \
    X(REPLY, 35, 'e', "usv")            /* answers a MESSAGE that has an id: 0 value, 1 error; the error's text; value */ \
    X(FILTER, 36, 'e', "ss")            /* content rule list: identifier, encoded JSON rules; RESULT if id != 0 */ \
    X(FILTERS_CLEAR, 37, 'e', "")       /* remove all content rule lists from the view */ \
    X(TOUCH, 40, 'e', "uuddu")          /* phase, finger, x, y in points, milliseconds */ \
    X(KEY, 41, 'e', "uuu")              /* 1 down 0 up, X11 keysym, WPE's modifiers */ \
    X(TEXT, 42, 'e', "s")               /* typed into what has the focus */ \
    X(SCROLL, 43, 'e', "dddd")          /* at x, y by dx, dy: RESULT [left over x, left over y, page x, page y] */ \
    X(FRAME_DONE, 50, 'e', "uu")        /* index, generation: that picture may be drawn over */ \
    X(FENCE, 51, 'e', "")               /* FENCED once a picture shows all that scripts have changed until now */ \
    X(VISIBLE, 52, 'e', "u") \
    X(ZOOM, 53, 'e', "d")               /* pageZoom level (1.0 default) */ \
    X(BACKGROUND, 54, 'e', "dddd")      /* default view background RGBA in [0, 1] */ \
    X(DIALOG_ANSWER, 60, 'e', "us")     /* 1 yes, text of a prompt */ \
    X(COOKIES, 61, 'e', "")             /* RESULT [{name, value, domain, path, expires, secure, httpOnly, sameSite}, ...] */ \
    X(COOKIE_SET, 62, 'e', "ssssdu")    /* name, value, domain, path, Unix time it ends at or 0, APXWEB_COOKIE_ flags; RESULT */ \
    X(COOKIE_DELETE, 63, 'e', "sss")    /* name, domain, path; RESULT */ \
    X(SITES, 64, 'e', "u")              /* APXWEB_DATA_ kinds: RESULT [[site's name, kinds that it has kept], ...] */ \
    X(SITES_CLEAR, 65, 'e', "udL")      /* kinds; of the last so many seconds, 0: all; only of these sites, none named: of all; RESULT */ \
    X(READY, 100, 'r', "usus")          /* first message: api, engine and version, APXWEB_SANDBOX_ flags, the same in words */ \
    X(ERROR, 101, 'r', "us")            /* op that could not be done, why */ \
    X(PONG, 102, 'r', "") \
    X(GAP, 103, 'r', "s")               /* what the page wanted and this helper has not */ \
    X(LOAD_STATE, 110, 'r', "us")       /* APXWEB_LOAD_, address */ \
    X(FAILED, 111, 'r', "sis")          /* address, NSURLError's number, text; LOAD_STATE with APXWEB_LOAD_FINISHED follows */ \
    X(STATE, 112, 'r', "ssdu")          /* address, title, progress, 1 loading 2 back 4 forward */ \
    X(HISTORY_IS, 113, 'r', "uL")       /* index of the current one, ~0 if none; three texts each: first address, address, title; the newest title may be empty for some ms after FINISHED, as in STATE */ \
    X(POLICY, 114, 'r', "uuussqsqsus")  /* APXWEB_POLICY_ kind, WPE's navigation type, APXWEB_POLICY_ flags, method, address, source frame, its address,
                                           target frame, its address, status, MIME type */ \
    X(ENDED, 115, 'r', "u")             /* the page's process is gone: 0 crashed, 1 too much memory, 2 ended by us. The view can load again */ \
    X(RESPONSIVE, 116, 'r', "u")        /* 0: the page's process does not answer, 1: it does again */ \
    X(CLOSED, 117, 'r', "")             /* window.close(): the view is the runner's to close */ \
    X(REQUEST, 120, 'r', "sssPbuq")     /* view: 0 if it is not known; scheme, method, address, headers, body (what is left of it after BODY), 1: one of the
                                           app's own schemes; not 0: the body is the one that the runner kept under this number at LOAD */ \
    X(TAKEN, 121, 'r', "u")             /* bytes of the answer that the engine has taken */ \
    X(REQUEST_STOP, 122, 'r', "")       /* nobody waits for the answer any more */ \
    X(BODY, 123, 'r', "b")              /* the next bytes of the body of the REQUEST with this id, which follows; all together at most APXWEB_UPLOAD */ \
    X(RESULT, 130, 'r', "uvsuus")       /* APXWEB_RESULT_, value, the error's text, line, column, address */ \
    X(MESSAGE, 131, 'r', "ssqussv")     /* id: 0, or a REPLY is awaited; handler, world, frame, 1 if it is the main one, its address, its origin, value */ \
    X(TOUCH_UNUSED, 140, 'r', "uudd")   /* a touch that the page has not taken for itself; the runner scrolls with SCROLL */ \
    X(EDITING, 141, 'r', "uuu")         /* 1 if what has the focus takes text, WPE's purpose, WPE's hints */ \
    X(FRAME, 150, 'r', "uuuuuuuuq")     /* index, generation, width, height, damage x, y, w, h in pixels, sequence */ \
    X(FENCED, 151, 'r', "q")            /* sequence of the picture */ \
    X(DIALOG, 160, 'r', "ussquss")      /* 0 alert, 1 confirm, 2 prompt, 3 leave the page?; message, a prompt's text; frame (0: not known), 1 if it is the main one, its address, its origin */ \
    X(COOKIES_CHANGED, 161, 'r', "")

enum {
#define X(name, number, direction, format) APXWEB_##name = number,
    APXWEB_OPS(X)
#undef X
    APXWEB_SETTING_SCRIPT = 1, APXWEB_SETTING_WINDOWS = 2, APXWEB_SETTING_MEDIA = 4,    // the page's own scripts run (at the start: yes); scripts may open windows
                                        // without a touch; media plays without one
    APXWEB_SETTING_FILE_ACCESS = 8, APXWEB_SETTING_UNIVERSAL_ACCESS = 16,               // file: pages may fetch other files within READS, or across origins
    // WPE's numbers for what a site can keep
    APXWEB_DATA_MEMORY_CACHE = 1, APXWEB_DATA_DISK_CACHE = 2, APXWEB_DATA_SESSION = 8, APXWEB_DATA_LOCAL = 16, APXWEB_DATA_DATABASES = 32, APXWEB_DATA_COOKIES = 64,
    APXWEB_DATA_SALT = 128, APXWEB_DATA_WORKERS = 1024, APXWEB_DATA_FETCH_CACHE = 2048,
    APXWEB_SCRIPT_AT_END = 1, APXWEB_SCRIPT_ALL_FRAMES = 2,
    APXWEB_COOKIE_SECURE = 1, APXWEB_COOKIE_HTTP_ONLY = 2, APXWEB_COOKIE_LAX = 4, APXWEB_COOKIE_STRICT = 8,
    APXWEB_SANDBOX_FILES = 1, APXWEB_SANDBOX_TCP = 2, APXWEB_SANDBOX_CALLS = 4, APXWEB_SANDBOX_NETWORK = 8, APXWEB_SANDBOX_SIGNALS = 16,
    APXWEB_LOAD_STARTED = 0, APXWEB_LOAD_REDIRECTED = 1, APXWEB_LOAD_COMMITTED = 2, APXWEB_LOAD_FINISHED = 3,
    APXWEB_POLICY_NAVIGATION = 0, APXWEB_POLICY_WINDOW = 1, APXWEB_POLICY_RESPONSE = 2,
    APXWEB_POLICY_OPEN = 3,             // the page wants a view for its window now, by window.open or after a WINDOW that was let through; its script waits
    // SOURCE and TARGET: the frame is known; TARGET_MAIN: it is the main one; SHOWS: the engine can show the answer's type;
    // ASSUMED: SOURCE and TARGET are what can be seen, but a script could have made it look so: not for a permission. Nothing comes into the main frame
    // that was not asked with TARGET_MAIN: if it turns out later, that question comes then, before the one about the answer (RESPONSE)
    APXWEB_POLICY_GESTURE = 1, APXWEB_POLICY_REDIRECT = 2, APXWEB_POLICY_SOURCE = 4, APXWEB_POLICY_TARGET = 8, APXWEB_POLICY_TARGET_MAIN = 16,
    APXWEB_POLICY_SHOWS = 32, APXWEB_POLICY_ASSUMED = 64,
    APXWEB_RESULT_VALUE = 0, APXWEB_RESULT_EXCEPTION = 1, APXWEB_RESULT_UNSUPPORTED = 2, APXWEB_RESULT_GONE = 3,
    APXWEB_NODE_PRESSABLE = 1, APXWEB_NODE_EDITABLE = 2, APXWEB_NODE_FOCUSED = 4, APXWEB_NODE_DISABLED = 8, APXWEB_NODE_CHECKED = 16,
    APXWEB_NODE_SECURE = 32,
    // Values: one of these bytes, then: f64 (NUMBER; DATE in ms since 1970), a text (TEXT, any character, zero too), u32 count and values
    // (ARRAY), u32 count and pairs of a text and a value (DICTIONARY). Numbers may be NaN or infinite.
    APXWEB_UNDEFINED = 0, APXWEB_NULL, APXWEB_FALSE, APXWEB_TRUE, APXWEB_NUMBER, APXWEB_DATE, APXWEB_TEXT_, APXWEB_ARRAY, APXWEB_DICTIONARY,
};

static inline const char *apxweb_format(unsigned op, char *direction)
{
    switch (op) {
#define X(name, number, d, format) case number: *direction = d; return format;
        APXWEB_OPS(X)
#undef X
    }
    return NULL;
}
static inline const char *apxweb_name(unsigned op)
{
    switch (op) {
#define X(name, number, d, format) case number: return #name;
        APXWEB_OPS(X)
#undef X
    }
    return "?";
}

// Reading: `at` moves; after the first field that does not fit, `bad` stays set and everything reads as empty.
typedef struct { const uint8_t *at, *end; bool bad; } ApxWebIn;
typedef struct { const char *p; uint32_t n; } ApxWebText;       // not terminated

static inline const uint8_t *apxweb_take(ApxWebIn *in, size_t n)
{
    if (in->bad || (size_t)(in->end - in->at) < n) { in->bad = true; return NULL; }
    const uint8_t *p = in->at;
    in->at += n;
    return p;
}
#define APXWEB_READER(name, type) \
    static inline type name(ApxWebIn *in) { type v = 0; const uint8_t *p = apxweb_take(in, sizeof v); if (p) memcpy(&v, p, sizeof v); return v; }
APXWEB_READER(apxweb_u8, uint8_t)
APXWEB_READER(apxweb_u16, uint16_t)
APXWEB_READER(apxweb_u32, uint32_t)
APXWEB_READER(apxweb_u64, uint64_t)
APXWEB_READER(apxweb_f64, double)
#undef APXWEB_READER
static inline ApxWebText apxweb_text(ApxWebIn *in)
{
    uint32_t n = apxweb_u32(in);
    const char *p = (const char *)apxweb_take(in, n);
    return p ? (ApxWebText){ p, n } : (ApxWebText){ "", 0 };
}

static inline bool apxweb_utf8(const uint8_t *s, size_t n, bool zero)
{
    for (size_t i = 0; i < n;) {
        uint8_t c = s[i++];
        if (c < 0x80) { if (!c && !zero) return false; continue; }
        unsigned more = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : 1;
        if (c < 0xC2 || c > 0xF4 || n - i < more) return false;
        uint32_t u = c & (0x3F >> more);
        for (unsigned k = 0; k < more; k++, i++) { if ((s[i] & 0xC0) != 0x80) return false; u = u << 6 | (s[i] & 0x3F); }
        if ((more == 2 && (u < 0x800 || (u >= 0xD800 && u < 0xE000))) || (more == 3 && (u < 0x10000 || u > 0x10FFFF))) return false;
    }
    return true;
}
static inline void apxweb_check_text(ApxWebIn *in, bool zero)
{
    ApxWebText t = apxweb_text(in);
    if (!in->bad && !apxweb_utf8((const uint8_t *)t.p, t.n, zero)) in->bad = true;
}
// Skips one value and sets `bad` if it is not one.
static inline void apxweb_check_value(ApxWebIn *in, int depth)
{
    unsigned tag = apxweb_u8(in);
    if (in->bad) return;
    if (tag <= APXWEB_TRUE) return;
    if (tag == APXWEB_NUMBER || tag == APXWEB_DATE) apxweb_f64(in);
    else if (tag == APXWEB_TEXT_) apxweb_check_text(in, true);
    else if ((tag == APXWEB_ARRAY || tag == APXWEB_DICTIONARY) && depth < APXWEB_DEPTH) {
        for (uint32_t n = apxweb_u32(in); n && !in->bad; n--) {
            if (tag == APXWEB_DICTIONARY) apxweb_check_text(in, true);
            apxweb_check_value(in, depth + 1);
        }
    } else in->bad = true;
}
static inline bool apxweb_is_value(const void *p, size_t n)
{
    ApxWebIn in = { p, (const uint8_t *)p + n, false };
    apxweb_check_value(&in, 0);
    return !in.bad && in.at == in.end;
}

typedef struct { uint16_t op; uint32_t view; uint64_t id; ApxWebIn in; } ApxWebMessage;
enum { APXWEB_MORE = 0, APXWEB_BROKEN = -1 };

// The message at the start of `p`: its size with the length field and *m, APXWEB_MORE if `n` bytes are not all of it, or APXWEB_BROKEN. `to` is who
// reads: 'e' or 'r'. *known is false for an op that the table lacks; its fields are not checked and must not be read.
static inline int64_t apxweb_check(const uint8_t *p, size_t n, char to, ApxWebMessage *m, bool *known)
{
    ApxWebIn head = { p, p + n, false };
    uint32_t length = apxweb_u32(&head);
    if (head.bad) return APXWEB_MORE;
    if (length < APXWEB_HEAD - 4 || length > APXWEB_LIMIT) return APXWEB_BROKEN;
    if (n - 4 < length) return APXWEB_MORE;
    m->op = apxweb_u16(&head); m->view = apxweb_u32(&head); m->id = apxweb_u64(&head);
    m->in = (ApxWebIn){ head.at, p + 4 + length, false };
    char direction = 0;
    const char *format = apxweb_format(m->op, &direction);
    *known = format != NULL;
    if (!format) return 4 + (int64_t)length;
    if (direction != to) return APXWEB_BROKEN;
    ApxWebIn in = m->in;
    for (; *format && !in.bad; format++)
        switch (*format) {
        case 'u': case 'i': apxweb_u32(&in); break;
        case 'q': apxweb_u64(&in); break;
        case 'd': { double d = apxweb_f64(&in); if (!(d - d == 0)) in.bad = true; break; }
        case 's': apxweb_check_text(&in, false); break;
        case 'b': apxweb_text(&in); break;
        case 'v': apxweb_check_value(&in, 0); break;
        case 'L': case 'P': {
            uint32_t count = apxweb_u32(&in);
            if (*format == 'P' && count % 2) in.bad = true;
            while (count-- && !in.bad) apxweb_check_text(&in, false);
        }
        }
    return in.bad || in.at != in.end ? APXWEB_BROKEN : 4 + (int64_t)length;
}

// Writing: a buffer that grows. apxweb_begin() leaves room for the head, apxweb_end() fills in the length and says whether it can be sent.
typedef struct { uint8_t *p; size_t n, room; } ApxWebOut;
static inline void apxweb_put(ApxWebOut *o, const void *p, size_t n)
{
    if (o->room - o->n < n) {
        o->room = (o->n + n) * 2 + 64;
        if (!(o->p = realloc(o->p, o->room))) abort();
    }
    if (n) memcpy(o->p + o->n, p, n);
    o->n += n;
}
static inline void apxweb_put_u8(ApxWebOut *o, uint8_t v) { apxweb_put(o, &v, 1); }
static inline void apxweb_put_u32(ApxWebOut *o, uint32_t v) { apxweb_put(o, &v, 4); }
static inline void apxweb_put_u64(ApxWebOut *o, uint64_t v) { apxweb_put(o, &v, 8); }
static inline void apxweb_put_f64(ApxWebOut *o, double v) { apxweb_put(o, &v, 8); }
static inline void apxweb_put_bytes(ApxWebOut *o, const void *p, size_t n) { apxweb_put_u32(o, (uint32_t)n); apxweb_put(o, p, n); }
static inline void apxweb_put_text(ApxWebOut *o, const char *s) { s = s ? s : ""; apxweb_put_bytes(o, s, strlen(s)); }
static inline ApxWebOut apxweb_begin(unsigned op, uint32_t view, uint64_t id)
{
    ApxWebOut o = { 0 };
    uint16_t op16 = (uint16_t)op;
    apxweb_put_u32(&o, 0); apxweb_put(&o, &op16, 2); apxweb_put_u32(&o, view); apxweb_put_u64(&o, id);
    return o;
}
static inline bool apxweb_end(ApxWebOut *o)
{
    uint32_t length = (uint32_t)(o->n - 4);
    if (o->n - 4 > APXWEB_LIMIT) return false;
    memcpy(o->p, &length, 4);
    return true;
}

// A view's memory: APXWEB_PICTURES pictures of BGRA, premultiplied, rows without a gap. The runner makes it, so that nothing it reads can shrink
// under it. 0 if there can be no such view.
static inline uint32_t apxweb_pixels(uint32_t points, double scale)
{
    double p = points * scale;
    return points && scale > 0 && p >= 1 && p <= APXWEB_PIXELS ? (uint32_t)(p + 0.5) : 0;
}
static inline uint64_t apxweb_picture_bytes(uint32_t width, uint32_t height, double scale)
{
    return (uint64_t)apxweb_pixels(width, scale) * apxweb_pixels(height, scale) * 4;
}
#endif
