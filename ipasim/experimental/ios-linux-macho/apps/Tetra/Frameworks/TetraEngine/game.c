#include <errno.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include "engine.h"

typedef void (*CommandFunction)(Game *game, char *arguments);

static const double kStrength = 10.0;  // kg

void game_say(Game *game, TetraStyle style, const char *format, ...) {
  char *text = NULL;
  va_list arguments;
  va_start(arguments, format);
  int length = vasprintf(&text, format, arguments);
  va_end(arguments);
  if (length < 0) return;
  // One call per line, empty ones included.
  char *cursor = text, *line;
  while ((line = strsep(&cursor, "\n"))) game->output(game->context, line, style);
  free(text);
}

void game_fail(Game *game, const char *format, ...) {
  va_list arguments;
  va_start(arguments, format);
  vsnprintf(game->error, sizeof game->error, format, arguments);
  va_end(arguments);
  longjmp(game->escape, 1);
}

static void describe_items(Game *game, CFArrayRef items, const char *caption) {
  CFIndex count = CFArrayGetCount(items);
  if (count == 0) return;
  CFMutableArrayRef names = CFArrayCreateMutable(kCFAllocatorDefault, count, &kCFTypeArrayCallBacks);
  for (CFIndex i = 0; i < count; i++) {
    const Item *item = CFArrayGetValueAtIndex(items, i);
    const char *article = strchr("aeiou", item->name[0]) ? "an" : "a";
    CFStringRef name = CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("%s %s"), article, item->name);
    CFArrayAppendValue(names, name);
    CFRelease(name);
  }
  CFStringRef list = CFStringCreateByCombiningStrings(kCFAllocatorDefault, names, CFSTR(", "));
  char buffer[512];
  if (CFStringGetCString(list, buffer, sizeof buffer, kCFStringEncodingUTF8)) game_say(game, kStylePlain, "%s %s.", caption, buffer);
  CFRelease(list);
  CFRelease(names);
}

static bool can_see(const Game *game) { return !game->here->dark || (game->lit && item_find(game->carried, "lantern")); }

static void do_look(Game *game, char *arguments) {
  if (!can_see(game)) {
    game_say(game, kStylePlain, "It is pitch dark.");
    return;
  }
  game_say(game, kStyleTitle, "%s", game->here->name);
  game_say(game, kStylePlain, "%s", game->here->desc);
  describe_items(game, game->here->items, "You see");
}

static void enter(Game *game, Room *room) {
  game->here = room;
  if (!room->visited) game->points += 10;
  room->visited = true;
  do_look(game, NULL);
}

static void go(Game *game, const char *direction) {
  for (int i = 0; i < game->here->exit_count; i++) {
    Exit *exit = &game->here->exits[i];
    if (strncasecmp(exit->direction, direction, strlen(direction))) continue;
    if (exit->locked) game_fail(game, "The way %s is locked.", exit->direction);
    enter(game, world_room(game, exit->room));
    return;
  }
  game_fail(game, "You cannot go %s from here.", direction);
}

static void do_go(Game *game, char *arguments) {
  char direction[kIdLength];
  if (sscanf(arguments, "%23s", direction) != 1) game_fail(game, "Go where?");
  go(game, direction);
}
static void do_north(Game *game, char *arguments) { go(game, "north"); }
static void do_south(Game *game, char *arguments) { go(game, "south"); }
static void do_east(Game *game, char *arguments) { go(game, "east"); }
static void do_west(Game *game, char *arguments) { go(game, "west"); }
static void do_up(Game *game, char *arguments) { go(game, "up"); }
static void do_down(Game *game, char *arguments) { go(game, "down"); }

static void add_weight(const void *value, void *context) { *(double *)context += ((const Item *)value)->weight; }

static double carried_weight(const Game *game) {
  double weight = 0;
  CFArrayApplyFunction(game->carried, CFRangeMake(0, CFArrayGetCount(game->carried)), add_weight, &weight);
  return weight;
}

