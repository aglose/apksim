#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "engine.h"

struct Saver {
  pthread_t thread;
  pthread_mutex_t lock;
  pthread_cond_t wake;
  char *pending;  // the newest snapshot; an older one that was not written yet is dropped
  bool stop;
  int saves;
  char path[1024];
  CFRunLoopRef loop;
  CFRunLoopSourceRef source;
  SaverDone done;
  void *context;
};

static bool write_file(const char *path, const char *text) {
  char temporary[1100];
  snprintf(temporary, sizeof temporary, "%s.%d.tmp", path, (int)getpid());
  FILE *file = fopen(temporary, "w");
  if (!file) return false;
  bool ok = fputs(text, file) >= 0 && fflush(file) == 0 && fsync(fileno(file)) == 0;
  ok = fclose(file) == 0 && ok;
  if (ok) ok = rename(temporary, path) == 0;
  if (!ok) unlink(temporary);
  return ok;
}

static void *saver_main(void *context) {
  Saver *saver = context;
  pthread_setname_np("tetra.saver");
  pthread_mutex_lock(&saver->lock);
  for (;;) {
    while (!saver->pending && !saver->stop) pthread_cond_wait(&saver->wake, &saver->lock);
    char *text = saver->pending;
    if (!text) break;  // stopped, and nothing left to write
    saver->pending = NULL;
    pthread_mutex_unlock(&saver->lock);
    bool ok = write_file(saver->path, text);
    free(text);
    pthread_mutex_lock(&saver->lock);
    if (ok) saver->saves++;
    CFRunLoopSourceSignal(saver->source);
    CFRunLoopWakeUp(saver->loop);
  }
  pthread_mutex_unlock(&saver->lock);
  return NULL;
}

static void source_perform(void *info) {
  Saver *saver = info;
  pthread_mutex_lock(&saver->lock);
  int saves = saver->saves;
  pthread_mutex_unlock(&saver->lock);
  if (saver->done) saver->done(saver->context, saves);
}

Saver *saver_start(const char *path, SaverDone done, void *context) {
  Saver *saver = calloc(1, sizeof *saver);
  strlcpy(saver->path, path, sizeof saver->path);
  saver->done = done;
  saver->context = context;
  pthread_mutex_init(&saver->lock, NULL);
  pthread_cond_init(&saver->wake, NULL);
  CFRunLoopSourceContext source = {.info = saver, .perform = source_perform};
  saver->source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &source);
  saver->loop = (CFRunLoopRef)CFRetain(CFRunLoopGetCurrent());
  CFRunLoopAddSource(saver->loop, saver->source, kCFRunLoopCommonModes);
  int error = pthread_create(&saver->thread, NULL, saver_main, saver);
  if (error) {
    fprintf(stderr, "saver: %s\n", strerror(error));
    abort();
  }
  return saver;
}

typedef struct { FILE *stream; const char *place; } ItemWriter;
static void write_item(const void *value, void *context) {
  ItemWriter *writer = context;
  fprintf(writer->stream, "item %s %s\n", ((const Item *)value)->id, writer->place);
}

void saver_save(Saver *saver, const Game *game) {
  char *text = NULL;
  size_t size = 0;
  FILE *stream = open_memstream(&text, &size);
  if (!stream) return;
  fprintf(stream, "tetra 1\nhere %s\nturns %d\npoints %d\nlit %d\nwon %d\n", game->here->id, game->turns, game->points, game->lit, game->won);
  for (int i = 0; i < game->room_count; i++) {
    const Room *room = &game->rooms[i];
    if (room->visited) fprintf(stream, "visited %s\n", room->id);
    for (int j = 0; j < room->exit_count; j++) {
      if (*room->exits[j].key && !room->exits[j].locked) fprintf(stream, "open %s %d\n", room->id, j);
    }
    ItemWriter writer = {stream, room->id};
    CFArrayApplyFunction(room->items, CFRangeMake(0, CFArrayGetCount(room->items)), write_item, &writer);
  }
  ItemWriter writer = {stream, "-"};
  CFArrayApplyFunction(game->carried, CFRangeMake(0, CFArrayGetCount(game->carried)), write_item, &writer);
  fclose(stream);
  pthread_mutex_lock(&saver->lock);
  free(saver->pending);
  saver->pending = text;
  pthread_cond_signal(&saver->wake);
  pthread_mutex_unlock(&saver->lock);
}

void saver_stop(Saver *saver) {
  pthread_mutex_lock(&saver->lock);
  saver->stop = true;
  pthread_cond_signal(&saver->wake);
  pthread_mutex_unlock(&saver->lock);
  pthread_join(saver->thread, NULL);
  CFRunLoopSourceInvalidate(saver->source);
  CFRelease(saver->source);
  CFRelease(saver->loop);
  pthread_cond_destroy(&saver->wake);
  pthread_mutex_destroy(&saver->lock);
  free(saver);
}

static void place_item(Game *game, const char *id, const char *place) {
  CFMutableArrayRef target = game->carried;
  if (strcmp(place, "-")) {
    Room *room = world_room(game, place);
    if (!room) return;
    target = room->items;
  }
  for (int i = -1; i < game->room_count; i++) {
    CFMutableArrayRef source = i < 0 ? game->carried : game->rooms[i].items;
    Item *item = item_find(source, id);
    if (!item) continue;
    CFIndex index = CFArrayGetFirstIndexOfValue(source, CFRangeMake(0, CFArrayGetCount(source)), item);
    kItemCallBacks.retain(NULL, item);
    CFArrayRemoveValueAtIndex(source, index);
    CFArrayAppendValue(target, item);  // at the end: the file has them in order
    kItemCallBacks.release(NULL, item);
    return;
  }
}

bool save_restore(Game *game, const char *path) {
  struct stat info;
  if (stat(path, &info) || !S_ISREG(info.st_mode) || info.st_size == 0) return false;
  FILE *file = fopen(path, "r");
  if (!file) return false;
  char *line = NULL;
  size_t capacity = 0;
  int version = 0, flag = 0, index = 0;
  char a[kIdLength], b[kIdLength];
  while (getline(&line, &capacity, file) > 0) {
    Room *room;
    if (sscanf(line, "tetra %d", &version) == 1) continue;
    if (version != 1) break;
    if (sscanf(line, "here %23s", a) == 1 && (room = world_room(game, a))) game->here = room;
    else if (sscanf(line, "lit %d", &flag) == 1) game->lit = flag;
    else if (sscanf(line, "won %d", &flag) == 1) game->won = flag;
    else if (sscanf(line, "visited %23s", a) == 1 && (room = world_room(game, a))) room->visited = true;
    else if (sscanf(line, "open %23s %d", a, &index) == 2 && (room = world_room(game, a)) && index < room->exit_count) room->exits[index].locked = false;
    else if (sscanf(line, "item %23s %23s", a, b) == 2) place_item(game, a, b);
    else if (sscanf(line, "turns %d", &game->turns) != 1) sscanf(line, "points %d", &game->points);
  }
  free(line);
  fclose(file);
  return version == 1;
}
