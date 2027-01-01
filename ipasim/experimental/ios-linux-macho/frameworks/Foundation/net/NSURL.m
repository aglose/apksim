#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Net_Private.h"
#import <objc/runtime.h>
#include <errno.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>

NSString *const NSURLFileScheme = @"file";
#define KEY(k) NSURLResourceKey const k = @#k;
KEY(NSURLNameKey) KEY(NSURLLocalizedNameKey) KEY(NSURLIsRegularFileKey) KEY(NSURLIsDirectoryKey) KEY(NSURLIsSymbolicLinkKey)
KEY(NSURLIsPackageKey) KEY(NSURLIsHiddenKey) KEY(NSURLIsReadableKey) KEY(NSURLIsWritableKey) KEY(NSURLCreationDateKey)
KEY(NSURLContentModificationDateKey) KEY(NSURLFileSizeKey) KEY(NSURLParentDirectoryURLKey)
KEY(NSURLIsExcludedFromBackupKey) KEY(NSURLTotalFileAllocatedSizeKey) KEY(NSURLFileAllocatedSizeKey)
KEY(NSURLTypeIdentifierKey) KEY(NSURLVolumeAvailableCapacityKey) KEY(NSURLVolumeAvailableCapacityForImportantUsageKey)
KEY(NSURLVolumeTotalCapacityKey) KEY(NSURLIsExecutableKey) KEY(NSURLContentAccessDateKey) KEY(NSURLAttributeModificationDateKey)
KEY(NSURLIsVolumeKey) KEY(NSURLFileResourceTypeKey) KEY(NSURLContentTypeKey)
KEY(NSURLIsApplicationKey) KEY(NSURLApplicationIsScriptableKey) KEY(NSURLIsSystemImmutableKey)
KEY(NSURLIsUserImmutableKey) KEY(NSURLHasHiddenExtensionKey) KEY(NSURLLinkCountKey) KEY(NSURLVolumeURLKey)
KEY(NSURLLocalizedTypeDescriptionKey) KEY(NSURLLabelNumberKey) KEY(NSURLLocalizedLabelKey)
KEY(NSURLFileResourceIdentifierKey) KEY(NSURLVolumeIdentifierKey) KEY(NSURLPreferredIOBlockSizeKey)
KEY(NSURLFileSecurityKey) KEY(NSURLTagNamesKey) KEY(NSURLCanonicalPathKey) KEY(NSURLIsMountTriggerKey)
KEY(NSURLGenerationIdentifierKey) KEY(NSURLDocumentIdentifierKey) KEY(NSURLAddedToDirectoryDateKey)
KEY(NSURLQuarantinePropertiesKey) KEY(NSURLVolumeLocalizedFormatDescriptionKey)
KEY(NSURLVolumeAvailableCapacityForOpportunisticUsageKey) KEY(NSURLVolumeResourceCountKey)
KEY(NSURLVolumeSupportsPersistentIDsKey) KEY(NSURLVolumeSupportsSymbolicLinksKey) KEY(NSURLVolumeSupportsHardLinksKey)
KEY(NSURLVolumeSupportsJournalingKey) KEY(NSURLVolumeIsJournalingKey) KEY(NSURLVolumeSupportsSparseFilesKey)
KEY(NSURLVolumeSupportsZeroRunsKey) KEY(NSURLVolumeSupportsCaseSensitiveNamesKey)
KEY(NSURLVolumeSupportsCasePreservedNamesKey) KEY(NSURLVolumeSupportsRootDirectoryDatesKey)
KEY(NSURLVolumeSupportsVolumeSizesKey) KEY(NSURLVolumeSupportsRenamingKey) KEY(NSURLVolumeSupportsAdvisoryFileLockingKey)
KEY(NSURLVolumeSupportsExtendedSecurityKey) KEY(NSURLVolumeIsBrowsableKey) KEY(NSURLVolumeMaximumFileSizeKey)
KEY(NSURLVolumeIsEjectableKey) KEY(NSURLVolumeIsRemovableKey) KEY(NSURLVolumeIsInternalKey)
KEY(NSURLVolumeIsAutomountedKey) KEY(NSURLVolumeIsLocalKey) KEY(NSURLVolumeIsReadOnlyKey) KEY(NSURLVolumeCreationDateKey)
KEY(NSURLVolumeURLForRemountingKey) KEY(NSURLVolumeUUIDStringKey) KEY(NSURLVolumeNameKey) KEY(NSURLVolumeLocalizedNameKey)
KEY(NSURLVolumeIsEncryptedKey) KEY(NSURLVolumeIsRootFileSystemKey) KEY(NSURLVolumeSupportsCompressionKey)
KEY(NSURLVolumeSupportsFileCloningKey) KEY(NSURLVolumeSupportsSwapRenamingKey)
KEY(NSURLVolumeSupportsExclusiveRenamingKey) KEY(NSURLVolumeSupportsImmutableFilesKey)
KEY(NSURLVolumeSupportsAccessPermissionsKey) KEY(NSURLIsUbiquitousItemKey)
KEY(NSURLUbiquitousItemHasUnresolvedConflictsKey) KEY(NSURLUbiquitousItemIsDownloadingKey)
KEY(NSURLUbiquitousItemIsUploadedKey) KEY(NSURLUbiquitousItemIsUploadingKey) KEY(NSURLUbiquitousItemDownloadingStatusKey)
KEY(NSURLUbiquitousItemDownloadingErrorKey) KEY(NSURLUbiquitousItemUploadingErrorKey)
KEY(NSURLUbiquitousItemDownloadRequestedKey) KEY(NSURLUbiquitousItemContainerDisplayNameKey)
KEY(NSURLUbiquitousItemIsSharedKey) KEY(NSURLUbiquitousSharedItemCurrentUserRoleKey)
KEY(NSURLUbiquitousSharedItemCurrentUserPermissionsKey) KEY(NSURLUbiquitousSharedItemOwnerNameComponentsKey)
KEY(NSURLUbiquitousSharedItemMostRecentEditorNameComponentsKey) KEY(NSURLFileProtectionKey) KEY(NSURLTotalFileSizeKey)
KEY(NSURLIsAliasFileKey) KEY(NSURLFileIdentifierKey) KEY(NSURLFileContentIdentifierKey) KEY(NSURLMayHaveExtendedAttributesKey)
KEY(NSURLIsPurgeableKey) KEY(NSURLIsSparseKey) KEY(NSURLMayShareFileContentKey) KEY(NSURLDirectoryEntryCountKey)
KEY(NSURLUbiquitousItemIsExcludedFromSyncKey) KEY(NSURLVolumeTypeNameKey) KEY(NSURLVolumeSubtypeKey) KEY(NSURLVolumeMountFromLocationKey)
NSURLResourceKey const NSURLPathKey = @"_NSURLPathKey";
NSURLFileResourceType const NSURLFileResourceTypeRegular = @"NSURLFileResourceTypeRegular";
NSURLFileResourceType const NSURLFileResourceTypeDirectory = @"NSURLFileResourceTypeDirectory";
NSURLFileResourceType const NSURLFileResourceTypeSymbolicLink = @"NSURLFileResourceTypeSymbolicLink";
NSURLFileResourceType const NSURLFileResourceTypeUnknown = @"NSURLFileResourceTypeUnknown";

