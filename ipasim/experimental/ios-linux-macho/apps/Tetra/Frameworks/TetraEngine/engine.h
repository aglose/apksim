// The game: plain C and CoreFoundation, no Objective-C. It talks to its host through one output function.
#ifndef TETRA_ENGINE_H
#define TETRA_ENGINE_H
#include <CoreFoundation/CoreFoundation.h>
#include <setjmp.h>
#include <stdbool.h>
#include <stdio.h>

typedef enum { kStylePlain, kStyleTitle, kStyleError, kStyleEcho } TetraStyle;
typedef void (*TetraOutput)(void *context, const char *utf8, TetraStyle style);

enum { kMaxExits = 6, kMaxRooms = 32, kIdLength = 24 };

typedef struct {
  long refs;
  char id[kIdLength], name[64], text[160];
  double weight;  // kg
} Item;

typedef struct {
  char direction[kIdLength], room[kIdLength], key[kIdLength];  // key: the item that unlocks it, or ""
  bool locked;
} Exit;

typedef struct {
  char id[kIdLength], name[64], desc[256];
  bool dark, visited;
  int exit_count;
  Exit exits[kMaxExits];
  CFMutableArrayRef items;  // of Item, through kItemCallBacks
} Room;

typedef struct Game {
  char title[64];
  int room_count, turns, points;
  Room rooms[kMaxRooms];
  Room *here;
  CFMutableArrayRef carried;
  CFMutableDictionaryRef commands;  // case-insensitive C strings -> CommandFunction
  bool lit, won;
  TetraOutput output;
  void *context;
  jmp_buf escape;  // where fail() goes
  char error[200];
} Game;

extern const CFArrayCallBacks kItemCallBacks;
extern const CFDictionaryKeyCallBacks kCaselessKeyCallBacks;
extern long item_live_count;

// NULL with *error filled in (static storage) when the file cannot be read or has a mistake.
Game *game_create(const char *world_path, const char **error);
void game_free(Game *game);
void game_set_output(Game *game, TetraOutput output, void *context);
void game_run(Game *game, const char *command);
void game_say(Game *game, TetraStyle style, const char *format, ...) __attribute__((format(printf, 3, 4)));
_Noreturn void game_fail(Game *game, const char *format, ...) __attribute__((format(printf, 2, 3)));
size_t game_clock(const Game *game, char *buffer, size_t size);

// world.c
bool world_parse(Game *game, FILE *file, const char **error);
Room *world_room(Game *game, const char *id);
Item *item_find(CFArrayRef items, const char *id);

// save.c: written by a thread of its own; `done` is called on the run loop that called saver_start.
typedef struct Saver Saver;
typedef void (*SaverDone)(void *context, int saves);
Saver *saver_start(const char *path, SaverDone done, void *context);
void saver_save(Saver *saver, const Game *game);  // takes a snapshot and returns at once
void saver_stop(Saver *saver);                    // after what is pending has been written
bool save_restore(Game *game, const char *path);

// selftest.c
int selftest_run(void (*report)(void *context, const char *failure), void *context, const char *folder);  // number of checks

#endif
