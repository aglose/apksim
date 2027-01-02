// <notify.h>: Darwin notifications, between the parts of one app (there is no other).
#include <Block.h>
#include <notify.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

typedef struct Name { struct Name *next; uint64_t state; unsigned posts; char text[]; } Name;
typedef struct Token { struct Token *next; int number; Name *name; dispatch_queue_t queue; notify_handler_t handler; unsigned seen, suspended; } Token;
static Name *names;
static Token *tokens;
static int last;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static Name *name_of(const char *text) {
  Name *n = names;
  while (n && strcmp(n->text, text)) n = n->next;
  if (n) return n;
  n = calloc(1, sizeof *n + strlen(text) + 1);
  strcpy(n->text, text);
  n->next = names;
  return names = n;
}
static Token *token_of(int number) {
  Token *t = tokens;
  while (t && t->number != number) t = t->next;
  return t;
}
static void tell(Token *t) {  // with the lock
  int number = t->number;
  notify_handler_t handler = t->handler;
  t->seen = t->name->posts;
  dispatch_async(t->queue, ^{ if (notify_is_valid_token(number)) handler(number); });
}
static uint32_t add(const char *name, int *out, dispatch_queue_t queue, notify_handler_t handler) {
  if (!name) return NOTIFY_STATUS_INVALID_NAME;
  Token *t = calloc(1, sizeof *t);
  t->queue = queue;
  if (queue) dispatch_retain(queue);
  t->handler = handler ? Block_copy(handler) : NULL;
  pthread_mutex_lock(&lock);
  t->name = name_of(name);
  t->seen = handler ? t->name->posts : t->name->posts - 1;  // the first notify_check says yes
  *out = t->number = ++last;
  t->next = tokens;
  tokens = t;
  pthread_mutex_unlock(&lock);
  return NOTIFY_STATUS_OK;
}
uint32_t notify_register_dispatch(const char *name, int *out, dispatch_queue_t queue, notify_handler_t handler) {
  return queue && handler ? add(name, out, queue, handler) : NOTIFY_STATUS_FAILED;
}
uint32_t notify_register_check(const char *name, int *out) { return add(name, out, NULL, NULL); }
uint32_t notify_post(const char *name) {
  if (!name) return NOTIFY_STATUS_INVALID_NAME;
  pthread_mutex_lock(&lock);
  Name *n = name_of(name);
  n->posts++;
  for (Token *t = tokens; t; t = t->next)
    if (t->name == n && t->handler && !t->suspended) tell(t);
  pthread_mutex_unlock(&lock);
  return NOTIFY_STATUS_OK;
}
uint32_t notify_cancel(int number) {
  pthread_mutex_lock(&lock);
  Token **at = &tokens;
  while (*at && (*at)->number != number) at = &(*at)->next;
  Token *t = *at;
  if (t) *at = t->next;
  pthread_mutex_unlock(&lock);
  if (!t) return NOTIFY_STATUS_INVALID_TOKEN;
  if (t->handler) {  // after the calls that are queued
    notify_handler_t handler = t->handler;
    dispatch_async(t->queue, ^{ Block_release(handler); });
    dispatch_release(t->queue);
  }
  free(t);
  return NOTIFY_STATUS_OK;
}
#define WITH(...)                                   \
  pthread_mutex_lock(&lock);                        \
  Token *t = token_of(number);                      \
  if (t) { __VA_ARGS__; }                           \
  pthread_mutex_unlock(&lock);                      \
  return t ? NOTIFY_STATUS_OK : NOTIFY_STATUS_INVALID_TOKEN
uint32_t notify_check(int number, int *check) { WITH(*check = t->seen != t->name->posts; t->seen = t->name->posts); }
uint32_t notify_suspend(int number) { WITH(t->suspended++); }
uint32_t notify_resume(int number) { WITH(if (t->suspended && !--t->suspended && t->handler && t->seen != t->name->posts) tell(t)); }
uint32_t notify_set_state(int number, uint64_t state) { WITH(t->name->state = state); }
uint32_t notify_get_state(int number, uint64_t *state) { WITH(*state = t->name->state); }
int notify_is_valid_token(int number) {
  pthread_mutex_lock(&lock);
  int valid = token_of(number) != NULL;
  pthread_mutex_unlock(&lock);
  return valid;
}
