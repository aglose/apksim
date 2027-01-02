// NSFileManager. Paths are the container's own. APX_NO_ARC
#import "Foundation_Private.h"
#include <dirent.h>
#include <objc/message.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

#ifndef EXDEV
#define EXDEV 18
#endif
extern int symlink(const char *, const char *), link(const char *, const char *);
extern ssize_t readlink(const char *, char *, size_t);

NSFileAttributeKey const NSFileType = @"NSFileType", NSFileSize = @"NSFileSize",
                         NSFileModificationDate = @"NSFileModificationDate",
                         NSFileReferenceCount = @"NSFileReferenceCount",
                         NSFileDeviceIdentifier = @"NSFileDeviceIdentifier",
                         NSFileOwnerAccountName = @"NSFileOwnerAccountName",
                         NSFileGroupOwnerAccountName = @"NSFileGroupOwnerAccountName",
                         NSFilePosixPermissions = @"NSFilePosixPermissions", NSFileSystemNumber = @"NSFileSystemNumber",
                         NSFileSystemFileNumber = @"NSFileSystemFileNumber",
                         NSFileExtensionHidden = @"NSFileExtensionHidden", NSFileCreationDate = @"NSFileCreationDate",
                         NSFileOwnerAccountID = @"NSFileOwnerAccountID",
                         NSFileGroupOwnerAccountID = @"NSFileGroupOwnerAccountID",
                         NSFileProtectionKey = @"NSFileProtectionKey", NSFileSystemSize = @"NSFileSystemSize",
                         NSFileSystemFreeSize = @"NSFileSystemFreeSize", NSFileSystemNodes = @"NSFileSystemNodes",
                         NSFileSystemFreeNodes = @"NSFileSystemFreeNodes", NSFileImmutable = @"NSFileImmutable",
                         NSFileAppendOnly = @"NSFileAppendOnly", NSFileBusy = @"NSFileBusy",
                         NSFileHFSCreatorCode = @"NSFileHFSCreatorCode", NSFileHFSTypeCode = @"NSFileHFSTypeCode";
NSFileAttributeType const NSFileTypeDirectory = @"NSFileTypeDirectory", NSFileTypeRegular = @"NSFileTypeRegular",
    NSFileTypeSymbolicLink = @"NSFileTypeSymbolicLink", NSFileTypeSocket = @"NSFileTypeSocket",
    NSFileTypeCharacterSpecial = @"NSFileTypeCharacterSpecial", NSFileTypeBlockSpecial = @"NSFileTypeBlockSpecial",
    NSFileTypeUnknown = @"NSFileTypeUnknown";
NSFileProtectionType const NSFileProtectionNone = @"NSFileProtectionNone",
                           NSFileProtectionComplete = @"NSFileProtectionComplete",
                           NSFileProtectionCompleteUnlessOpen = @"NSFileProtectionCompleteUnlessOpen",
                           NSFileProtectionCompleteUntilFirstUserAuthentication =
                               @"NSFileProtectionCompleteUntilFirstUserAuthentication";

#define FS(path) [(path) fileSystemRepresentation]
static BOOL fail(int err, NSString *path, BOOL writing, NSError **error) {
  if (error) *error = APXPosixError(err, path, writing);
  return NO;
}
#define CHECK_PATH(p) \
  if (!(p)) APXRaise(NSInvalidArgumentException, @"*** %@: nil path argument", APXMethodName(self, _cmd))

// Names in a folder, in no order, as iOS returns them; here sorted, so that runs are alike.
static NSArray *names_in(NSString *path, int *err) {
  DIR *d = opendir(FS(path));
  if (!d) { *err = errno; return nil; }
  NSMutableArray *a = [NSMutableArray array];
  for (struct dirent *e; (e = readdir(d));) {
    if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
    NSString *name = [NSString stringWithUTF8String:e->d_name];
    if (name) [a addObject:name];
  }
  closedir(d);
  *err = 0;
  return [a sortedArrayUsingSelector:@selector(compare:)];
}

@interface _APXDirectoryEnumerator : NSDirectoryEnumerator {
  @package
  NSString *_root;
  NSURL *_url;  // when it returns URLs
  NSMutableArray *_levels;  // per level: names still to come, last first
  NSMutableArray *_prefixes;
  NSString *_current;
  NSDirectoryEnumerationOptions _options;
  BOOL (^_handler)(NSURL *, NSError *);
  BOOL _skip, _stopped, _enter;
  NSUInteger _level;
}
@end

