#import <Foundation/Foundation.h>

// Files are read at once, not when their contents are first asked for.
@implementation NSFileWrapper {
  NSMutableDictionary<NSString *, NSFileWrapper *> *_children;
  NSData *_contents;
  NSURL *_destination;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init { return [self initDirectoryWithFileWrappers:@{}]; }
- (instancetype)initWithURL:(NSURL *)url options:(NSFileWrapperReadingOptions)options error:(NSError **)error {
  if ((self = [super init]) && ![self readFromURL:url options:options error:error]) return nil;
  return self;
}
- (instancetype)initRegularFileWithContents:(NSData *)contents {
  if ((self = [super init])) {
    _contents = [contents copy];
    _fileAttributes = @{NSFileType:NSFileTypeRegular, NSFilePosixPermissions:@0644};
  }
  return self;
}
- (instancetype)initSymbolicLinkWithDestinationURL:(NSURL *)url {
  if ((self = [super init])) {
    _destination = [url copy];
    _fileAttributes = @{NSFileType:NSFileTypeSymbolicLink};
  }
  return self;
}
- (instancetype)initDirectoryWithFileWrappers:(NSDictionary<NSString *, NSFileWrapper *> *)children {
  if ((self = [super init])) {
    _children = [NSMutableDictionary dictionary];
    _fileAttributes = @{NSFileType:NSFileTypeDirectory, NSFilePosixPermissions:@0755};
    for (NSString *name in [children.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
      NSFileWrapper *child = children[name];
      if (!child.preferredFilename) child.preferredFilename = name;
      _children[name] = child;
    }
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) {
    _contents = [coder decodeObjectOfClass:NSData.class forKey:@"contents"];
    _destination = [coder decodeObjectOfClass:NSURL.class forKey:@"destination"];
    _children = [[coder decodeObjectOfClasses:[NSSet setWithObjects:NSDictionary.class, NSString.class, NSFileWrapper.class, nil] forKey:@"children"] mutableCopy];
    // The archive may come from anywhere: a child is a file wrapper, and its name stays in the folder.
    if (_children && ![_children isKindOfClass:NSDictionary.class]) return nil;
    for (id name in _children)
      if (![name isKindOfClass:NSString.class] || ![_children[name] isKindOfClass:NSFileWrapper.class] || ![name length] || [name isEqual:@"."] || [name isEqual:@".."] ||
          [name containsString:@"/"]) return nil;
    _preferredFilename = [coder decodeObjectOfClass:NSString.class forKey:@"preferredFilename"];
    _filename = [coder decodeObjectOfClass:NSString.class forKey:@"filename"];
    _fileAttributes = @{NSFileType:_children ? NSFileTypeDirectory : _destination ? NSFileTypeSymbolicLink : NSFileTypeRegular};
    if (!_contents && !_destination && !_children) return nil;
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_contents forKey:@"contents"];
  [coder encodeObject:_destination forKey:@"destination"];
  [coder encodeObject:_children forKey:@"children"];
  [coder encodeObject:_preferredFilename forKey:@"preferredFilename"];
  [coder encodeObject:_filename forKey:@"filename"];
}
// An opaque form, as documented: here a keyed archive. What another system wrote is not read.
- (NSData *)serializedRepresentation { return [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:NULL]; }
- (instancetype)initWithSerializedRepresentation:(NSData *)data {
  return data ? [NSKeyedUnarchiver unarchivedObjectOfClass:NSFileWrapper.class fromData:data error:NULL] : nil;
}
- (BOOL)isDirectory { return _children != nil; }
- (BOOL)isRegularFile { return _contents != nil; }
- (BOOL)isSymbolicLink { return _destination != nil; }
- (void)_apxNeed:(BOOL)kind for:(SEL)call {
  if (!kind) [NSException raise:NSInternalInconsistencyException format:@"-[NSFileWrapper %@] is not for this kind of file wrapper", NSStringFromSelector(call)];
}
- (NSData *)regularFileContents {
  [self _apxNeed:self.isRegularFile for:_cmd];
  return _contents;
}
- (NSURL *)symbolicLinkDestinationURL {
  [self _apxNeed:self.isSymbolicLink for:_cmd];
  return _destination;
}
- (NSDictionary *)fileWrappers {
  [self _apxNeed:self.isDirectory for:_cmd];
  return [_children copy];
}
- (NSString *)addFileWrapper:(NSFileWrapper *)child {
  [self _apxNeed:self.isDirectory for:_cmd];
  NSString *name = child.preferredFilename;
  if (!name.length) [NSException raise:NSInvalidArgumentException format:@"-[NSFileWrapper addFileWrapper:]: the child has no preferred file name"];
  NSString *key = name;
  for (int i = 1; _children[key] && _children[key] != child; i++) key = [NSString stringWithFormat:@"%d__#$!@%%!#__%@", i, name];
  _children[key] = child;
  return key;
}
- (NSString *)addRegularFileWithContents:(NSData *)data preferredFilename:(NSString *)name {
  NSFileWrapper *child = [[NSFileWrapper alloc] initRegularFileWithContents:data];
  child.preferredFilename = name;
  return [self addFileWrapper:child];
}
- (NSString *)keyForFileWrapper:(NSFileWrapper *)child {
  [self _apxNeed:self.isDirectory for:_cmd];
  for (NSString *key in _children) if (_children[key] == child) return key;
  return nil;
}
- (void)removeFileWrapper:(NSFileWrapper *)child {
  NSString *key = [self keyForFileWrapper:child];
  if (key) [_children removeObjectForKey:key];
}

- (BOOL)readFromURL:(NSURL *)url options:(NSFileWrapperReadingOptions)options error:(NSError **)error {
  NSFileManager *files = NSFileManager.defaultManager;
  NSDictionary *attributes = [files attributesOfItemAtPath:url.path error:error];
  if (!attributes) return NO;
  NSMutableDictionary *children = nil;
  NSData *contents = nil;
  NSURL *destination = nil;
  if ([attributes.fileType isEqual:NSFileTypeSymbolicLink]) {
    NSString *path = [files destinationOfSymbolicLinkAtPath:url.path error:error];
    if (!path) return NO;
    destination = [NSURL fileURLWithPath:path isDirectory:NO relativeToURL:url.URLByDeletingLastPathComponent];
  } else if ([attributes.fileType isEqual:NSFileTypeDirectory]) {
    NSArray *names = [files contentsOfDirectoryAtPath:url.path error:error];
    if (!names) return NO;
    children = [NSMutableDictionary dictionary];
    for (NSString *name in names) {
      NSFileWrapper *child = [[NSFileWrapper alloc] initWithURL:[url URLByAppendingPathComponent:name] options:options error:error];
      if (!child) return NO;
      children[name] = child;
    }
  } else if (!(contents = [NSData dataWithContentsOfURL:url options:0 error:error])) return NO;
  _children = children;
  _contents = contents;
  _destination = destination;
  _fileAttributes = attributes;
  _filename = url.lastPathComponent;
  if (!_preferredFilename) _preferredFilename = _filename;
  return YES;
}
- (BOOL)matchesContentsOfURL:(NSURL *)url {
  NSDictionary *now = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL];
  if (!now || ![now.fileType isEqual:_fileAttributes.fileType] || ![now.fileModificationDate isEqual:_fileAttributes.fileModificationDate] ||
      now.fileSize != _fileAttributes.fileSize) return NO;
  if (!_children) return YES;
  if (![[NSSet setWithArray:[NSFileManager.defaultManager contentsOfDirectoryAtPath:url.path error:NULL] ?: @[]] isEqual:[NSSet setWithArray:_children.allKeys]]) return NO;
  for (NSString *key in _children) if (![_children[key] matchesContentsOfURL:[url URLByAppendingPathComponent:key]]) return NO;
  return YES;
}
- (BOOL)_apxWrite:(NSURL *)url names:(BOOL)names error:(NSError **)error {
  NSFileManager *files = NSFileManager.defaultManager;
  if (_destination) {
    if (![files createSymbolicLinkAtPath:url.path withDestinationPath:_destination.relativePath error:error]) return NO;
  } else if (_contents) {
    if (![_contents writeToURL:url options:0 error:error]) return NO;
  } else {
    if (![files createDirectoryAtURL:url withIntermediateDirectories:NO attributes:nil error:error]) return NO;
    for (NSString *key in _children)
      if (![_children[key] _apxWrite:[url URLByAppendingPathComponent:key] names:names error:error]) return NO;
  }
  if (_fileAttributes[NSFilePosixPermissions] && !_destination)
    [files setAttributes:@{NSFilePosixPermissions:_fileAttributes[NSFilePosixPermissions]} ofItemAtPath:url.path error:NULL];
  if (names) _filename = url.lastPathComponent;
  return YES;
}
// The whole tree is written beside the old one, which it then replaces, whether that was asked for or not.
- (BOOL)writeToURL:(NSURL *)url options:(NSFileWrapperWritingOptions)options originalContentsURL:(NSURL *)original error:(NSError **)error {
  NSFileManager *files = NSFileManager.defaultManager;
  NSURL *beside = [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:[@"." stringByAppendingString:NSUUID.UUID.UUIDString]];
  BOOL ok = [self _apxWrite:beside names:(options & NSFileWrapperWritingWithNameUpdating) != 0 error:error];
  if (ok && [files attributesOfItemAtPath:url.path error:NULL]) ok = [files removeItemAtURL:url error:error];
  if (ok) ok = [files moveItemAtURL:beside toURL:url error:error];
  if (!ok) [files removeItemAtURL:beside error:NULL];
  if (ok && options & NSFileWrapperWritingWithNameUpdating) _filename = url.lastPathComponent;
  return ok;
}
@end
