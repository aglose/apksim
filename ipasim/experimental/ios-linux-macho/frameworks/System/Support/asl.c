// <asl.h>: messages go to the runner's log like os_log's, and the last ones are kept for asl_search. NSLog's are not among them, as
// on iOS 10 and later.
#include <asl.h>
#include <notify.h>
#include <notify_keys.h>
#include <pthread.h>
#include <regex.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>

#include "apx.h"

enum { CLIENT = 0x100, KEPT = 256 };
typedef struct Pair { struct Pair *next; char *key, *value; uint32_t op; } Pair;
struct __asl_object_s {
  _Atomic int refs;
  uint32_t type, options;
  int filter, files[8], file_count;
  Pair *pairs;                       // of a message or a query; the client's own are its sender and facility
  asl_object_t *items;               // of a list
  size_t count, at;
};
static asl_object_t kept[KEPT];
static uint64_t sent;
static int default_filter = ASL_FILTER_MASK_UPTO(ASL_LEVEL_NOTICE);
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

asl_object_t asl_new(uint32_t type) {
  asl_object_t o = calloc(1, sizeof *o);
  o->refs = 1;
  o->type = type;
  o->filter = default_filter;
  return o;
}
asl_object_t asl_retain(asl_object_t o) { if (o) o->refs++; return o; }
void asl_release(asl_object_t o) {
  if (!o || --o->refs) return;
  for (Pair *p = o->pairs, *next; p; p = next) { next = p->next; free(p->key); free(p->value); free(p); }
  for (size_t i = 0; i < o->count; i++) asl_release(o->items[i]);
  free(o->items);
  free(o);
}
void asl_free(asl_object_t o) { asl_release(o); }
void asl_close(asl_object_t o) { asl_release(o); }
asl_object_t asl_open(const char *ident, const char *facility, uint32_t options) {
  asl_object_t o = asl_new(CLIENT);
  o->options = options;
  if (ident) asl_set(o, ASL_KEY_SENDER, ident);
  if (facility) asl_set(o, ASL_KEY_FACILITY, facility);
  return o;
}
static Pair *find(asl_object_t o, const char *key) {
  Pair *p = o ? o->pairs : NULL;
  while (p && strcmp(p->key, key)) p = p->next;
  return p;
}
const char *asl_get(asl_object_t o, const char *key) { Pair *p = key ? find(o, key) : NULL; return p ? p->value : NULL; }
const char *asl_key(asl_object_t o, uint32_t index) {
  Pair *p = o ? o->pairs : NULL;
  while (p && index--) p = p->next;
  return p ? p->key : NULL;
}
int asl_set_query(asl_object_t o, const char *key, const char *value, uint32_t op) {
  if (!o || !key) return -1;
  Pair *p = o->type == ASL_TYPE_QUERY ? NULL : find(o, key);  // a query may ask for a key twice
  if (!p) {
    Pair **end = &o->pairs;
    while (*end) end = &(*end)->next;
    p = *end = calloc(1, sizeof *p);
    p->key = strdup(key);
  }
  free(p->value);
  p->value = value ? strdup(value) : NULL;
  p->op = op;
  return 0;
}
int asl_set(asl_object_t o, const char *key, const char *value) { return asl_set_query(o, key, value, ASL_QUERY_OP_EQUAL); }
int asl_unset(asl_object_t o, const char *key) {
  for (Pair **at = o ? &o->pairs : NULL; at && *at; at = &(*at)->next)
    if (!strcmp((*at)->key, key)) { Pair *p = *at; *at = p->next; free(p->key); free(p->value); free(p); return 0; }
  return -1;
}
int asl_set_filter(asl_object_t client, int filter) {
  int *at = client ? &client->filter : &default_filter, old = *at;
  *at = filter;
  return old;
}
int asl_add_log_file(asl_object_t client, int fd) {
  if (!client || client->file_count == 8) return -1;
  client->files[client->file_count++] = fd;
  return 0;
}
size_t asl_count(asl_object_t o) {
  size_t n = o ? o->count : 0;
  for (Pair *p = o ? o->pairs : NULL; p; p = p->next) n++;
  return n;
}