@implementation NSFileManager { id<NSFileManagerDelegate> _delegate; }
+ (NSFileManager *)defaultManager {
  static NSFileManager *m;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ m = [[self alloc] init]; });
  return m;
}
- (id<NSFileManagerDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSFileManagerDelegate>)d { _delegate = d; }

static NSDate *date_of(struct timespec t) {
  return [NSDate dateWithTimeIntervalSince1970:(double)t.tv_sec + (double)t.tv_nsec / 1e9];
}
extern int apx_set_file_flags(const char *path, unsigned flags);
extern unsigned apx_file_flags(const char *path);
extern int apx_set_mtime(const char *path, double seconds), apx_set_birth(const char *path, double seconds);  // runtime/foundation.c
// As APFS does: a file that was changed before it was created was created then.
NSDate *APXCreationDate(const char *path, const struct stat *st) {
  extern bool apx_birth(const char *path, double *seconds);  // runtime/foundation.c
  double set;
  NSDate *date = apx_birth(path, &set) ? [NSDate dateWithTimeIntervalSince1970:set]
                 : date_of(st->st_birthtimespec.tv_sec ? st->st_birthtimespec : st->st_ctimespec);
  return [date earlierDate:date_of(st->st_mtimespec)];
}
- (NSDictionary *)attributesOfItemAtPath:(NSString *)path error:(NSError **)error {
  CHECK_PATH(path);
  struct stat st;
  if (lstat(FS(path), &st)) { fail(errno, path, NO, error); return nil; }
  mode_t m = st.st_mode;
  NSString *type = S_ISDIR(m)   ? NSFileTypeDirectory
                   : S_ISREG(m) ? NSFileTypeRegular
                   : S_ISLNK(m) ? NSFileTypeSymbolicLink
                                : NSFileTypeUnknown;
  unsigned flags = apx_file_flags(FS(path));
  if ((m & 0170000) == 0140000) type = NSFileTypeSocket;
  if ((m & 0170000) == 0020000) type = NSFileTypeCharacterSpecial;
  if ((m & 0170000) == 0060000) type = NSFileTypeBlockSpecial;
  NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:@{
    NSFileType : type, NSFileSize : @(st.st_size), NSFileModificationDate : date_of(st.st_mtimespec),
    NSFileCreationDate : APXCreationDate(FS(path), &st),
    NSFilePosixPermissions : @(m & 07777), NSFileReferenceCount : @(st.st_nlink), NSFileSystemNumber : @(st.st_dev),
    NSFileSystemFileNumber : @(st.st_ino), NSFileOwnerAccountID : @(501), NSFileGroupOwnerAccountID : @(501),
    NSFileOwnerAccountName : @"mobile", NSFileGroupOwnerAccountName : @"mobile", NSFileExtensionHidden : @NO,
    NSFileImmutable : @((flags & 1) != 0), NSFileAppendOnly : @((flags & 2) != 0)}];
  if (S_ISREG(m)) [d setObject:NSFileProtectionCompleteUntilFirstUserAuthentication forKey:NSFileProtectionKey];
  return d;
}
- (BOOL)setAttributes:(NSDictionary *)attrs ofItemAtPath:(NSString *)path error:(NSError **)error {
  CHECK_PATH(path);
  struct stat st;
  if (lstat(FS(path), &st)) return fail(errno, path, YES, error);
  // UNDOCUMENTED: a file that must not change can only be marked as one that may.
  unsigned had = apx_file_flags(FS(path)), flags = had;
  if (attrs[NSFileImmutable]) flags = (flags & ~1u) | ([attrs[NSFileImmutable] boolValue] ? 1 : 0);
  if (attrs[NSFileAppendOnly]) flags = (flags & ~2u) | ([attrs[NSFileAppendOnly] boolValue] ? 2 : 0);
  if (flags & had && (attrs[NSFilePosixPermissions] || attrs[NSFileModificationDate] || attrs[NSFileCreationDate])) return fail(EPERM, path, YES, error);
  NSNumber *mode = [attrs objectForKey:NSFilePosixPermissions];
  if (mode && chmod(FS(path), (mode_t)[mode unsignedShortValue])) return fail(errno, path, YES, error);
  NSDate *date = [attrs objectForKey:NSFileModificationDate];
  if (date && isfinite([date timeIntervalSince1970])) {
    if (apx_set_mtime(FS(path), [date timeIntervalSince1970])) return fail(errno, path, YES, error);
  }
  if ((date = [attrs objectForKey:NSFileCreationDate])) apx_set_birth(FS(path), [date timeIntervalSince1970]);
  if (flags != had) apx_set_file_flags(FS(path), flags);  // the host refuses to open such a file for writing, to move it and to remove it
  return YES;  // protection classes do not exist here
}
- (NSDictionary *)attributesOfFileSystemForPath:(NSString *)path error:(NSError **)error {
  CHECK_PATH(path);
  extern int apx_disk_space(const char *path, uint64_t out[4]);
  uint64_t n[4];  // bytes, free bytes, nodes, free nodes
  if (apx_disk_space(FS(path), n)) { fail(errno, path, NO, error); return nil; }
  return @{
    NSFileSystemSize : @(n[0]),
    NSFileSystemFreeSize : @(n[1]),
    NSFileSystemNodes : @(n[2]),
    NSFileSystemFreeNodes : @(n[3]),
    NSFileSystemNumber : @1
  };
}