NSURLUbiquitousItemDownloadingStatus const NSURLUbiquitousItemDownloadingStatusNotDownloaded = @"NSURLUbiquitousItemDownloadingStatusNotDownloaded",
    NSURLUbiquitousItemDownloadingStatusDownloaded = @"NSURLUbiquitousItemDownloadingStatusDownloaded",
    NSURLUbiquitousItemDownloadingStatusCurrent = @"NSURLUbiquitousItemDownloadingStatusCurrent";
NSURLUbiquitousSharedItemRole const NSURLUbiquitousSharedItemRoleOwner = @"NSURLUbiquitousSharedItemRoleOwner",
    NSURLUbiquitousSharedItemRoleParticipant = @"NSURLUbiquitousSharedItemRoleParticipant";
NSURLUbiquitousSharedItemPermissions const NSURLUbiquitousSharedItemPermissionsReadOnly = @"NSURLUbiquitousSharedItemPermissionsReadOnly",
    NSURLUbiquitousSharedItemPermissionsReadWrite = @"NSURLUbiquitousSharedItemPermissionsReadWrite";

static NSMutableSet *excluded;  // paths an app excluded from backups; there is no backup

@implementation NSURL {
  NSString *_string;  // as given, or encoded; ASCII
  NSURL *_base;       // absolute, only when _string has no scheme
  APXURLRanges _r;
  char *_fsr;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)dealloc { free(_fsr); }

// With its parts in the instance variables, which a subclass may keep elsewhere.
static NSURL *plain(NSURL *url) {
  return !url || object_getClass(url) == [NSURL class] ? url : [[NSURL alloc] _initApxWithString:url.relativeString base:nil encode:NO] ?: url;
}
- (instancetype)_initApxWithString:(NSString *)s base:(NSURL *)base encode:(BOOL)encode {
  if (!s || !(self = [super init])) return nil;
  _string = APXURLParse(s, encode, &_r);
  if (!_string) return nil;
  if (base && _r.scheme.location == NSNotFound) _base = plain(base.absoluteURL);
  return self;
}
- (instancetype)init { return [self _initApxWithString:@"" base:nil encode:NO]; }
- (instancetype)initWithString:(NSString *)s { return [self _initApxWithString:s base:nil encode:YES]; }
- (instancetype)initWithString:(NSString *)s relativeToURL:(NSURL *)b { return [self _initApxWithString:s base:b encode:YES]; }
- (instancetype)initWithString:(NSString *)s encodingInvalidCharacters:(BOOL)e {
  return [self _initApxWithString:s base:nil encode:e];
}
+ (instancetype)URLWithString:(NSString *)s { return [[self alloc] initWithString:s]; }
+ (instancetype)URLWithString:(NSString *)s relativeToURL:(NSURL *)b { return [[self alloc] initWithString:s relativeToURL:b]; }
+ (instancetype)URLWithString:(NSString *)s encodingInvalidCharacters:(BOOL)e {
  return [[self alloc] initWithString:s encodingInvalidCharacters:e];
}

