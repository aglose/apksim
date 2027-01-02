// Paths as strings, and the app's folders. APX_NO_ARC
#import "Foundation_Private.h"
#include <sys/stat.h>
#include <unistd.h>

// Paths without a trailing slash and with single slashes, as these methods return them.
static NSString *squeeze(NSString *path) {
  APXStr s = APXStrOpen(path);
  APXBuf b = {0};
  for (NSUInteger i = 0; i < s.n; i++) {
    uint16_t c = APXAt(&s, i);
    if (c == '/' && ((i && APXAt(&s, i - 1) == '/') || (i && i + 1 == s.n))) continue;
    if (c == '/') { NSUInteger j = i; while (j < s.n && APXAt(&s, j) == '/') j++; if (i && j == s.n) break; }
    APXBufUTF16(&b, &c, 1);
  }
  APXStrClose(&s);
  return APXBufString(&b);
}
static NSUInteger last_slash(NSString *s) {
  return [s rangeOfString:@"/" options:NSBackwardsSearch | NSLiteralSearch].location;
}

@implementation NSString (NSStringPathExtensions)
+ (NSString *)pathWithComponents:(NSArray *)parts {
  NSString *p = [parts firstObject] ?: @"";
  for (NSUInteger i = 1; i < [parts count]; i++) p = [p stringByAppendingPathComponent:[parts objectAtIndex:i]];
  return p;
}
- (NSArray *)pathComponents {
  NSMutableArray *a = [NSMutableArray array];
  if (![self length]) return a;
  if ([self hasPrefix:@"/"]) [a addObject:@"/"];
  for (NSString *part in [self componentsSeparatedByString:@"/"]) if ([part length]) [a addObject:part];
  if ([self length] > 1 && [self hasSuffix:@"/"] && [a count] > ([self hasPrefix:@"/"] ? 1 : 0)) [a addObject:@"/"];
  return a;
}
- (BOOL)isAbsolutePath { return [self hasPrefix:@"/"] || [self hasPrefix:@"~"]; }
- (NSString *)lastPathComponent {
  NSString *s = squeeze(self);
  NSUInteger i = last_slash(s);
  return i == NSNotFound || [s length] == 1 ? s : [s substringFromIndex:i + 1];
}
- (NSString *)stringByDeletingLastPathComponent {
  NSString *s = squeeze(self);
  NSUInteger i = last_slash(s);
  return i == NSNotFound ? @"" : i == 0 ? @"/" : [s substringToIndex:i];
}
- (NSString *)stringByAppendingPathComponent:(NSString *)part {
  if (!part) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  if (![self length]) return squeeze(part);
  return squeeze([[self stringByAppendingString:@"/"] stringByAppendingString:part]);
}
// An extension has no space or slash in it, and the name before it is not empty.
static NSUInteger extension_dot(NSString *s) {
  NSUInteger dot = [s rangeOfString:@"." options:NSBackwardsSearch | NSLiteralSearch].location, slash = last_slash(s);
  if (dot == NSNotFound || dot == 0 || (slash != NSNotFound && dot <= slash + 1) || dot + 1 == [s length])
    return NSNotFound;
  if ([s rangeOfString:@" " options:NSLiteralSearch range:NSMakeRange(dot, [s length] - dot)].length) return NSNotFound;
  return dot;
}
- (NSString *)pathExtension {
  NSString *s = squeeze(self);
  NSUInteger dot = extension_dot(s);
  return dot == NSNotFound ? @"" : [s substringFromIndex:dot + 1];
}
- (NSString *)stringByDeletingPathExtension {
  NSString *s = squeeze(self);
  NSUInteger dot = extension_dot(s);
  if (dot == NSNotFound && [s hasSuffix:@"."] && [s length] > 1) return [s substringToIndex:[s length] - 1];
  return dot == NSNotFound ? s : [s substringToIndex:dot];
}
- (NSString *)stringByAppendingPathExtension:(NSString *)ext {
  if (!ext) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  NSString *s = squeeze(self);
  if (![s length] || [s isEqualToString:@"/"]) return nil;
  return [NSString stringWithFormat:@"%@.%@", s, ext];
}
- (NSString *)stringByAbbreviatingWithTildeInPath {
  NSString *home = NSHomeDirectory(), *s = squeeze(self);
  if ([s isEqualToString:home]) return @"~";
  return [s hasPrefix:[home stringByAppendingString:@"/"]]
             ? [@"~" stringByAppendingString:[s substringFromIndex:[home length]]]
             : s;
}
- (NSString *)stringByExpandingTildeInPath {
  if ([self isEqualToString:@"~"]) return NSHomeDirectory();
  return [self hasPrefix:@"~/"] ? [NSHomeDirectory() stringByAppendingPathComponent:[self substringFromIndex:2]]
                                : squeeze(self);
}
- (NSString *)stringByStandardizingPath {
  NSString *s = [self stringByExpandingTildeInPath];
  if ([s rangeOfString:@"."].length) {
    BOOL absolute = [s hasPrefix:@"/"];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *part in [s pathComponents]) {
      if ([part isEqualToString:@"."]) continue;
      if ([part isEqualToString:@".."] && absolute) { if ([out count] > 1) [out removeLastObject]; continue; }
      [out addObject:part];
    }
    s = [NSString pathWithComponents:out];
  }
  if ([s hasPrefix:@"/private/"]) {
    NSString *shorter = [s substringFromIndex:8];
    if (!access([shorter fileSystemRepresentation], F_OK)) return shorter;
  }
  return s;
}
- (NSString *)stringByResolvingSymlinksInPath {
  NSString *s = [self stringByStandardizingPath], *rest = @"";
  // The part that exists is resolved; what comes after it stays.
  for (NSString *p = s; [p length] > 1; p = [p stringByDeletingLastPathComponent]) {
    char *real = realpath([p fileSystemRepresentation], NULL);
    if (real) {
      NSString *r = [NSString stringWithUTF8String:real];
      free(real);
      return [rest length] ? [r stringByAppendingPathComponent:rest] : r;
    }
    rest = [[p lastPathComponent] stringByAppendingPathComponent:rest];
  }
  return s;
}
- (NSArray *)stringsByAppendingPaths:(NSArray *)paths {
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *p in paths) [a addObject:[self stringByAppendingPathComponent:p]];
  return a;
}
// APFS keeps names as they are written, and finds them however their accents are composed.
- (const char *)fileSystemRepresentation {
  const char *as = [self UTF8String];
  const char *p = as;
  while (p && *p > 0) p++;
  if (!p || !*p || access(as, F_OK) == 0) return as;
  for (NSString *other in @[ [self precomposedStringWithCanonicalMapping], [self decomposedStringWithCanonicalMapping] ])
    if (access([other UTF8String], F_OK) == 0) return [other UTF8String];
  return as;
}
- (BOOL)getFileSystemRepresentation:(char *)out maxLength:(NSUInteger)max {
  const char *path = [self fileSystemRepresentation];
  if (!path || strlen(path) >= max) return NO;
  strcpy(out, path);
  return YES;
}
@end
@implementation NSArray (NSArrayPathExtensions)
- (NSArray *)pathsMatchingExtensions:(NSArray *)types {
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *p in self) if ([types containsObject:[p pathExtension]]) [a addObject:p];
  return a;
}
@end

