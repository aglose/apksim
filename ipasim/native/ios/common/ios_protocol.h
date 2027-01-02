// Shared loopback --control TCP server and binary FrameStream engine for iOS runners.
// Implements the exact wire protocol in docs/internals/ios-protocol.md and FrameStream.java.
// Pure C (POSIX + pthreads); compiles cleanly on macOS, Mac Catalyst, and Linux.
#ifndef APKSIM_IOS_PROTOCOL_H
#define APKSIM_IOS_PROTOCOL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ApksimServer ApksimServer;

#define APKSIM_REPLACE_PROCESS 2  // a result of ApksimBackend.handle_command

typedef struct {
  int port;                    // 0 = ephemeral auto port
  const char *bind_addr;       // NULL -> "127.0.0.1"
  const char *token_file;      // Optional --control-token-file path (NULL = no auth required)
  bool announce_port;          // If true (or port == 0), print "[apksim] control port N" to stderr

  // Optional instance discovery metadata for scripts/ctl.py (<state_dir>/tmp/<pid>/).
  const char *state_dir;       // APKSIM_STATE / --state DIR (NULL = skip discovery files)
  const char *app_path;        // Resolved bundle path (apk=)
  const char *device_name;     // Device name (device=)
  const char *owner_name;      // Owner label (owner=, optional)
  const char *handover;        // From apksim_server_handover() in the process before this one, else NULL
  const char *backend_name;    // "coresim" or "uikitmac" (backend=)
  const char *bundle_id;       // CFBundleIdentifier (bundleId=)
} ApksimControlConfig;

typedef struct {
  void *ctx;

  // Executes one trimmed control command line (argc >= 1, argv[0] is verb).
  // raw_line is the full trimmed line (for commands whose payload preserves spacing).
  // Write short replies into reply_buf (NUL-terminated), OR allocate a larger
  // NUL-terminated string in *heap_reply (server frees *heap_reply after sending).
  // Return 0 for normal reply; return 1 to send reply and initiate server shutdown. APKSIM_REPLACE_PROCESS: send
  // nothing; reply_buf holds lines that the next process is to read first on this connection, and their reply is this one's.
  int (*handle_command)(void *ctx,
                        const char *raw_line,
                        int argc,
                        char **argv,
                        char *reply_buf,
                        size_t reply_cap,
                        char **heap_reply);

  // Called when a new stream subscriber connects or `redraw` is requested so a
  // static screen emits a fresh frame immediately. Optional (may be NULL).
  void (*request_redraw)(void *ctx);

  // Called when active stream subscriber count transitions 0 <-> >0 so runners
  // can pause/resume high-fps framebuffer capture. Never called by two threads at once. Optional (may be NULL).
  void (*on_stream_active)(void *ctx, bool active);

  // Called after handle_command returned APKSIM_REPLACE_PROCESS, on that connection's thread: it must return at once and
  // leave apksim_server_handover() and execve() to another thread.
  void (*replace_process)(void *ctx);
} ApksimBackend;

// Starts the control TCP server and background threads.
// Prints "[apksim] control port <N>" to stderr (flushed) if port == 0 or announce_port.
// Writes discovery files under <state_dir>/tmp/<pid>/ if state_dir is non-empty.
// Returns NULL on failure (logs diagnostic to stderr).
ApksimServer *apksim_server_start(const ApksimControlConfig *cfg, const ApksimBackend *backend);

// Bound local TCP port (> 0), or 0 if srv is NULL.
int apksim_server_port(const ApksimServer *srv);

// True while at least one binary `stream` subscriber is attached.
bool apksim_server_has_subscribers(const ApksimServer *srv);

// Submits a newly captured screen frame (BGRA when bgra=true, else RGBA; stride >= width*4).
// Cheap no-op when no `stream` subscriber is connected.
void apksim_server_push_frame(ApksimServer *srv,
                              const uint8_t *pixels,
                              int width,
                              int height,
                              int stride,
                              bool bgra);

// Forces re-emission of the latest frame to active stream subscribers (used by `redraw`).
void apksim_server_force_redraw(ApksimServer *srv);

// Blocks until apksim_server_stop() is called (or a command returns 1, e.g. `quit`).
void apksim_server_wait(ApksimServer *srv);

// Removes the discovery files, stops accepting connections and wakes apksim_server_wait().
// Safe to call from any thread or after a signal flag triggers.
void apksim_server_stop(ApksimServer *srv);

// Stops (if not already stopped), joins threads, and frees srv. Waits for a handle_command call still running and for
// threads inside apksim_server_wait() or apksim_server_stop(), 4 s at most. Returns false if one was still there: srv is
// then not freed, and the backend's ctx is still in use, so the caller should exit without freeing that either.
bool apksim_server_destroy(ApksimServer *srv);

// For a process about to replace itself by execve(): stops every connection at the end of a line or frame, leaves their
// descriptors and the port's open across the exec, and returns the text that the next process gives to
// ApksimControlConfig.handover (malloc'd). What has not stopped after timeout_ms is closed by the exec.
char *apksim_server_handover(ApksimServer *srv, int timeout_ms);

// Utility clocks and formatting helpers shared by runners.
int64_t apksim_epoch_micros(void);
int64_t apksim_mono_nanos(void);

// Returns a newly malloc'd single-line copy of src with \r/\n collapsed to "; ".
char *apksim_sanitize_one_line(const char *src);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_IOS_PROTOCOL_H