// ---- File URLs ----
static NSString *currentDirectory(void) {
  char buf[4096];
  return getcwd(buf, sizeof buf) ? [NSString stringWithUTF8String:buf] : @"/";
}
static BOOL isDirectoryPath(NSString *path) {
  struct stat st;
  return stat(path.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode);
}
// dir: 0 no, 1 yes, -1 look at the disk
- (instancetype)_initApxWithPath:(NSString *)path dir:(int)dir base:(NSURL *)base cmd:(SEL)cmd {
  if (!path) APXRaise(NSInvalidArgumentException, @"%@: nil string parameter", APXMethodName(self, cmd));
  BOOL absolute = [path hasPrefix:@"/"];
  if (absolute) base = nil;
  else if (!base) base = [[NSURL alloc] _initApxWithPath:currentDirectory() dir:1 base:nil cmd:cmd];
  NSUInteger n = path.length;
  if (dir && n && [path characterAtIndex:n - 1] == '/') dir = 1;
  while (n > 1 && [path characterAtIndex:n - 1] == '/') n--;
  NSString *trimmed = [path substringToIndex:n];
  if (dir < 0) dir = isDirectoryPath(absolute ? trimmed : [base.path stringByAppendingPathComponent:trimmed]);
  NSString *text = APXPercentEncode(trimmed, APXURLFilePath, NO);
  if (absolute) text = [@"file://" stringByAppendingString:text];
  else if (!n) text = @".";
  else if ([[text componentsSeparatedByString:@"/"].firstObject containsString:@":"]) text = [@"./" stringByAppendingString:text];
  if (dir && ![text hasSuffix:@"/"]) text = [text stringByAppendingString:@"/"];
  return [self _initApxWithString:text base:base encode:NO];
}
- (instancetype)initFileURLWithPath:(NSString *)p isDirectory:(BOOL)d relativeToURL:(NSURL *)b {
  return [self _initApxWithPath:p dir:d ? 1 : 0 base:b cmd:_cmd];
}
- (instancetype)initFileURLWithPath:(NSString *)p relativeToURL:(NSURL *)b { return [self _initApxWithPath:p dir:-1 base:b cmd:_cmd]; }
- (instancetype)initFileURLWithPath:(NSString *)p isDirectory:(BOOL)d {
  return [self _initApxWithPath:p dir:d ? 1 : 0 base:nil cmd:_cmd];
}
- (instancetype)initFileURLWithPath:(NSString *)p { return [self _initApxWithPath:p dir:-1 base:nil cmd:_cmd]; }
- (instancetype)initFileURLWithFileSystemRepresentation:(const char *)p isDirectory:(BOOL)d relativeToURL:(NSURL *)b {
  return [self initFileURLWithPath:[NSString stringWithUTF8String:p] isDirectory:d relativeToURL:b];
}
+ (NSURL *)fileURLWithPath:(NSString *)p isDirectory:(BOOL)d relativeToURL:(NSURL *)b {
  return [[self alloc] initFileURLWithPath:p isDirectory:d relativeToURL:b];
}
+ (NSURL *)fileURLWithPath:(NSString *)p relativeToURL:(NSURL *)b {
  return [[self alloc] initFileURLWithPath:p relativeToURL:b];
}
+ (NSURL *)fileURLWithPath:(NSString *)p isDirectory:(BOOL)d { return [[self alloc] initFileURLWithPath:p isDirectory:d]; }
+ (NSURL *)fileURLWithPath:(NSString *)p { return [[self alloc] initFileURLWithPath:p]; }
+ (NSURL *)fileURLWithFileSystemRepresentation:(const char *)p isDirectory:(BOOL)d relativeToURL:(NSURL *)b {
  return [[self alloc] initFileURLWithFileSystemRepresentation:p isDirectory:d relativeToURL:b];
}
+ (NSURL *)fileURLWithPathComponents:(NSArray<NSString *> *)c { return [self fileURLWithPath:[NSString pathWithComponents:c]]; }
+ (NSURL *)URLWithDataRepresentation:(NSData *)d relativeToURL:(NSURL *)b { return [[self alloc] initWithDataRepresentation:d relativeToURL:b]; }
+ (NSURL *)absoluteURLWithDataRepresentation:(NSData *)d relativeToURL:(NSURL *)b {
  return [[self alloc] initAbsoluteURLWithDataRepresentation:d relativeToURL:b];
}
- (instancetype)initWithDataRepresentation:(NSData *)d relativeToURL:(NSURL *)b {
  NSString *text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
  return [self _initApxWithString:text base:b encode:YES];
}
- (instancetype)initAbsoluteURLWithDataRepresentation:(NSData *)d relativeToURL:(NSURL *)b {
  NSURL *relative = [[NSURL alloc] initWithDataRepresentation:d relativeToURL:b];
  return [self _initApxWithString:relative.absoluteString base:nil encode:YES];
}
- (BOOL)isFileURL {
  NSString *s = self.scheme;
  return s && [s caseInsensitiveCompare:@"file"] == NSOrderedSame;
}
- (const char *)fileSystemRepresentation {
  @synchronized(self) {
    if (!_fsr) _fsr = strdup(self.path.fileSystemRepresentation ?: "");
    return _fsr;
  }
}
- (BOOL)getFileSystemRepresentation:(char *)buffer maxLength:(NSUInteger)max {
  const char *p = self.fileSystemRepresentation;
  if (strlen(p) >= max) return NO;
  strcpy(buffer, p);
  return YES;
}

