// NSFileVersion for files that have one version: what is on the disk.
#import "Foundation_Private.h"
#include <sys/stat.h>

@implementation NSFileVersion
+ (NSFileVersion *)currentVersionOfItemAtURL:(NSURL *)url {
  struct stat st;
  if (!url.isFileURL || stat(url.fileSystemRepresentation, &st)) return nil;
  NSFileVersion *v = [NSFileVersion new];
  v->_URL = [url copy];
  v->_modificationDate = [NSDate dateWithTimeIntervalSince1970:(double)st.st_mtimespec.tv_sec + (double)st.st_mtimespec.tv_nsec / 1e9];
  v->_persistentIdentifier = [NSString stringWithFormat:@"%llu.%ld.%ld", (unsigned long long)st.st_ino, (long)st.st_mtimespec.tv_sec, (long)st.st_mtimespec.tv_nsec];
  v->_resolved = YES;
  return v;
}
+ (NSArray *)otherVersionsOfItemAtURL:(NSURL *)url { return [self currentVersionOfItemAtURL:url] ? @[] : nil; }
+ (NSArray *)unresolvedConflictVersionsOfItemAtURL:(NSURL *)url { return [self otherVersionsOfItemAtURL:url]; }
+ (void)getNonlocalVersionsOfItemAtURL:(NSURL *)url completionHandler:(void (^)(NSArray<NSFileVersion *> *, NSError *))handler {
  NSArray *none = [self otherVersionsOfItemAtURL:url];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(none, none ? nil : APXPosixError(ENOENT, url.path, NO)); });
}
+ (NSFileVersion *)versionOfItemAtURL:(NSURL *)url forPersistentIdentifier:(id)identifier {
  NSFileVersion *now = [self currentVersionOfItemAtURL:url];
  return [(id)now.persistentIdentifier isEqual:identifier] ? now : nil;
}
- (NSString *)localizedName { return [NSFileManager.defaultManager displayNameAtPath:_URL.path]; }
- (NSString *)localizedNameOfSavingComputer { return nil; }
- (NSPersonNameComponents *)originatorNameComponents { return nil; }
- (BOOL)isConflict { return NO; }
- (BOOL)hasLocalContents { return YES; }
- (BOOL)hasThumbnail { return NO; }
- (NSURL *)replaceItemAtURL:(NSURL *)url options:(NSFileVersionReplacingOptions)options error:(NSError **)error {
  if ([url isEqual:_URL]) return url;
  NSFileManager *m = NSFileManager.defaultManager;
  if ([m fileExistsAtPath:url.path] && ![m removeItemAtURL:url error:error]) return nil;
  return (options & NSFileVersionReplacingByMoving ? [m moveItemAtURL:_URL toURL:url error:error] : [m copyItemAtURL:_URL toURL:url error:error]) ? url : nil;
}
// The current version is the file itself, and that is not removed by this.
- (BOOL)removeAndReturnError:(NSError **)error {
  if (error) *error = APXCocoaError(NSFeatureUnsupportedError, @"the current version of a file cannot be removed");
  return NO;
}
+ (BOOL)removeOtherVersionsOfItemAtURL:(NSURL *)url error:(NSError **)error { return YES; }
@end
