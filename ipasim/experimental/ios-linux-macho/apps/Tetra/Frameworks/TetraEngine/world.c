#include <ctype.h>
#include <errno.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include "engine.h"

long item_live_count;

static const void *item_retain(CFAllocatorRef allocator, const void *value) {
  ((Item *)value)->refs++;
  return value;
}
static void item_release(CFAllocatorRef allocator, const void *value) {
  Item *item = (Item *)value;
  if (--item->refs > 0) return;
  item_live_count--;
  free(item);
}
static CFStringRef item_describe(const void *value) {
  const Item *item = value;
  return CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("<%s, %.2f kg>"), item->name, item->weight);
}
static Boolean item_equal(const void *a, const void *b) { return strcmp(((const Item *)a)->id, ((const Item *)b)->id) == 0; }

const CFArrayCallBacks kItemCallBacks = {0, item_retain, item_release, item_describe, item_equal};

static const void *key_retain(CFAllocatorRef allocator, const void *value) { return strdup(value); }
static void key_release(CFAllocatorRef allocator, const void *value) { free((void *)value); }
static CFStringRef key_describe(const void *value) { return CFStringCreateWithCString(kCFAllocatorDefault, value, kCFStringEncodingUTF8); }
static Boolean key_equal(const void *a, const void *b) { return strcasecmp(a, b) == 0; }
static CFHashCode key_hash(const void *value) {
  CFHashCode hash = 5381;
  for (const char *c = value; *c; c++) hash = hash * 33 + (CFHashCode)tolower((unsigned char)*c);
  return hash;
}

const CFDictionaryKeyCallBacks kCaselessKeyCallBacks = {0, key_retain, key_release, key_describe, key_equal, key_hash};

typedef struct {
  FILE *file;
  int line;
  jmp_buf escape;
  char message[200];
} Parser;

static _Noreturn void syntax_error(Parser *parser, const char *format, ...) {
  va_list arguments;
  int used = snprintf(parser->message, sizeof parser->message, "line %d: ", parser->line);
  va_start(arguments, format);
  vsnprintf(parser->message + used, sizeof parser->message - (size_t)used, format, arguments);
  va_end(arguments);
  longjmp(parser->escape, 1);
}

static char *trim(char *text) {
  while (isspace((unsigned char)*text)) text++;
  char *end = text + strlen(text);
  while (end > text && isspace((unsigned char)end[-1])) *--end = 0;
  return text;
}

static void parse_item(Parser *parser, Room *room, const char *rest) {
  Item *item = calloc(1, sizeof *item);
  int used = 0;
  if (sscanf(rest, "%23s %lf \"%63[^\"]\" %n", item->id, &item->weight, item->name, &used) != 3 || used == 0) {
    free(item);
    syntax_error(parser, "an item is: ID WEIGHT \"NAME\" TEXT");
  }
  strlcpy(item->text, rest + used, sizeof item->text);
  item_live_count++;
  CFArrayAppendValue(room->items, item);
}

static void parse_line(Parser *parser, Game *game, char *line, char *start) {
  Room *room = game->room_count ? &game->rooms[game->room_count - 1] : NULL;
  char keyword[16] = "";
  int used = 0;
  sscanf(line, "%15s%n", keyword, &used);
  char *rest = trim(line + used);
  if (!strcmp(keyword, "title")) {
    strlcpy(game->title, rest, sizeof game->title);
  } else if (!strcmp(keyword, "start")) {
    strlcpy(start, rest, kIdLength);
  } else if (!strcmp(keyword, "room")) {
    if (game->room_count == kMaxRooms) syntax_error(parser, "more than %d rooms", kMaxRooms);
    room = &game->rooms[game->room_count++];
    char flag[8] = "";
    if (sscanf(rest, "%23s %7s", room->id, flag) < 1) syntax_error(parser, "a room needs an id");
    room->dark = !strcmp(flag, "dark");
    room->items = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kItemCallBacks);
  } else if (!room) {
    syntax_error(parser, "\"%s\" before the first room", keyword);
  } else if (!strcmp(keyword, "name")) {
    strlcpy(room->name, rest, sizeof room->name);
  } else if (!strcmp(keyword, "desc")) {
    if (strlcpy(room->desc, rest, sizeof room->desc) >= sizeof room->desc) syntax_error(parser, "a description that is too long");
  } else if (!strcmp(keyword, "exit")) {
    if (room->exit_count == kMaxExits) syntax_error(parser, "too many exits");
    Exit *exit = &room->exits[room->exit_count++];
    int fields = sscanf(rest, "%23s %23s %23s", exit->direction, exit->room, exit->key);
    if (fields < 2) syntax_error(parser, "an exit is: DIRECTION ROOM [KEY]");
    exit->locked = fields == 3;
  } else if (!strcmp(keyword, "item")) {
    parse_item(parser, room, rest);
  } else {
    syntax_error(parser, "what is \"%s\"?", keyword);
  }
}

bool world_parse(Game *game, FILE *file, const char **error) {
  static Parser parser;  // its message outlives the call
  char line[512], start[kIdLength] = "";
  parser.file = file;
  parser.line = 0;
  if (setjmp(parser.escape)) {
    *error = parser.message;
    return false;
  }
  while (fgets(line, sizeof line, file)) {
    parser.line++;
    char *text = trim(line);
    if (*text && *text != '#') parse_line(&parser, game, text, start);
  }
  if (ferror(file)) syntax_error(&parser, "%s", strerror(errno));
  game->here = world_room(game, start);
  if (!game->here) syntax_error(&parser, "no room to start in");
  for (int i = 0; i < game->room_count; i++) {
    for (int j = 0; j < game->rooms[i].exit_count; j++) {
      if (!world_room(game, game->rooms[i].exits[j].room)) syntax_error(&parser, "%s leads nowhere", game->rooms[i].exits[j].direction);
    }
  }
  return true;
}

Room *world_room(Game *game, const char *id) {
  for (int i = 0; i < game->room_count; i++) {
    if (!strcmp(game->rooms[i].id, id)) return &game->rooms[i];
  }
  return NULL;
}

Item *item_find(CFArrayRef items, const char *id) {
  Item probe;
  strlcpy(probe.id, id, sizeof probe.id);
  for (char *c = probe.id; *c; c++) *c = (char)tolower((unsigned char)*c);
  CFIndex index = CFArrayGetFirstIndexOfValue(items, CFRangeMake(0, CFArrayGetCount(items)), &probe);
  return index == kCFNotFound ? NULL : (Item *)CFArrayGetValueAtIndex(items, index);
}