static void move_item(CFMutableArrayRef from, CFMutableArrayRef to, Item *item) {
  CFArrayAppendValue(to, item);  // first: the arrays hold the only references
  CFArrayRemoveValueAtIndex(from, CFArrayGetFirstIndexOfValue(from, CFRangeMake(0, CFArrayGetCount(from)), item));
}

static void do_take(Game *game, char *arguments) {
  if (!*arguments) game_fail(game, "Take what?");
  if (!can_see(game)) game_fail(game, "You feel around, but find nothing.");
  Item *item = item_find(game->here->items, arguments);
  if (!item) game_fail(game, "There is no %s here.", arguments);
  if (carried_weight(game) + item->weight > kStrength) game_fail(game, "The %s weighs %.1f kg. No.", item->name, item->weight);
  move_item(game->here->items, game->carried, item);
  game->points += 5;
  game_say(game, kStylePlain, "Taken: %s. %s", item->name, item->text);
  if (!strcmp(item->id, "ledger") && !game->won) {
    game->won = true;
    game->points += 50;
    game_say(game, kStyleTitle, "You have what you came for. %d points in %d turns.", game->points, game->turns);
  }
}

static void do_drop(Game *game, char *arguments) {
  Item *item = item_find(game->carried, arguments);
  if (!item) game_fail(game, "You do not have that.");
  move_item(game->carried, game->here->items, item);
  game_say(game, kStylePlain, "Dropped.");
}

static int by_weight(const void *a, const void *b) {
  double x = (*(Item *const *)a)->weight, y = (*(Item *const *)b)->weight;
  return (x < y) - (x > y);  // heaviest first
}

static void do_inventory(Game *game, char *arguments) {
  CFIndex count = CFArrayGetCount(game->carried);
  if (count == 0) {
    game_say(game, kStylePlain, "You carry nothing.");
    return;
  }
  const Item *items[count];
  CFArrayGetValues(game->carried, CFRangeMake(0, count), (const void **)items);
  qsort(items, (size_t)count, sizeof *items, by_weight);
  for (CFIndex i = 0; i < count; i++) game_say(game, kStylePlain, "%-16s%6.2f kg", items[i]->name, items[i]->weight);
  game_say(game, kStylePlain, "%-16s%6.2f kg", "together", carried_weight(game));
}

static void do_light(Game *game, char *arguments) {
  if (!item_find(game->carried, "lantern")) game_fail(game, "You have nothing to light.");
  game->lit = !game->lit;
  game_say(game, kStylePlain, "The lantern is %s.", game->lit ? "lit" : "out");
  if (game->here->dark) do_look(game, NULL);
}

static void do_unlock(Game *game, char *arguments) {
  for (int i = 0; i < game->here->exit_count; i++) {
    Exit *exit = &game->here->exits[i];
    if (!exit->locked) continue;
    if (!item_find(game->carried, exit->key)) game_fail(game, "It wants a key.");
    exit->locked = false;
    game->points += 20;
    game_say(game, kStylePlain, "Click. The way %s is open.", exit->direction);
    return;
  }
  game_fail(game, "Nothing here is locked.");
}

static void do_score(Game *game, char *arguments) {
  char clock[64];
  game_clock(game, clock, sizeof clock);
  game_say(game, kStylePlain, "%d points, %d turns. It is %s.", game->points, game->turns, clock);
}

// Adds numbers in any notation strtod knows.
static void do_add(Game *game, char *arguments) {
  double sum = 0;
  int count = 0;
  char *state = NULL;
  for (char *word = strtok_r(arguments, " ,;", &state); word; word = strtok_r(NULL, " ,;", &state)) {
    char *end = NULL;
    errno = 0;
    double value = strtod(word, &end);
    if (*end) game_fail(game, "\"%s\" is not a number.", word);
    if (errno == ERANGE) game_fail(game, "\"%s\" is out of range.", word);
    sum += value;
    count++;
  }
  game_say(game, kStylePlain, "%d numbers, %.10g together", count, sum);
}

static void print_command(const void *key, const void *value, void *context) {
  CFMutableArrayRef names = context;
  CFStringRef name = CFStringCreateWithCString(kCFAllocatorDefault, key, kCFStringEncodingUTF8);
  CFArrayAppendValue(names, name);
  CFRelease(name);
}

