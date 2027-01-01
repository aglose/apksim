// Files that must not change, patterns of file names, and numbers that are written with letters.
#import "check.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void locked(NSString *folder) {
  NSFileManager *files = NSFileManager.defaultManager;
  NSString *path = [folder stringByAppendingPathComponent:@"a.txt"], *other = [folder stringByAppendingPathComponent:@"b.txt"];
  NSData *old = [@"old" dataUsingEncoding:NSUTF8StringEncoding], *new = [@"new" dataUsingEncoding:NSUTF8StringEncoding];
  [old writeToFile:path atomically:NO];
  [new writeToFile:other atomically:NO];
  NSError *error = nil;
  CHECK([files setAttributes:@{NSFileImmutable : @YES} ofItemAtPath:path error:&error], "lock", "%s", error.description.UTF8String);
  SAME([files attributesOfItemAtPath:path error:NULL][NSFileImmutable], @YES, "it says so");
  CHECK(![new writeToFile:path options:0 error:&error] && error.code == NSFileWriteNoPermissionError, "write", "%s", error.description.UTF8String);
  CHECK(![new writeToFile:path options:NSDataWritingAtomic error:&error], "write atomically", "it was written");
  CHECK(![files removeItemAtPath:path error:&error] && error.code == NSFileWriteNoPermissionError, "remove", "%s", error.description.UTF8String);
  CHECK(![files moveItemAtPath:path toPath:[path stringByAppendingString:@"2"] error:NULL], "move", "it was moved");
  CHECK(rename(other.fileSystemRepresentation, path.fileSystemRepresentation) == -1 && errno == EPERM, "rename onto it", "errno %d", errno);
  CHECK(!fopen(path.fileSystemRepresentation, "a") && errno == EPERM, "fopen", "errno %d", errno);
  CHECK(![files setAttributes:@{NSFileModificationDate : [NSDate date]} ofItemAtPath:path error:NULL], "its date", "it was set");
  SAME([NSData dataWithContentsOfFile:path], old, "what it has");
  CHECK(([files setAttributes:@{NSFileImmutable : @NO, NSFileAppendOnly : @YES} ofItemAtPath:path error:NULL]), "unlock", "it is still locked");
  CHECK(open(path.fileSystemRepresentation, O_WRONLY) == -1, "write in the middle", "it was opened");
  int fd = open(path.fileSystemRepresentation, O_WRONLY | O_APPEND);
  CHECK(fd >= 0 && write(fd, "er", 2) == 2, "append", "errno %d", errno);
  close(fd);
  CHECK([files setAttributes:@{NSFileAppendOnly : @NO} ofItemAtPath:path error:NULL] && [files removeItemAtPath:path error:NULL], "remove it at last", "it is there");
  [files removeItemAtPath:other error:NULL];
}
// ---- glob ----
static const char *entries[] = {"one.c", "two.c", "two.h", NULL};
static int next, closed;
static void *open_dir(const char *path) { next = 0; return !strcmp(path, "/made/up") ? &next : NULL; }
static struct dirent *read_dir(void *dir) {
  static struct dirent e;
  if (!entries[next]) return NULL;
  memset(&e, 0, sizeof e);
  e.d_type = DT_REG, e.d_ino = 7;
  strcpy(e.d_name, entries[next++]);
  e.d_namlen = (uint16_t)strlen(e.d_name);
  return &e;
}
static void close_dir(void *dir) { closed++; }
static int status(const char *path, struct stat *s) {
  memset(s, 0, sizeof *s);
  s->st_mode = !strncmp(path, "/made/up/", 9) && path[9] ? S_IFREG : S_IFDIR;
  return 0;
}
static NSString *paths(const glob_t *g) {
  NSMutableArray *all = [NSMutableArray array];
  for (size_t i = 0; i < g->gl_pathc; i++) [all addObject:@(g->gl_pathv[g->gl_offs + i]).lastPathComponent];
  return [all componentsJoinedByString:@" "];
}
static void patterns(NSString *folder) {
  for (NSString *name in @[ @"x1", @"x2", @"y1" ]) [[NSData data] writeToFile:[folder stringByAppendingPathComponent:name] atomically:NO];
  glob_t g = {0};
  g.gl_offs = 2;
  CHECK(!glob([folder stringByAppendingString:@"/y*"].fileSystemRepresentation, GLOB_DOOFFS, NULL, &g), "glob", "failed");
  CHECK(!glob([folder stringByAppendingString:@"/x*"].fileSystemRepresentation, GLOB_DOOFFS | GLOB_APPEND, NULL, &g), "glob once more", "failed");
  CHECK(!g.gl_pathv[0] && !g.gl_pathv[1] && g.gl_pathc == 3 && g.gl_matchc == 2, "places at the front", "%zu paths, %d now", g.gl_pathc, g.gl_matchc);
  SAME(paths(&g), @"y1 x1 x2", "the second behind the first");
  globfree(&g);
  g = (glob_t){.gl_closedir = close_dir, .gl_readdir = read_dir, .gl_opendir = open_dir, .gl_lstat = status, .gl_stat = status};
  CHECK(!glob("/made/up/*.c", GLOB_ALTDIRFUNC, NULL, &g), "own functions", "failed");
  SAME(paths(&g), @"one.c two.c", "of a folder that is none");
  NEAR(closed, 1, 0, "closed");
  globfree(&g);
}
// ---- Numbers ----
static NSString *number(NSString *system, NSNumber *n) {
  NSNumberFormatter *f = [NSNumberFormatter new];
  f.numberStyle = NSNumberFormatterDecimalStyle;
  f.locale = [NSLocale localeWithLocaleIdentifier:[@"en_US@numbers=" stringByAppendingString:system]];
  return [f stringFromNumber:n];
}
void files(void) {
  NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:@"files"];
  [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  locked(folder);
  patterns(folder);
  SAME(number(@"roman", @1994), @"MCMXCIV", "roman");
  SAME(number(@"romanlow", @49), @"xlix", "small roman");
  SAME(number(@"roman", @4000), @"4,000", "too large for them");
  SAME(number(@"roman", @1.5), @"1.5", "no whole number");
  SAME(number(@"hebr", @115), @"קטו", "Hebrew 115");
  SAME(number(@"hebr", @5784), @"ה\u05F3תשפד", "Hebrew 5784");
  SAME(number(@"armn", @1996), @"ՌՋՂԶ", "Armenian");
  SAME(number(@"geor", @2025), @"ცკე", "Georgian");
  SAME(number(@"hanidec", @2050), @"二〇五〇", "Chinese digits");
  NSDateFormatter *d = [NSDateFormatter new];
  d.locale = [NSLocale localeWithLocaleIdentifier:@"en_US@numbers=roman"];
  d.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  d.dateFormat = @"d MMM yyyy";
  SAME([d stringFromDate:[NSDate dateWithTimeIntervalSince1970:86400 * 3]], @"IV Jan MCMLXX", "a date");
}