static int make_dir(NSString *path, BOOL parents) {
  if (!mkdir(FS(path), 0755)) return 0;
  int err = errno;
  struct stat st;
  if (err == EEXIST && parents) return !stat(FS(path), &st) && S_ISDIR(st.st_mode) ? 0 : EEXIST;
  if (err != ENOENT || !parents) return err;
  NSString *up = [path stringByDeletingLastPathComponent];
  if (![up length] || [up isEqualToString:path] || (err = make_dir(up, YES))) return err;
  return mkdir(FS(path), 0755) && errno != EEXIST ? errno : 0;
}
- (BOOL)createDirectoryAtPath:(NSString *)path
    withIntermediateDirectories:(BOOL)parents
                     attributes:(NSDictionary *)attrs
                          error:(NSError **)error {
  if (!path) { if (error) *error = APXCocoaError(NSFileNoSuchFileError, nil); return NO; }
  int err = make_dir(path, parents);
  if (err) return fail(err, path, YES, error);
  return attrs ? [self setAttributes:attrs ofItemAtPath:path error:error] : YES;
}
- (BOOL)createDirectoryAtURL:(NSURL *)url withIntermediateDirectories:(BOOL)parents attributes:(NSDictionary *)attrs
                       error:(NSError **)error {
  return [self createDirectoryAtPath:[url path] withIntermediateDirectories:parents attributes:attrs error:error];
}
- (NSArray *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error {
  CHECK_PATH(path);
  int err;
  NSArray *a = names_in(path, &err);
  if (!a) fail(err, path, NO, error);
  return a;
}
- (NSArray *)subpathsOfDirectoryAtPath:(NSString *)path error:(NSError **)error {
  int err;
  if (!names_in(path, &err)) { fail(err, path, NO, error); return nil; }
  return [[self enumeratorAtPath:path] allObjects];
}
- (NSArray *)subpathsAtPath:(NSString *)path { return [self subpathsOfDirectoryAtPath:path error:NULL]; }
- (NSArray *)contentsOfDirectoryAtURL:(NSURL *)url includingPropertiesForKeys:(NSArray *)keys
                              options:(NSDirectoryEnumerationOptions)options error:(NSError **)error {
  NSArray *names = [self contentsOfDirectoryAtPath:[url path] error:error];
  if (!names) return nil;
  return [[self enumeratorAtURL:url includingPropertiesForKeys:keys
                         options:options | NSDirectoryEnumerationSkipsSubdirectoryDescendants
                    errorHandler:nil] allObjects];
}
- (BOOL)createSymbolicLinkAtPath:(NSString *)path withDestinationPath:(NSString *)to error:(NSError **)error {
  CHECK_PATH(path);
  return symlink(FS(to), FS(path)) ? fail(errno, path, YES, error) : YES;
}
- (NSString *)destinationOfSymbolicLinkAtPath:(NSString *)path error:(NSError **)error {
  CHECK_PATH(path);
  char to[4096];
  ssize_t n = readlink(FS(path), to, sizeof to);
  if (n < 0) { fail(errno, path, NO, error); return nil; }
  return APXStringUTF8(to, (NSUInteger)n);
}

static int copy_file(const char *from, const char *to, const struct stat *st) {
  int in = open(from, O_RDONLY | O_CLOEXEC);
  if (in < 0) return errno;
  int out = open(to, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, st->st_mode & 0777), err = out < 0 ? errno : 0;
  char *buf = malloc(1 << 16);
  while (!err) {
    ssize_t n = read(in, buf, 1 << 16);
    if (n < 0) err = errno;
    if (n <= 0) break;
    for (ssize_t at = 0, w; at < n; at += w)
      if ((w = write(out, buf + at, (size_t)(n - at))) < 0) {
        err = errno;
        break;
      }
  }
  free(buf);
  close(in);
  if (out >= 0) close(out);
  return err;
}
// A copy has the dates of what it was made from.
static void copy_dates(const char *from, const char *to, const struct stat *st) {
  apx_set_mtime(to, [date_of(st->st_mtimespec) timeIntervalSince1970]);
  apx_set_birth(to, [APXCreationDate(from, st) timeIntervalSince1970]);
}
// What the delegate says before something is done with a file, and after it failed. The methods with URLs are asked first.
enum { COPYING, MOVING, LINKING, REMOVING };
static BOOL may(NSFileManager *m, int op, NSString *a, NSString *b) {
  const SEL urls[] = {@selector(fileManager:shouldCopyItemAtURL:toURL:), @selector(fileManager:shouldMoveItemAtURL:toURL:),
                             @selector(fileManager:shouldLinkItemAtURL:toURL:), @selector(fileManager:shouldRemoveItemAtURL:)},
                   paths[] = {@selector(fileManager:shouldCopyItemAtPath:toPath:), @selector(fileManager:shouldMoveItemAtPath:toPath:),
                              @selector(fileManager:shouldLinkItemAtPath:toPath:), @selector(fileManager:shouldRemoveItemAtPath:)};
  id d = m.delegate;
  typedef BOOL (*Ask)(id, SEL, NSFileManager *, id, id);
  if (!d) return YES;
  if ([d respondsToSelector:urls[op]])
    return ((Ask)objc_msgSend)(d, urls[op], m, [NSURL fileURLWithPath:a], b ? [NSURL fileURLWithPath:b] : nil);
  return ![d respondsToSelector:paths[op]] || ((Ask)objc_msgSend)(d, paths[op], m, a, b);
}
// YES when the delegate wants to go on after an error.
static BOOL failed(NSFileManager *m, int op, int err, NSString *a, NSString *b, NSError **error) {
  const SEL urls[] = {@selector(fileManager:shouldProceedAfterError:copyingItemAtURL:toURL:),
                             @selector(fileManager:shouldProceedAfterError:movingItemAtURL:toURL:),
                             @selector(fileManager:shouldProceedAfterError:linkingItemAtURL:toURL:),
                             @selector(fileManager:shouldProceedAfterError:removingItemAtURL:)},
                   paths[] = {@selector(fileManager:shouldProceedAfterError:copyingItemAtPath:toPath:),
                              @selector(fileManager:shouldProceedAfterError:movingItemAtPath:toPath:),
                              @selector(fileManager:shouldProceedAfterError:linkingItemAtPath:toPath:),
                              @selector(fileManager:shouldProceedAfterError:removingItemAtPath:)};
  id d = m.delegate;
  typedef BOOL (*Ask)(id, SEL, NSFileManager *, NSError *, id, id);
  NSError *e = APXPosixError(err, err == EEXIST && b ? b : a, YES);
  BOOL on = NO;
  if ([d respondsToSelector:urls[op]])
    on = ((Ask)objc_msgSend)(d, urls[op], m, e, [NSURL fileURLWithPath:a], b ? [NSURL fileURLWithPath:b] : nil);
  else if ([d respondsToSelector:paths[op]]) on = ((Ask)objc_msgSend)(d, paths[op], m, e, a, b);
  if (!on && error) *error = e;
  return on;
}
// Copies or links a file or a folder with all that is in it. NO when it stopped at an error.
static BOOL duplicate(NSFileManager *m, int op, NSString *from, NSString *to, NSError **error) {
  struct stat st, there;
  int err = 0;
  if (!may(m, op, from, to)) return YES;
  if (lstat(FS(from), &st)) return failed(m, op, errno, from, to, error);
  if (!lstat(FS(to), &there)) return failed(m, op, EEXIST, from, to, error);
  if (S_ISDIR(st.st_mode)) {
    NSArray *names = names_in(from, &err);
    if (!names) return failed(m, op, err, from, to, error);
    if (mkdir(FS(to), 0700 | (st.st_mode & 0777))) return failed(m, op, errno, from, to, error);
    for (NSString *name in names)
      if (!duplicate(m, op, [from stringByAppendingPathComponent:name], [to stringByAppendingPathComponent:name], error)) return NO;
    if (op == COPYING && chmod(FS(to), st.st_mode & 0777)) return failed(m, op, errno, from, to, error);
  } else if (op == LINKING) {
    return !link(FS(from), FS(to)) || failed(m, op, errno, from, to, error);
  } else if (S_ISLNK(st.st_mode)) {
    char dest[4096];
    ssize_t n = readlink(FS(from), dest, sizeof dest - 1);
    dest[n < 0 ? 0 : n] = 0;
    return (n >= 0 && !symlink(dest, FS(to))) || failed(m, op, errno, from, to, error);
  } else if ((err = copy_file(FS(from), FS(to), &st))) {
    return failed(m, op, err, from, to, error);
  }
  if (op == COPYING) copy_dates(FS(from), FS(to), &st);
  return YES;
}
#define CHECK_BOTH(from, to) \
  if (!(from) || !(to)) \
    APXRaise(NSInvalidArgumentException, @"*** %@: %s is nil", APXMethodName(self, _cmd), (from) ? "destination path" : "source path")
- (BOOL)copyItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error {
  CHECK_BOTH(from, to);
  struct stat st;
  if (lstat(FS(from), &st)) return fail(errno, from, NO, error);
  return duplicate(self, COPYING, from, to, error);
}
- (BOOL)linkItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error {
  CHECK_BOTH(from, to);
  return duplicate(self, LINKING, from, to, error);
}
// Without what the delegate says.
static int remove_all(NSString *path) {
  struct stat st;
  if (lstat(FS(path), &st)) return errno;
  if (!S_ISDIR(st.st_mode)) return unlink(FS(path)) ? errno : 0;
  int err;
  NSArray *names = names_in(path, &err);
  if (!names) return err;
  for (NSString *name in names) if ((err = remove_all([path stringByAppendingPathComponent:name]))) return err;
  return rmdir(FS(path)) ? errno : 0;
}
- (NSString *)_apxAbsolute:(NSString *)path {
  return [path isAbsolutePath] ? path : [[self currentDirectoryPath] stringByAppendingPathComponent:path];
}
- (BOOL)moveItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error {
  CHECK_BOTH(from, to);
  from = [self _apxAbsolute:from];
  to = [self _apxAbsolute:to];
  struct stat st, there;
  if (!may(self, MOVING, from, to)) return YES;
  if (lstat(FS(from), &st)) return failed(self, MOVING, errno, from, to, error);
  if (!lstat(FS(to), &there)) return failed(self, MOVING, EEXIST, from, to, error);
  if (!rename(FS(from), FS(to))) return YES;
  if (errno != EXDEV) return failed(self, MOVING, errno, from, to, error);
  id<NSFileManagerDelegate> asked = _delegate;
  _delegate = nil;  // it was asked about the whole
  NSError *e = nil;
  int err = 0;
  BOOL ok = duplicate(self, COPYING, from, to, &e);
  _delegate = asked;
  if (ok) err = remove_all(from);
  else err = (int)[e.userInfo[NSUnderlyingErrorKey] code];
  return !err || failed(self, MOVING, err, from, to, error);
}
static BOOL remove_item(NSFileManager *m, NSString *path, NSError **error) {
  struct stat st;
  if (!may(m, REMOVING, path, nil)) return YES;
  if (lstat(FS(path), &st)) return failed(m, REMOVING, errno, path, nil, error);
  if (!S_ISDIR(st.st_mode)) return !unlink(FS(path)) || failed(m, REMOVING, errno, path, nil, error);
  int err;
  NSArray *names = names_in(path, &err);
  if (!names) return failed(m, REMOVING, err, path, nil, error);
  for (NSString *name in names) if (!remove_item(m, [path stringByAppendingPathComponent:name], error)) return NO;
  return !rmdir(FS(path)) || failed(m, REMOVING, errno, path, nil, error);
}
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error {
  CHECK_PATH(path);
  struct stat st;
  if (strlen(FS(path)) >= 1024) return fail(ENAMETOOLONG, path, YES, error);  // Darwin's PATH_MAX, which is less than here
  BOOL folder = !lstat(FS(path), &st) && S_ISDIR(st.st_mode);
  if (_delegate) return remove_item(self, folder ? [self _apxAbsolute:path] : path, error);
  int err = remove_all(path);
  return err ? fail(err, path, YES, error) : YES;
}
- (BOOL)copyItemAtURL:(NSURL *)a toURL:(NSURL *)b error:(NSError **)e {
  return [self copyItemAtPath:[a path] toPath:[b path] error:e];
}
- (BOOL)moveItemAtURL:(NSURL *)a toURL:(NSURL *)b error:(NSError **)e {
  return [self moveItemAtPath:[a path] toPath:[b path] error:e];
}
- (BOOL)linkItemAtURL:(NSURL *)a toURL:(NSURL *)b error:(NSError **)e {
  return [self linkItemAtPath:[a path] toPath:[b path] error:e];
}
- (BOOL)removeItemAtURL:(NSURL *)url error:(NSError **)e { return [self removeItemAtPath:[url path] error:e]; }
- (BOOL)replaceItemAtURL:(NSURL *)old
           withItemAtURL:(NSURL *)new
          backupItemName:(NSString *)backup
                 options:(NSFileManagerItemReplacementOptions)options
        resultingItemURL:(NSURL **)result
                   error:(NSError **)error {
  NSString *at = [old path], *keep = nil;
  if ([self fileExistsAtPath:at]) {
    NSString *name = backup ?: [NSString stringWithFormat:@".%@.replaced", [at lastPathComponent]];
    keep = [[at stringByDeletingLastPathComponent] stringByAppendingPathComponent:name];
    [self removeItemAtPath:keep error:NULL];
    if (![self moveItemAtPath:at toPath:keep error:error]) return NO;
  }
  if (![self moveItemAtPath:[new path] toPath:at error:error]) {
    if (keep) [self moveItemAtPath:keep toPath:at error:NULL];
    return NO;
  }
  if (keep && !(options & NSFileManagerItemReplacementWithoutDeletingBackupItem))
    [self removeItemAtPath:keep error:NULL];
  if (result) *result = old;
  return YES;
}

- (NSString *)currentDirectoryPath {
  char p[4096];
  return getcwd(p, sizeof p) ? [NSString stringWithUTF8String:p] : @"";  // a folder that was removed has no path
}
- (BOOL)changeCurrentDirectoryPath:(NSString *)path { return path && !chdir(FS(path)); }
- (BOOL)fileExistsAtPath:(NSString *)path { return [self fileExistsAtPath:path isDirectory:NULL]; }
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)dir {
  struct stat st;
  if (![path length] || stat(FS(path), &st)) { if (dir) *dir = NO; return NO; }
  if (dir) *dir = S_ISDIR(st.st_mode);
  return YES;
}
- (BOOL)isReadableFileAtPath:(NSString *)path { return [path length] && !access(FS(path), R_OK); }
- (BOOL)isWritableFileAtPath:(NSString *)path { return [path length] && !access(FS(path), W_OK); }
- (BOOL)isExecutableFileAtPath:(NSString *)path { return [path length] && !access(FS(path), X_OK); }
- (BOOL)isDeletableFileAtPath:(NSString *)path {
  return [path length] && !access(FS([path stringByDeletingLastPathComponent]), W_OK);
}
- (BOOL)contentsEqualAtPath:(NSString *)a andPath:(NSString *)b {
  struct stat x, y;  // a link is not what it leads to
  if (![a length] || ![b length] || lstat(FS(a), &x) || lstat(FS(b), &y) || (x.st_mode & S_IFMT) != (y.st_mode & S_IFMT)) return NO;
  if (S_ISLNK(x.st_mode))
    return [[self destinationOfSymbolicLinkAtPath:a error:NULL] isEqual:[self destinationOfSymbolicLinkAtPath:b error:NULL]];
  if (!S_ISDIR(x.st_mode))
    return x.st_size == y.st_size && [[NSData dataWithContentsOfFile:a] isEqualToData:[NSData dataWithContentsOfFile:b]];
  NSArray *names = [self contentsOfDirectoryAtPath:a error:NULL];
  if (![names isEqualToArray:[self contentsOfDirectoryAtPath:b error:NULL]]) return NO;
  for (NSString *n in names)
    if (![self contentsEqualAtPath:[a stringByAppendingPathComponent:n] andPath:[b stringByAppendingPathComponent:n]])
      return NO;
  return YES;
}
- (NSString *)displayNameAtPath:(NSString *)path { return [path lastPathComponent]; }
- (NSData *)contentsAtPath:(NSString *)path { return path ? [NSData dataWithContentsOfFile:path] : nil; }
- (BOOL)createFileAtPath:(NSString *)path contents:(NSData *)data attributes:(NSDictionary *)attrs {
  if (![path length] || ![data ?: [NSData data] writeToFile:path options:0 error:NULL]) return NO;
  if (attrs) [self setAttributes:attrs ofItemAtPath:path error:NULL];
  return YES;
}
- (const char *)fileSystemRepresentationWithPath:(NSString *)path { return FS(path); }
- (NSString *)stringWithFileSystemRepresentation:(const char *)s length:(NSUInteger)n {
  return APXStringUTF8(s, n) ?: @"";
}