static void do_help(Game *game, char *arguments) {
  CFMutableArrayRef names = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
  CFDictionaryApplyFunction(game->commands, print_command, names);
  CFArraySortValues(names, CFRangeMake(0, CFArrayGetCount(names)), (CFComparatorFunction)CFStringCompare, NULL);
  CFStringRef list = CFStringCreateByCombiningStrings(kCFAllocatorDefault, names, CFSTR(" "));
  CFIndex size = CFStringGetMaximumSizeForEncoding(CFStringGetLength(list), kCFStringEncodingUTF8) + 1;
  char *text = malloc((size_t)size);
  CFStringGetCString(list, text, size, kCFStringEncodingUTF8);
  game_say(game, kStylePlain, "%s", text);
  free(text);
  CFRelease(list);
  CFRelease(names);
}

static const struct { const char *name; CommandFunction function; } kCommands[] = {
    {"look", do_look}, {"l", do_look}, {"go", do_go}, {"north", do_north}, {"n", do_north}, {"south", do_south}, {"s", do_south},
    {"east", do_east}, {"e", do_east}, {"west", do_west}, {"w", do_west}, {"up", do_up}, {"u", do_up}, {"down", do_down}, {"d", do_down},
    {"take", do_take}, {"get", do_take}, {"drop", do_drop}, {"inventory", do_inventory}, {"i", do_inventory}, {"light", do_light},
    {"unlock", do_unlock}, {"score", do_score}, {"add", do_add}, {"help", do_help},
};

static void silent(void *context, const char *utf8, TetraStyle style) { }

Game *game_create(const char *path, const char **error) {
  FILE *file = fopen(path, "r");
  if (!file) {
    *error = strerror(errno);
    return NULL;
  }
  Game *game = calloc(1, sizeof *game);
  game->output = silent;
  game->carried = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kItemCallBacks);
  game->commands = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, &kCaselessKeyCallBacks, NULL);
  for (size_t i = 0; i < sizeof kCommands / sizeof *kCommands; i++) {
    CFDictionarySetValue(game->commands, kCommands[i].name, (const void *)kCommands[i].function);
  }
  bool ok = world_parse(game, file, error);
  fclose(file);
  if (!ok) {
    game_free(game);
    return NULL;
  }
  game->here->visited = true;
  return game;
}

void game_free(Game *game) {
  if (!game) return;
  for (int i = 0; i < game->room_count; i++) CFRelease(game->rooms[i].items);
  CFRelease(game->carried);
  CFRelease(game->commands);
  free(game);
}

void game_set_output(Game *game, TetraOutput output, void *context) {
  game->output = output ? output : silent;
  game->context = context;
}

void game_run(Game *game, const char *command) {
  char *copy = strdup(command), *arguments = copy;
  if (setjmp(game->escape) == 0) {
    char *verb = arguments + strspn(arguments, " \t");
    arguments = verb + strcspn(verb, " \t");
    if (*arguments) *arguments++ = 0;
    arguments += strspn(arguments, " \t");
    size_t length = strlen(arguments);
    while (length && arguments[length - 1] == ' ') arguments[--length] = 0;
    if (*verb) {
      const void *function = NULL;
      if (!CFDictionaryGetValueIfPresent(game->commands, verb, &function)) game_fail(game, "I do not know how to \"%s\".", verb);
      game->turns++;
      ((CommandFunction)function)(game, arguments);
    }
  } else {
    game_say(game, kStyleError, "%s", game->error);
  }
  free(copy);
}

// Every turn takes seven minutes, from 18:30 on 5 November 1923.
size_t game_clock(const Game *game, char *buffer, size_t size) {
  struct tm start = {.tm_year = 1923 - 1900, .tm_mon = 10, .tm_mday = 5, .tm_hour = 18, .tm_min = 30 + game->turns * 7};
  time_t now = timegm(&start);
  struct tm broken;
  gmtime_r(&now, &broken);
  return strftime(buffer, size, "%A %d %B %Y, %H:%M", &broken);
}