int asl_send(asl_object_t client, asl_object_t message) {
  static const char *const names[] = {ASL_STRING_EMERG, ASL_STRING_ALERT, ASL_STRING_CRIT, ASL_STRING_ERR,
                                      ASL_STRING_WARNING, ASL_STRING_NOTICE, ASL_STRING_INFO, ASL_STRING_DEBUG};
  if (!message) return -1;
  const char *text = asl_get(message, ASL_KEY_LEVEL);
  int level = text ? atoi(text) : ASL_LEVEL_DEBUG;
  if (level < 0 || level > 7) level = ASL_LEVEL_DEBUG;
  struct timespec now;
  clock_gettime(CLOCK_REALTIME, &now);
  asl_object_t m = asl_new(ASL_TYPE_MSG);
  char number[32];
#define NUMBER(key, format, value) (snprintf(number, sizeof number, format, value), asl_set(m, key, number))
  NUMBER(ASL_KEY_TIME, "%ld", (long)now.tv_sec);
  NUMBER(ASL_KEY_TIME_NSEC, "%ld", (long)now.tv_nsec);
  NUMBER(ASL_KEY_PID, "%d", getpid());
  NUMBER(ASL_KEY_UID, "%d", (int)getuid());
  asl_set(m, ASL_KEY_SENDER, getprogname());
  for (Pair *p = client ? client->pairs : NULL; p; p = p->next) asl_set(m, p->key, p->value);
  for (Pair *p = message->pairs; p; p = p->next) asl_set(m, p->key, p->value);
  NUMBER(ASL_KEY_LEVEL, "%d", level);
  const char *said = asl_get(m, ASL_KEY_MSG), *sender = asl_get(m, ASL_KEY_SENDER);
  size_t size = strlen(said ?: "") + strlen(sender ?: "") + 64;
  char *line = malloc(size);
  snprintf(line, size, "%s <%s>: %s", sender ?: "", names[level], said ?: "");
  int wanted = (client ? client->filter : default_filter) & ASL_FILTER_MASK(level);
  if (wanted) apx_log(line);
  for (int i = 0; client && i < client->file_count; i++) dprintf(client->files[i], "%s\n", line);
  free(line);
  if (!wanted) { asl_release(m); return 0; }
  pthread_mutex_lock(&lock);
  NUMBER(ASL_KEY_MSG_ID, "%llu", (unsigned long long)++sent);
  asl_object_t old = kept[sent % KEPT];
  kept[sent % KEPT] = m;
  pthread_mutex_unlock(&lock);
  asl_release(old);
  notify_post(kNotifyASLDBUpdate);
  return 0;
}
int asl_vlog(asl_object_t client, asl_object_t message, int level, const char *format, va_list args) {
  char *text = NULL, number[16];
  if (vasprintf(&text, format, args) < 0) return -1;
  asl_object_t m = asl_new(ASL_TYPE_MSG);
  for (Pair *p = message ? message->pairs : NULL; p; p = p->next) asl_set(m, p->key, p->value);
  snprintf(number, sizeof number, "%d", level);
  asl_set(m, ASL_KEY_LEVEL, number);
  asl_set(m, ASL_KEY_MSG, text);
  int r = asl_send(client, m);
  asl_release(m);
  free(text);
  return r;
}
int asl_log(asl_object_t client, asl_object_t message, int level, const char *format, ...) {
  va_list args;
  va_start(args, format);
  int r = asl_vlog(client, message, level, format, args);
  va_end(args);
  return r;
}

static int matches(const char *value, const Pair *want) {
  uint32_t op = want->op & 7;
  if (op == ASL_QUERY_OP_TRUE) return value != NULL;
  if (!value || !want->value) return op == ASL_QUERY_OP_NOT_EQUAL;
  int fold = want->op & ASL_QUERY_OP_CASEFOLD, order;
  size_t n = strlen(want->value), have = strlen(value);
  if (want->op & ASL_QUERY_OP_REGEX) {
    regex_t r;
    if (regcomp(&r, want->value, REG_EXTENDED | REG_NOSUB | (fold ? REG_ICASE : 0))) return 0;
    order = regexec(&r, value, 0, NULL, 0) != 0;
    regfree(&r);
  } else if (want->op & ASL_QUERY_OP_NUMERIC) {
    long long a = atoll(value), b = atoll(want->value);
    order = a < b ? -1 : a > b;
  } else if ((want->op & ASL_QUERY_OP_SUBSTRING) == ASL_QUERY_OP_SUBSTRING) {
    order = !(fold ? strcasestr(value, want->value) : strstr(value, want->value));
  } else {
    if (want->op & ASL_QUERY_OP_SUFFIX) value += have > n ? have - n : 0;
    size_t cap = want->op & ASL_QUERY_OP_PREFIX ? n : have + n + 1;
    order = fold ? strncasecmp(value, want->value, cap) : strncmp(value, want->value, cap);
  }
  switch (op) {
    case ASL_QUERY_OP_EQUAL: return order == 0;
    case ASL_QUERY_OP_GREATER: return order > 0;
    case ASL_QUERY_OP_GREATER_EQUAL: return order >= 0;
    case ASL_QUERY_OP_LESS: return order < 0;
    case ASL_QUERY_OP_LESS_EQUAL: return order <= 0;
    default: return order != 0;
  }
}
asl_object_t asl_search(asl_object_t client, asl_object_t query) {
  asl_object_t list = asl_new(ASL_TYPE_LIST);
  list->items = calloc(KEPT, sizeof *list->items);
  pthread_mutex_lock(&lock);
  for (uint64_t id = sent > KEPT ? sent - KEPT + 1 : 1; id <= sent; id++) {
    asl_object_t m = kept[id % KEPT];
    int all = 1;
    for (Pair *p = query ? query->pairs : NULL; p && all; p = p->next) all = matches(asl_get(m, p->key), p);
    if (all) list->items[list->count++] = asl_retain(m);
  }
  pthread_mutex_unlock(&lock);
  return list;
}
asl_object_t asl_next(asl_object_t list) { return list && list->at < list->count ? list->items[list->at++] : NULL; }
