// The WebSocket protocol (RFC 6455) without its connection: frames, messages and the handshake's headers. runtime/websocket.c.
#ifndef APX_WEBSOCKET_H
#define APX_WEBSOCKET_H
#include <stddef.h>
#include <stdint.h>
typedef struct ApxWs ApxWs;
enum { APX_WS_TEXT = 1, APX_WS_BINARY = 2, APX_WS_CLOSE = 8, APX_WS_PING = 9, APX_WS_PONG = 10 };
typedef struct {
  int opcode;           // of a whole message: its fragments are put together
  int code;             // of a close: 1005 when it says none
  const uint8_t *data;  // valid until the next call; behind the code, for a close
  size_t len;
} ApxWsEvent;
ApxWs *apx_ws_new(int server, size_t max_message);  // max_message: 0 is a gigabyte
void apx_ws_free(ApxWs *ws);
void apx_ws_limit(ApxWs *ws, size_t max_message);
int apx_ws_feed(ApxWs *ws, const void *bytes, size_t n);  // 0, or -1 without memory
// 1: an event. 0: more bytes are needed. Below: the close code, negative, for what broke the protocol, and so from then on.
int apx_ws_next(ApxWs *ws, ApxWsEvent *event);
// One frame, masked when a client sends it; out has room for len + 14. How many bytes it is.
size_t apx_ws_frame(int opcode, int final, int mask, const void *bytes, size_t len, void *out);
size_t apx_ws_close_frame(int code, int mask, const void *reason, size_t len, void *out);  // code 0: none; the reason is cut to 123 bytes
// Handshake. `head`: the lines of a request or response up to the empty one, as they came.
void apx_ws_key(char out[25]);
void apx_ws_accept(const char *key, char out[29]);
size_t apx_ws_header(const char *head, const char *name, char *out, size_t cap);  // the value, 1 + its length; 0: there is none
int apx_ws_is_upgrade(const char *head);  // Upgrade: websocket and Connection: Upgrade
#endif