// ---- Resolution (RFC 3986, 5.2) ----
#define HAS(x) (_r.x.location != NSNotFound)
#define PART(x) (HAS(x) ? [_string substringWithRange:_r.x] : nil)

static NSString *removeDots(NSString *path) {
  if (![path containsString:@"."]) return path;
  NSUInteger n;
  unichar *s = APXCopyChars(path, &n), *out = malloc((n + 1) * sizeof(unichar));
  NSUInteger o = 0, i = 0;
  while (i < n) {
    // A segment, with the slash before it.
    NSUInteger slash = s[i] == '/', e = i + slash;
    while (e < n && s[e] != '/') e++;
    NSUInteger len = e - i - slash;
    BOOL dot = len == 1 && s[i + slash] == '.', dots = len == 2 && s[i + slash] == '.' && s[i + slash + 1] == '.';
    if (dots) while (o && out[--o] != '/') {}
    if (dot || dots) {
      if (e == n && slash) out[o++] = '/';  // "a/." and "a/.." name directories
      else if (!slash) e = MIN(e + 1, n);
    } else {
      memcpy(out + o, s + i, (e - i) * sizeof(unichar));
      o += e - i;
    }
    i = e;
  }
  NSString *r = [[NSString alloc] initWithCharacters:out length:o];
  free(s);
  free(out);
  return r;
}

- (NSString *)absoluteString {
  if (!_base) return _string;
  NSMutableString *t = [NSMutableString string];
  if (_base->_r.scheme.location != NSNotFound) {
    [t appendString:[_base->_string substringWithRange:_base->_r.scheme]];
    [t appendString:@":"];
  }
  if (_r.authority) {
    [t appendString:_string];
    return t;
  }
  NSString *base = _base->_string;
  APXURLRanges *b = &_base->_r;
  NSUInteger from = b->scheme.location == NSNotFound ? 0 : NSMaxRange(b->scheme) + 1;
  [t appendString:[base substringWithRange:NSMakeRange(from, b->path.location - from)]];
  NSString *path = PART(path), *basePath = [base substringWithRange:b->path];
  NSString *query = PART(query);
  if (!path.length) {
    path = basePath;
    if (!query && b->query.location != NSNotFound) query = [base substringWithRange:b->query];
  } else if ([path hasPrefix:@"/"]) {
    path = removeDots(path);
  } else {
    NSRange slash = [basePath rangeOfString:@"/" options:NSBackwardsSearch];
    if (slash.length) path = [[basePath substringToIndex:NSMaxRange(slash)] stringByAppendingString:path];
    else if (b->authority) path = [@"/" stringByAppendingString:path];
    path = removeDots(path);
  }
  [t appendString:path];
  if (query) [t appendFormat:@"?%@", query];
  if (HAS(fragment)) [t appendFormat:@"#%@", PART(fragment)];
  return t;
}
- (NSURL *)absoluteURL { return _base ? [[NSURL alloc] _initApxWithString:self.absoluteString base:nil encode:NO] : self; }
- (NSString *)relativeString { return _string; }
- (NSURL *)baseURL { return _base; }
- (NSData *)dataRepresentation { return [_string dataUsingEncoding:NSUTF8StringEncoding]; }

