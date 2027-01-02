#ifndef APX_NOTIFY_H
#define APX_NOTIFY_H
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <stdint.h>
#define NOTIFY_STATUS_OK 0
#define NOTIFY_STATUS_INVALID_NAME 1
#define NOTIFY_STATUS_INVALID_TOKEN 2
#define NOTIFY_STATUS_FAILED 1000000
#define NOTIFY_TOKEN_INVALID (-1)
typedef void (^notify_handler_t)(int token);
__BEGIN_DECLS
uint32_t notify_post(const char *name);
uint32_t notify_register_dispatch(const char *name, int *out_token, dispatch_queue_t queue, notify_handler_t handler);
uint32_t notify_register_check(const char *name, int *out_token);
uint32_t notify_check(int token, int *check);
uint32_t notify_cancel(int token);
uint32_t notify_suspend(int token), notify_resume(int token);
uint32_t notify_set_state(int token, uint64_t state), notify_get_state(int token, uint64_t *state);
int notify_is_valid_token(int token);
__END_DECLS
#endif
