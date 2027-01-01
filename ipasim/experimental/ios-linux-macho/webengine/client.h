// The runner's side of protocol.h: starts the plugin's program, checks all that it says, and tells how it ended. Plain C and Linux, with nothing of
// the runner's in it, so that tests/ can put a hostile helper on the other end. What the helper says is another program's word, and a page may have
// taken it over: nothing here trusts a size, a number or a text of it.
#ifndef APKSIM_WEB_CLIENT_H
#define APKSIM_WEB_CLIENT_H
#include <pthread.h>
#include <sys/types.h>
#include "protocol.h"

typedef enum {
    APXWEB_RUNS,
    APXWEB_NOT_STARTED,         // no such program, or not for this machine
    APXWEB_OTHER_API,           // a plugin for another version of protocol.h
    APXWEB_HOSTILE,             // said what the protocol does not allow; it was killed
    APXWEB_HANGS,               // did not take what was sent, or did not answer PING; it was told to end
    APXWEB_CRASHED,             // ended by a signal, or with a status
    APXWEB_HAS_QUIT,               // ended as it was asked to
} ApxWebState;

typedef struct {
    int fd;                     // for poll()
    pid_t pid;
    ApxWebState state;          // what ended it first
    bool ending; char why[256];            // a sentence for the log and for a gap
    char version[64];           // of the engine
    unsigned sandbox;           // APXWEB_SANDBOX_...
    pthread_mutex_t lock;       // of sending: any thread may
    pthread_mutex_t process;    // of `pid`: nobody signals a number that is nobody's any more
    uint8_t *in;                // read, not yet used up
    size_t used, n, room;
    uint64_t pings;
    bool asked_to_quit;
} ApxWebClient;

typedef struct {
    int fd;                     // sealed: it can neither shrink nor grow
    uint8_t *memory;
    size_t bytes;
    uint32_t points_wide, points_high, width, height, generation;
    double scale;
} ApxWebPictures;
typedef struct { uint32_t index, x, y, width, height; uint64_t sequence; const uint8_t *pixels; } ApxWebFrame;

// `arguments`: for the program, NULL at the end: --storage DIR, --read DIR. The lists end with NULL too. `words`: a descriptor for what the
// program writes in the terminal, -1: the runner's own. Waits for READY, `seconds` at most.
bool apxweb_start(ApxWebClient *c, const char *program, const char *const *arguments, const char *user_agent, const char *const *languages,
                  const char *const *schemes, int words, double seconds);
// The next message; its fields are of the right form, and stay readable until the next call. 1; 0 after `seconds`; -1 when it is over: see `state`.
// Only one thread may ask. An op that this version does not know is left out.
int apxweb_receive(ApxWebClient *c, ApxWebMessage *m, double seconds);
// Sends what apxweb_begin() began, and frees it; `fd` goes with it, -1 for none. False when it is over, or when the message is too large.
bool apxweb_send(ApxWebClient *c, ApxWebOut *o, int fd);
bool apxweb_ping(ApxWebClient *c);              // answered by PONG with the id `pings`; who hears nothing for a while calls apxweb_kill
void apxweb_kill(ApxWebClient *c, ApxWebState state, const char *why);
void apxweb_stop(ApxWebClient *c, double seconds);      // QUIT, then without mercy. Frees all but `why`. Needed after every end, HANGS too:
                                                        // only here is it made sure that nothing of the engine is left

// Memory for a view's pictures, and SIZE with it. *p is zeroes, or the size before, whose memory is given back.
bool apxweb_size(ApxWebClient *c, uint32_t view, ApxWebPictures *p, uint32_t wide, uint32_t high, double scale);
// The fields of FRAME. False for a picture of the size before, which is to be left out; a picture that cannot be ends the helper. Send FRAME_DONE with
// `index` and the generation when the picture after it is there. The helper can write the memory at any time: copy it before a decision hangs on it.
bool apxweb_frame(ApxWebClient *c, const ApxWebPictures *p, ApxWebMessage *m, ApxWebFrame *f);
void apxweb_pictures_free(ApxWebPictures *p);
#endif
