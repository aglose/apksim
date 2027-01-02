#import "agentsession.h"
#import <dirent.h>
#import <fcntl.h>
#import <sys/stat.h>

// Claude Code and Codex append every session to a JSONL file and don't document its format. So take only the few fields
// below, from the end of the file (a long session is tens of megabytes), and leave out whatever isn't there.
enum { Block = 256 << 10, Limit = 4 << 20, TextMax = 160 };

NSString *agentText(id value) {
  if (![value isKindOfClass:NSString.class]) return nil;
  NSString *s = value;
  if (s.length > TextMax) s = [s substringWithRange:[s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, TextMax)]];
  // The set has format characters too, such as the ones that turn text around. Two of them join letters and emoji.
  NSMutableCharacterSet *control = [NSCharacterSet.controlCharacterSet mutableCopy];
  [control removeCharactersInRange:NSMakeRange(0x200c, 2)];
  s = [[s componentsSeparatedByCharactersInSet:control] componentsJoinedByString:@" "];
  s = [[s componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
  s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  return s.length ? s : nil;
}

static BOOL has(NSData *line, const char *text) {
  return memmem(line.bytes, line.length, text, strlen(text)) != NULL;
}

static NSDictionary *parse(NSData *line) {
  id value = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil];
  return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

// The file's lines from the last to the first, up to Limit bytes. `enough` is asked between blocks.
static void linesFromEnd(NSString *path, void (^each)(NSData *), BOOL (^enough)(void)) {
  if (!path) return;
  int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
  if (fd < 0) return;
  struct stat st;
  if (fstat(fd, &st) || !S_ISREG(st.st_mode)) { close(fd); return; }
  off_t at = st.st_size, stop = MAX(0, at - Limit);
  NSData *rest = NSData.data;  // The start of a line whose beginning is in an earlier block.
  while (at > stop && !enough()) {
    @autoreleasepool {
      size_t n = (size_t)MIN((off_t)Block, at - stop);
      NSMutableData *data = [NSMutableData dataWithLength:n];
      if (pread(fd, data.mutableBytes, n, at - (off_t)n) != (ssize_t)n) break;
      at -= n;
      [data appendData:rest];
      const char *bytes = data.bytes;
      size_t end = data.length;
      for (size_t i = end; i-- > 0;) {
        if (bytes[i] != '\n') continue;
        if (end > i + 1) each([data subdataWithRange:NSMakeRange(i + 1, end - i - 1)]);
        end = i;
      }
      rest = [data subdataWithRange:NSMakeRange(0, end)];
      if (!at && rest.length) each(rest);
    }
  }
  close(fd);
}

static NSArray<NSString *> *entries(NSString *dir) {
  // Newest first where names are dates. Claude Code's project folders are in no useful order.
  NSArray *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil] ?: @[];
  NSMutableArray *paths = [NSMutableArray new];
  for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)].reverseObjectEnumerator)
    [paths addObject:[dir stringByAppendingPathComponent:name]];
  return paths;
}

// A session continued from another folder can have a file in each: the one written last.
static NSString *claudeFile(NSString *home, NSString *session) {
  NSString *found = nil;
  struct timespec newest = {0};
  for (NSString *project in entries([home stringByAppendingPathComponent:@"projects"])) {
    NSString *path = [project stringByAppendingFormat:@"/%@.jsonl", session];
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st)) continue;
    struct timespec t = st.st_mtimespec;
    if (found && (t.tv_sec < newest.tv_sec || (t.tv_sec == newest.tv_sec && t.tv_nsec <= newest.tv_nsec))) continue;
    found = path;
    newest = t;
  }
  return found;
}

// sessions/YYYY/MM/DD/rollout-TIME-SESSION.jsonl
static NSString *codexFile(NSString *home, NSString *session) {
  NSString *suffix = [NSString stringWithFormat:@"-%@.jsonl", session];
  for (NSString *year in entries([home stringByAppendingPathComponent:@"sessions"]))
    for (NSString *month in entries(year))
      for (NSString *day in entries(month))
        for (NSString *file in entries(day))
          if ([file hasSuffix:suffix]) return file;
  return nil;
}

NSDictionary<NSString *, NSString *> *agentSession(NSString *agent, NSString *session, NSString *home) {
  // The ID becomes part of a path.
  if (!session || !home.absolutePath ||
      [session rangeOfString:@"\\A[A-Za-z0-9_-]{8,128}\\z" options:NSRegularExpressionSearch].location == NSNotFound)
    return @{};
  __block NSString *name = nil, *automatic = nil, *model = nil;
  if ([agent isEqual:@"Claude Code"]) {
    linesFromEnd(claudeFile(home, session), ^(NSData *line) {
      if (!name && has(line, "-title\"")) {
        NSDictionary *d = parse(line);
        if ([d[@"type"] isEqual:@"custom-title"]) name = agentText(d[@"customTitle"]);
        else if (!automatic && [d[@"type"] isEqual:@"ai-title"]) automatic = agentText(d[@"aiTitle"]);
      }
      if (!model && has(line, "\"assistant\"")) {
        NSDictionary *d = parse(line), *message = d[@"message"];
        if (![d[@"type"] isEqual:@"assistant"] || [d[@"isSidechain"] isEqual:@YES] ||
            ![message isKindOfClass:NSDictionary.class]) return;
        NSString *m = agentText(message[@"model"]);
        if (![m hasPrefix:@"<"]) model = m;  // "<synthetic>": a message Claude Code wrote itself.
      }
    }, ^BOOL{ return model && name; });
  } else if ([agent isEqual:@"Codex"]) {
    linesFromEnd([home stringByAppendingPathComponent:@"session_index.jsonl"], ^(NSData *line) {
      if (name || !has(line, session.UTF8String)) return;
      NSDictionary *d = parse(line);
      if ([d[@"id"] isEqual:session]) name = agentText(d[@"thread_name"]);
    }, ^BOOL{ return name != nil; });
    linesFromEnd(codexFile(home, session), ^(NSData *line) {
      if (model || !(has(line, "\"token_usage_record\"") || has(line, "\"turn_context\""))) return;
      NSDictionary *d = parse(line), *payload = d[@"payload"];
      if (([d[@"type"] isEqual:@"token_usage_record"] || [d[@"type"] isEqual:@"turn_context"]) &&
          [payload isKindOfClass:NSDictionary.class]) model = agentText(payload[@"model"]);
    }, ^BOOL{ return model != nil; });
  }
  NSMutableDictionary *found = [NSMutableDictionary new];
  found[@"session"] = name;
  if (!name) found[@"automatic"] = automatic;
  found[@"model"] = model;
  return found;
}