NSString *APXDataDir(void) {
  static NSString *dir;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const char *p = apx_param("dataDir");
    dir = [squeeze([NSString stringWithUTF8String:p && *p ? p : "/tmp"]) copy];
  });
  return dir;
}
NSString *NSHomeDirectory(void) { return APXDataDir(); }
NSString *NSHomeDirectoryForUser(NSString *user) { return !user || [user isEqualToString:NSUserName()] ? NSHomeDirectory() : nil; }
NSString *NSTemporaryDirectory(void) { return [APXDataDir() stringByAppendingString:@"/tmp/"]; }
NSString *NSOpenStepRootDirectory(void) { return @"/"; }
NSString *NSUserName(void) { return @"mobile"; }
NSString *NSFullUserName(void) { return @"Mobile User"; }
NSArray<NSString *> *NSSearchPathForDirectoriesInDomains(NSSearchPathDirectory dir, NSSearchPathDomainMask mask,
                                                         BOOL expand) {
  static const struct { NSSearchPathDirectory dir; const char *path;
  } known[] = {{NSApplicationDirectory, "Applications"},
               {NSDemoApplicationDirectory, "Applications/Demos"},
               {NSDeveloperApplicationDirectory, "Developer/Applications"},
               {NSAdminApplicationDirectory, "Applications/Utilities"},
               {NSAllApplicationsDirectory, "Applications"},
               {NSDeveloperDirectory, "Developer"},
               {NSCoreServiceDirectory, "Library/CoreServices"},
               {NSPrinterDescriptionDirectory, "Library/Printers/PPDs"},
               {NSLibraryDirectory, "Library"},
               {NSUserDirectory, "Users"},
               {NSDocumentationDirectory, "Library/Documentation"},
               {NSDocumentDirectory, "Documents"},
               {NSAutosavedInformationDirectory, "Library/Autosave Information"},
               {NSDesktopDirectory, "Desktop"},
               {NSCachesDirectory, "Library/Caches"},
               {NSApplicationSupportDirectory, "Library/Application Support"},
               {NSDownloadsDirectory, "Downloads"},
               {NSInputMethodsDirectory, "Library/Input Methods"},
               {NSMoviesDirectory, "Movies"},
               {NSMusicDirectory, "Music"},
               {NSPicturesDirectory, "Pictures"},
               {NSSharedPublicDirectory, "Public"},
               {NSPreferencePanesDirectory, "Library/PreferencePanes"},
               {NSAllLibrariesDirectory, "Library"}};  // the trash is the Mac's alone
  if (dir == NSCoreServiceDirectory) mask &= NSSystemDomainMask;  // is nowhere else
  for (NSUInteger i = 0; i < sizeof known / sizeof *known; i++) {
    if (known[i].dir != dir) continue;
    NSString *p = [NSString stringWithUTF8String:known[i].path];
    NSMutableArray *a = [NSMutableArray array];
    if (mask & NSUserDomainMask) [a addObject:[expand ? APXDataDir() : @"~" stringByAppendingPathComponent:p]];
    if (mask & NSLocalDomainMask && ![p hasPrefix:@"Doc"]) [a addObject:[@"/" stringByAppendingString:p]];
    if (mask & NSSystemDomainMask && [p hasPrefix:@"Library"]) [a addObject:[@"/System/" stringByAppendingString:p]];
    return a;
  }
  return [NSArray array];
}