// ---- Components ----
// "mailto:a@b": what follows the scheme is no path, and there is neither host nor query.
- (BOOL)isOpaque {
  return HAS(scheme) && !_r.authority && !(_r.path.length && [_string characterAtIndex:_r.path.location] == '/');
}
- (NSString *)scheme { return PART(scheme) ?: _base.scheme; }
- (NSString *)resourceSpecifier {
  if (HAS(scheme)) return [_string substringFromIndex:NSMaxRange(_r.scheme) + 1];
  return _string;
}
- (NSString *)host {
  if (!_r.authority) return HAS(scheme) ? nil : _base.host;
  if (!_r.host.length) return nil;
  NSString *h = PART(host);
  if ([h hasPrefix:@"["]) return [h substringWithRange:NSMakeRange(1, h.length - 2)];
  return APXPercentDecode(h);
}
- (NSNumber *)port {
  if (!_r.authority) return HAS(scheme) ? nil : _base.port;
  return HAS(port) && _r.port.length ? @(PART(port).longLongValue) : nil;
}
- (NSString *)user {
  if (!_r.authority) return HAS(scheme) ? nil : _base.user;
  NSString *u = PART(user);
  return u ? APXPercentDecode(u) : nil;
}
- (NSString *)password {
  if (!_r.authority) return HAS(scheme) ? nil : _base.password;
  return PART(password);
}
static NSString *trimmedPath(NSString *path) {
  if (path.length > 1 && [path hasSuffix:@"/"]) {
    NSUInteger n = path.length;
    while (n > 1 && [path characterAtIndex:n - 1] == '/') n--;
    path = [path substringToIndex:n];
  }
  return APXPercentDecode(path);
}
- (NSString *)path {
  if (_base) return self.absoluteURL.path;
  return self.isOpaque ? nil : trimmedPath(PART(path));
}
- (NSString *)relativePath { return self.isOpaque ? nil : trimmedPath(PART(path)); }
- (BOOL)hasDirectoryPath {
  NSString *p = PART(path);
  if (!p.length && _base) return _base.hasDirectoryPath;
  return !self.isOpaque && ([p hasSuffix:@"/"] || [p hasSuffix:@"/."] || [p hasSuffix:@"/.."] || [p isEqualToString:@"."] ||
                            [p isEqualToString:@".."]);
}
- (NSString *)query { return self.isOpaque ? nil : PART(query); }
- (NSString *)fragment { return PART(fragment); }
- (NSString *)parameterString { return nil; }  // iOS no longer splits off ";parameters"

- (BOOL)isEqual:(id)o {
  if (o == self) return YES;
  if (![o isKindOfClass:[NSURL class]]) return NO;
  NSURL *u = o;
  return [_string isEqualToString:u->_string] && (_base == u->_base || [_base isEqual:u->_base]);
}
- (NSUInteger)hash { return _string.hash; }
- (NSString *)description { return _base ? [NSString stringWithFormat:@"%@ -- %@", _string, _base] : _string; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_base forKey:@"NS.base"];
  [c encodeObject:_string forKey:@"NS.relative"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSString *s = [c decodeObjectOfClass:[NSString class] forKey:@"NS.relative"];
  return [self _initApxWithString:s base:[c decodeObjectOfClass:[NSURL class] forKey:@"NS.base"] encode:NO];
}

// The same URL with another (encoded) path.
- (NSURL *)_apxWithPath:(NSString *)path {
  if (path.length && _r.authority && ![path hasPrefix:@"/"]) path = [@"/" stringByAppendingString:path];
  NSString *s = [_string stringByReplacingCharactersInRange:_r.path withString:path];
  return [[NSURL alloc] _initApxWithString:s base:_base encode:NO];
}
- (NSURL *)standardizedURL { return self.isOpaque ? self : [self _apxWithPath:removeDots(PART(path))]; }
- (NSURL *)filePathURL { return self.isFileURL ? self : nil; }
- (NSURL *)fileReferenceURL { return self.isFileURL && access(self.fileSystemRepresentation, F_OK) == 0 ? self : nil; }
- (BOOL)startAccessingSecurityScopedResource { return self.isFileURL; }
- (void)stopAccessingSecurityScopedResource {}