- (NSURL *)temporaryDirectory { return [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]; }
- (NSArray *)URLsForDirectory:(NSSearchPathDirectory)dir inDomains:(NSSearchPathDomainMask)mask {
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *p in NSSearchPathForDirectoriesInDomains(dir, mask, YES))
    [a addObject:[NSURL fileURLWithPath:p isDirectory:YES]];
  return a;
}
- (NSURL *)URLForDirectory:(NSSearchPathDirectory)dir
                  inDomain:(NSSearchPathDomainMask)domain
         appropriateForURL:(NSURL *)near
                    create:(BOOL)create
                     error:(NSError **)error {
  NSString *p;
  if (dir == NSItemReplacementDirectory) {
    p = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[@"NSIRD_" stringByAppendingString:[[NSUUID UUID] UUIDString]]];
    create = YES;
  } else {
    p = [NSSearchPathForDirectoriesInDomains(dir, domain, YES) firstObject];
  }
  if (!p) { if (error) *error = APXCocoaError(NSFileNoSuchFileError, nil); return nil; }
  if (create && ![self createDirectoryAtPath:p withIntermediateDirectories:YES attributes:nil error:error]) return nil;
  return [NSURL fileURLWithPath:p isDirectory:YES];
}
- (NSURL *)containerURLForSecurityApplicationGroupIdentifier:(NSString *)group {
  if (!group) return nil;  // any group is granted: entitlements are not read
  NSString *p = [[APXDataDir() stringByAppendingPathComponent:@"Shared/AppGroup"] stringByAppendingPathComponent:group];
  make_dir(p, YES);
  return [NSURL fileURLWithPath:p isDirectory:YES];
}
- (id<NSObject, NSCopying, NSCoding>)ubiquityIdentityToken { return nil; }  // nobody is signed in to iCloud
- (NSURL *)URLForUbiquityContainerIdentifier:(NSString *)identifier { return nil; }

