#ifndef APXWEB_HELPER_H
#define APXWEB_HELPER_H
#include <wpe/webkit.h>
#include "protocol.h"

bool send_out(ApxWebOut *o);                    // takes it
void say_gap(uint32_t view, const char *format, ...) G_GNUC_PRINTF(2, 3);
_Noreturn void broken(const char *format, ...) G_GNUC_PRINTF(1, 2);     // the runner's messages make no sense: tell it, end
char *text_of(ApxWebIn *in);                    // to be freed
uint64_t next_id(void);
uint32_t view_of(WebKitWebView *v);
uint32_t view_of_page(guint64 page);           // the number that WPE gives it, 0 if there is none
void schemes_add(WebKitWebContext *context, char **schemes);

// requests.c: every request of the engine is a question to the runner. Pages by http and https come through a proxy on the loopback,
// which other programs of the same user can reach too where the engine has no network namespace of its own (READY says that).
void requests_start(WebKitWebContext *context, WebKitNetworkSession *session, char **schemes);
bool requests_message(ApxWebMessage *m);        // RESPOND, DATA, END, FAIL: false if it is another op
void request_failure(const char *address, int code, char *text);    // what request_error then gives; takes the text
bool request_error(const char *address, int *code, char **text);       // what FAIL said about it, once
char *request_replace(const char *method, ApxWebText body, uint64_t kept);     // a header's value that makes the next load use that method and body
void requests_replace_next(WebKitWebView *v, const char *address, const char *method, char **headers, ApxWebText body, uint64_t kept);     // the same for one of the app's schemes
void requests_forget(WebKitWebView *v);
#define LOAD_HEADER "X-Apksim-Load"
#endif