// ---- Resource values ----
- (NSError *)_apxNoSuchFile {
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  info[NSURLErrorKey] = self;
  info[NSFilePathErrorKey] = self.path;
  info[NSUnderlyingErrorKey] = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno ?: ENOENT userInfo:nil];
  return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:info];
}
- (BOOL)checkResourceIsReachableAndReturnError:(NSError **)error {
  if (self.isFileURL && access(self.fileSystemRepresentation, F_OK) == 0) return YES;
  APXSetError(error, [self _apxNoSuchFile]);
  return NO;
}
static NSDate *dateOf(struct timespec t) { return [NSDate dateWithTimeIntervalSince1970:t.tv_sec + t.tv_nsec / 1e9]; }
- (id)_apxValueFor:(NSURLResourceKey)key stat:(const struct stat *)st {
#define IS(k) [key isEqualToString:k]
  if (IS(NSURLNameKey) || IS(NSURLLocalizedNameKey)) return self.lastPathComponent;
  if (IS(NSURLPathKey)) return self.path;
  if (IS(NSURLIsRegularFileKey)) return @(S_ISREG(st->st_mode) ? YES : NO);
  if (IS(NSURLIsDirectoryKey)) return @(S_ISDIR(st->st_mode) ? YES : NO);
  if (IS(NSURLIsSymbolicLinkKey)) return @(S_ISLNK(st->st_mode) ? YES : NO);
  if (IS(NSURLFileResourceTypeKey))
    return S_ISREG(st->st_mode) ? NSURLFileResourceTypeRegular : S_ISDIR(st->st_mode) ? NSURLFileResourceTypeDirectory
         : S_ISLNK(st->st_mode) ? NSURLFileResourceTypeSymbolicLink : NSURLFileResourceTypeUnknown;
  if (IS(NSURLIsPackageKey)) return @(S_ISDIR(st->st_mode) && [@[@"app", @"bundle", @"framework"] containsObject:self.pathExtension]);
  if (IS(NSURLIsHiddenKey)) return @([self.lastPathComponent hasPrefix:@"."]);
  if (IS(NSURLIsVolumeKey)) return @([self.path isEqualToString:@"/"]);
  if (IS(NSURLIsReadableKey)) return @(access(self.fileSystemRepresentation, R_OK) == 0 ? YES : NO);
  if (IS(NSURLIsWritableKey)) return @(access(self.fileSystemRepresentation, W_OK) == 0 ? YES : NO);
  if (IS(NSURLIsExecutableKey)) return @(access(self.fileSystemRepresentation, X_OK) == 0 ? YES : NO);
  if (IS(NSURLCreationDateKey)) return APXCreationDate(self.fileSystemRepresentation, st);
  if (IS(NSURLContentModificationDateKey)) return dateOf(st->st_mtimespec);
  if (IS(NSURLContentAccessDateKey)) return dateOf(st->st_atimespec);
  if (IS(NSURLAttributeModificationDateKey)) return dateOf(st->st_ctimespec);
  if (IS(NSURLFileSizeKey)) return S_ISREG(st->st_mode) ? @((long long)st->st_size) : nil;
  if (IS(NSURLFileAllocatedSizeKey) || IS(NSURLTotalFileAllocatedSizeKey))
    return S_ISREG(st->st_mode) ? @((long long)st->st_blocks * 512) : nil;
  if (IS(NSURLParentDirectoryURLKey)) return [self.path isEqualToString:@"/"] ? nil : self.URLByDeletingLastPathComponent;
  if (IS(NSURLIsExcludedFromBackupKey)) {
    @synchronized([NSURL class]) { return @([excluded containsObject:self.path]); }
  }
  if (IS(NSURLVolumeAvailableCapacityKey) || IS(NSURLVolumeAvailableCapacityForImportantUsageKey)) return @(32LL << 30);
  if (IS(NSURLVolumeTotalCapacityKey)) return @(64LL << 30);
  if (IS(NSURLFileIdentifierKey)) return @((unsigned long long)st->st_ino);
  if (IS(NSURLLinkCountKey)) return @(st->st_nlink);
  if (IS(NSURLIsUbiquitousItemKey)) return @NO;
  if (IS(NSURLTypeIdentifierKey) || IS(NSURLContentTypeKey)) {
    NSString *ext = self.pathExtension;
    UTType *type = S_ISLNK(st->st_mode)   ? UTTypeSymbolicLink
                   : S_ISDIR(st->st_mode) ? (ext.length ? [UTType typeWithFilenameExtension:ext conformingToType:UTTypeDirectory] : nil)
                   : ext.length           ? [UTType typeWithFilenameExtension:ext] : UTTypeData;
    if (S_ISDIR(st->st_mode) && !type.declared) type = UTTypeFolder;
    return IS(NSURLContentTypeKey) ? type : type.identifier;
  }
  if (IS(NSURLDirectoryEntryCountKey))
    return S_ISDIR(st->st_mode) ? @([NSFileManager.defaultManager contentsOfDirectoryAtPath:self.path error:NULL].count) : nil;
  apx_gap([NSString stringWithFormat:@"-[NSURL getResourceValue:forKey:error:]: %@", key].UTF8String);
  return nil;
}
static char temporaries;  // what setTemporaryResourceValue:forKey: was given
- (BOOL)getResourceValue:(out id *)value forKey:(NSURLResourceKey)key error:(NSError **)error {
  struct stat st;
  *value = nil;
  if (!self.isFileURL || lstat(self.fileSystemRepresentation, &st)) {
    APXSetError(error, [self _apxNoSuchFile]);
    return NO;
  }
  *value = ((NSDictionary *)objc_getAssociatedObject(self, &temporaries))[key] ?: [self _apxValueFor:key stat:&st];
  return YES;
}
- (NSDictionary *)resourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys error:(NSError **)error {
  struct stat st;
  if (!self.isFileURL || lstat(self.fileSystemRepresentation, &st)) {
    APXSetError(error, [self _apxNoSuchFile]);
    return nil;
  }
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  NSDictionary *temporary = objc_getAssociatedObject(self, &temporaries);
  for (NSURLResourceKey k in keys) {
    id v = temporary[k] ?: [self _apxValueFor:k stat:&st];
    if (v) d[k] = v;
  }
  return d;
}
- (BOOL)setResourceValue:(id)value forKey:(NSURLResourceKey)key error:(NSError **)error {
  struct stat st;
  if (!self.isFileURL || lstat(self.fileSystemRepresentation, &st)) {
    APXSetError(error, [self _apxNoSuchFile]);
    return NO;
  }
  if (IS(NSURLIsExcludedFromBackupKey)) {
    @synchronized([NSURL class]) {
      if (!excluded) excluded = [NSMutableSet set];
      if ([value boolValue]) [excluded addObject:self.path];
      else [excluded removeObject:self.path];
    }
    return YES;
  }
  if (IS(NSURLCreationDateKey))
    return [NSFileManager.defaultManager setAttributes:@{NSFileCreationDate : value}
                                          ofItemAtPath:self.path
                                                 error:error];
  if (IS(NSURLContentModificationDateKey) || IS(NSURLContentAccessDateKey)) {
    double t = [value timeIntervalSince1970];
    struct timespec both[] = {{.tv_nsec = UTIME_OMIT}, {.tv_nsec = UTIME_OMIT}};  // access, modification
    both[IS(NSURLContentModificationDateKey)] = (struct timespec){(time_t)floor(t), (long)((t - floor(t)) * 1e9)};
    // Of a link, as they are read: not of what it leads to.
    if (!utimensat(AT_FDCWD, self.fileSystemRepresentation, both, AT_SYMLINK_NOFOLLOW)) return YES;
    APXSetError(error, [self _apxNoSuchFile]);
    return NO;
  }
  if (IS(NSURLNameKey)) {
    NSURL *to = [self.URLByDeletingLastPathComponent URLByAppendingPathComponent:value];
    return [NSFileManager.defaultManager moveItemAtURL:self toURL:to error:error];
  }
  apx_gap([NSString stringWithFormat:@"-[NSURL setResourceValue:forKey:error:]: %@", key].UTF8String);
  return YES;
}
- (BOOL)setResourceValues:(NSDictionary<NSURLResourceKey, id> *)values error:(NSError **)error {
  for (NSURLResourceKey k in values) if (![self setResourceValue:values[k] forKey:k error:error]) return NO;
  return YES;
}
// Nothing is cached but the temporary values.
- (void)setTemporaryResourceValue:(id)value forKey:(NSURLResourceKey)key {
  @synchronized(self) {
    NSMutableDictionary *d = [objc_getAssociatedObject(self, &temporaries) mutableCopy] ?: [NSMutableDictionary dictionary];
    d[key] = value;
    objc_setAssociatedObject(self, &temporaries, [d copy], OBJC_ASSOCIATION_RETAIN);
  }
}
- (void)removeCachedResourceValueForKey:(NSURLResourceKey)key {
  if (objc_getAssociatedObject(self, &temporaries)) [self setTemporaryResourceValue:nil forKey:key];
}
- (void)removeAllCachedResourceValues { objc_setAssociatedObject(self, &temporaries, nil, OBJC_ASSOCIATION_RETAIN); }
- (BOOL)isFileReferenceURL { return NO; }  // fileReferenceURL gives the path's URL
- (BOOL)checkPromisedItemIsReachableAndReturnError:(NSError **)error { return [self checkResourceIsReachableAndReturnError:error]; }
- (NSDictionary *)promisedItemResourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys error:(NSError **)error {
  return [self resourceValuesForKeys:keys error:error];
}