- (NSDirectoryEnumerator *)enumeratorAtPath:(NSString *)path {
  int err;
  NSArray *names = path ? names_in(path, &err) : nil;
  if (!names) return nil;
  _APXDirectoryEnumerator *e = [[[_APXDirectoryEnumerator alloc] init] autorelease];
  e->_root = [path copy];
  e->_levels = [[NSMutableArray alloc]
      initWithObjects:[[[[names reverseObjectEnumerator] allObjects] mutableCopy] autorelease], nil];
  e->_prefixes = [[NSMutableArray alloc] initWithObjects:@"", nil];
  return e;
}
- (NSDirectoryEnumerator *)enumeratorAtURL:(NSURL *)url includingPropertiesForKeys:(NSArray *)keys
                                   options:(NSDirectoryEnumerationOptions)options
                              errorHandler:(BOOL (^)(NSURL *, NSError *))handler {
  _APXDirectoryEnumerator *e = (_APXDirectoryEnumerator *)[self enumeratorAtPath:[url path]];
  if (!e) {
    if (handler) handler(url, APXPosixError(ENOENT, [url path], NO));
    e = [[[_APXDirectoryEnumerator alloc] init] autorelease];
  }
  e->_url = [url retain];
  e->_options = options;
  e->_handler = [handler copy];
  return e;
}
@end

@implementation NSDirectoryEnumerator
- (NSDictionary *)fileAttributes { return nil; }
- (NSDictionary *)directoryAttributes { return nil; }
- (void)skipDescendents {}
- (void)skipDescendants { [self skipDescendents]; }
- (NSUInteger)level { return 0; }
@end
@implementation _APXDirectoryEnumerator
// One at a time, so that skipDescendants works in a for-in loop.
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return [super countByEnumeratingWithState:s objects:b count:1];
}
- (void)dealloc {
  [_root release];
  [_url release];
  [_levels release];
  [_prefixes release];
  [_current release];
  [_handler release];
  [super dealloc];
}
- (NSString *)_apxCurrentPath { return [_root stringByAppendingPathComponent:_current]; }
- (id)nextObject {
  if (_enter && !_skip && !_stopped) {  // go into the folder that was returned last
    int err;
    NSArray *names = names_in([self _apxCurrentPath], &err);
    if (names) {
      [_levels addObject:[[[[names reverseObjectEnumerator] allObjects] mutableCopy] autorelease]];
      [_prefixes addObject:_current];
    } else if (_handler && !_handler([NSURL fileURLWithPath:[self _apxCurrentPath]],
                                     APXPosixError(err, [self _apxCurrentPath], NO))) {
      _stopped = YES;
    }
  }
  _enter = _skip = NO;
  while (!_stopped && [_levels count]) {
    NSMutableArray *names = [_levels lastObject];
    if (![names count]) {
      [_levels removeLastObject];
      [_prefixes removeLastObject];
      continue;
    }
    NSString *name = [[[names lastObject] retain] autorelease];
    [names removeLastObject];
    if (_options & NSDirectoryEnumerationSkipsHiddenFiles && [name hasPrefix:@"."]) continue;
    _level = [_levels count];
    [_current release];
    _current = [[[_prefixes lastObject] stringByAppendingPathComponent:name] retain];
    struct stat st;
    NSString *path = [self _apxCurrentPath];
    BOOL dir = !lstat(FS(path), &st) && S_ISDIR(st.st_mode);
    BOOL package = [@[@"app", @"bundle", @"framework"] containsObject:[name pathExtension]];
    _enter = dir && !(_options & NSDirectoryEnumerationSkipsSubdirectoryDescendants) &&
             !(package && _options & NSDirectoryEnumerationSkipsPackageDescendants);
    return _url ? (id)[NSURL fileURLWithPath:path isDirectory:dir] : [[_current retain] autorelease];
  }
  return nil;
}
- (NSDictionary *)fileAttributes {
  return _current ? [[NSFileManager defaultManager] attributesOfItemAtPath:[self _apxCurrentPath] error:NULL] : nil;
}
- (NSDictionary *)directoryAttributes {
  return [[NSFileManager defaultManager] attributesOfItemAtPath:_root error:NULL];
}
- (void)skipDescendents { _skip = YES; }
- (NSUInteger)level { return _level; }
@end

@implementation NSDictionary (NSFileAttributes)
- (unsigned long long)fileSize { return [[self objectForKey:NSFileSize] unsignedLongLongValue]; }
- (NSDate *)fileModificationDate { return [self objectForKey:NSFileModificationDate]; }
- (NSString *)fileType { return [self objectForKey:NSFileType]; }
- (NSUInteger)filePosixPermissions { return [[self objectForKey:NSFilePosixPermissions] unsignedIntegerValue]; }
- (NSDate *)fileCreationDate { return [self objectForKey:NSFileCreationDate]; }
@end