// A bookmark holds only the path: it does not follow a file that moves.
- (NSData *)bookmarkDataWithOptions:(NSURLBookmarkCreationOptions)options includingResourceValuesForKeys:(NSArray *)keys
                      relativeToURL:(NSURL *)relative error:(NSError **)error {
  if (![self checkResourceIsReachableAndReturnError:error]) return nil;
  return [NSPropertyListSerialization dataWithPropertyList:@{@"path" : self.path, @"dir" : @(self.hasDirectoryPath)}
                                                    format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
}
- (instancetype)initByResolvingBookmarkData:(NSData *)data options:(NSURLBookmarkResolutionOptions)options relativeToURL:(NSURL *)relative
                        bookmarkDataIsStale:(BOOL *)stale error:(NSError **)error {
  NSDictionary *d = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
  if (stale) *stale = NO;
  if (![d isKindOfClass:[NSDictionary class]] || ![d[@"path"] isKindOfClass:[NSString class]]) {
    APXSetError(error, APXCocoaError(NSFileReadCorruptFileError, nil));
    return nil;
  }
  self = [self initFileURLWithPath:d[@"path"] isDirectory:[d[@"dir"] boolValue]];
  return [self checkResourceIsReachableAndReturnError:error] ? self : nil;
}
+ (NSDictionary *)resourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys fromBookmarkData:(NSData *)data {
  return [[self URLByResolvingBookmarkData:data options:0 relativeToURL:nil bookmarkDataIsStale:NULL error:NULL] resourceValuesForKeys:keys error:NULL];
}
+ (BOOL)writeBookmarkData:(NSData *)data toURL:(NSURL *)url options:(NSUInteger)options error:(NSError **)error {
  return [data writeToURL:url options:NSDataWritingAtomic error:error];
}
+ (instancetype)URLByResolvingAliasFileAtURL:(NSURL *)url options:(NSURLBookmarkResolutionOptions)options error:(NSError **)error {
  return [url checkResourceIsReachableAndReturnError:error] ? (id)url.URLByResolvingSymlinksInPath : nil;
}
+ (NSData *)bookmarkDataWithContentsOfURL:(NSURL *)url error:(NSError **)error { return [NSData dataWithContentsOfURL:url options:0 error:error]; }
+ (instancetype)URLByResolvingBookmarkData:(NSData *)data options:(NSURLBookmarkResolutionOptions)options relativeToURL:(NSURL *)relative
                       bookmarkDataIsStale:(BOOL *)stale error:(NSError **)error {
  return [[self alloc] initByResolvingBookmarkData:data options:options relativeToURL:relative bookmarkDataIsStale:stale error:error];
}
@end

@implementation NSURL (NSURLPathUtilities)
- (NSString *)_apxEncodedPath { return PART(path); }
- (NSArray<NSString *> *)pathComponents { return self.path.pathComponents; }
- (NSString *)lastPathComponent { return self.path.lastPathComponent; }
- (NSString *)pathExtension { return self.path.pathExtension; }

- (NSURL *)URLByAppendingPathComponent:(NSString *)c {
  NSURL *u = [self URLByAppendingPathComponent:c isDirectory:[c hasSuffix:@"/"]];
  if (u.isFileURL && !u.hasDirectoryPath && isDirectoryPath(u.path)) u = [u _apxWithPath:[u._apxEncodedPath stringByAppendingString:@"/"]];
  return u;
}
- (NSURL *)URLByAppendingPathComponent:(NSString *)c isDirectory:(BOOL)dir {
  if (!c) APXRaise(NSInvalidArgumentException, @"%@: component, components, or pathExtension cannot be nil.", APXMethodName(self, _cmd));
  if (self.isOpaque) return nil;
  NSString *path = self._apxEncodedPath, *add = APXPercentEncode(c, APXURLFilePath, NO);
  if (!path.length && _base) path = _base._apxEncodedPath;
  BOOL slash = [path hasSuffix:@"/"];
  while ([add hasPrefix:@"/"] && (slash || path.length)) add = [add substringFromIndex:1];
  if (!slash && (path.length || _r.authority) && ![add hasPrefix:@"/"]) path = [path stringByAppendingString:@"/"];
  path = [path stringByAppendingString:add];
  if (!dir) while (path.length > 1 && add.length && [path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
  else if (![path hasSuffix:@"/"]) path = [path stringByAppendingString:@"/"];
  return [self _apxWithPath:path];
}
- (NSURL *)URLByDeletingLastPathComponent {
  if (self.isOpaque) return nil;
  NSString *path = self._apxEncodedPath;
  NSUInteger n = path.length;
  if (!n) return _r.authority ? self : [self _apxWithPath:@"../"];
  while (n > 1 && [path characterAtIndex:n - 1] == '/') n--;
  NSString *body = [path substringToIndex:n];
  NSRange slash = [body rangeOfString:@"/" options:NSBackwardsSearch];
  NSString *last = slash.length ? [body substringFromIndex:NSMaxRange(slash)] : body;
  if (!last.length || [last isEqualToString:@".."] || [last isEqualToString:@"."]) {
    NSString *up = [body hasSuffix:@"/"] ? body : [body stringByAppendingString:@"/"];
    return [self _apxWithPath:[up stringByAppendingString:@"../"]];
  }
  return [self _apxWithPath:slash.length ? [body substringToIndex:NSMaxRange(slash)] : @"./"];
}
- (NSURL *)URLByAppendingPathExtension:(NSString *)ext {
  if (!ext) APXRaise(NSInvalidArgumentException, @"%@: component, components, or pathExtension cannot be nil.", APXMethodName(self, _cmd));
  if (self.isOpaque) return nil;
  NSString *path = self._apxEncodedPath;
  NSUInteger n = path.length;
  while (n && [path characterAtIndex:n - 1] == '/') n--;
  if (!n || !ext.length || [ext containsString:@"/"]) return self;
  NSString *add = [@"." stringByAppendingString:APXPercentEncode(ext, APXURLFilePath, NO)];
  return [self _apxWithPath:[NSString stringWithFormat:@"%@%@%@", [path substringToIndex:n], add, n < path.length ? @"/" : @""]];
}
- (NSURL *)URLByDeletingPathExtension {
  if (self.isOpaque) return nil;
  NSString *path = self._apxEncodedPath;
  NSUInteger n = path.length;
  while (n && [path characterAtIndex:n - 1] == '/') n--;
  NSString *body = [path substringToIndex:n], *cut = body.stringByDeletingPathExtension;
  if (!n || cut.length == n) return self;
  return [self _apxWithPath:n < path.length ? [cut stringByAppendingString:@"/"] : cut];
}
- (NSURL *)URLByStandardizingPath {
  if (!self.isFileURL) return self.standardizedURL;
  return [NSURL fileURLWithPath:self.path.stringByStandardizingPath isDirectory:self.hasDirectoryPath];
}
- (NSURL *)URLByResolvingSymlinksInPath {
  if (!self.isFileURL) return self;
  return [NSURL fileURLWithPath:self.path.stringByResolvingSymlinksInPath isDirectory:self.hasDirectoryPath];
}
@end
@implementation NSFileSecurity
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
