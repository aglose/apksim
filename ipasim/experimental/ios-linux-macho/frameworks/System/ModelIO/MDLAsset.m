// Assets: what is in a file, where its textures are looked for, and which files can be read and written.
#import "ModelIO_Private.h"

// UNDOCUMENTED: the texts for what has no public type name that the documentation tells; the two of OpenUSD are those of UniformTypeIdentifiers.
NSString *const kUTType3dObject = @"public.geometry-definition-format";
NSString *const kUTTypeAlembic = @"public.alembic";
NSString *const kUTTypePolygon = @"public.polygon-file-format";
NSString *const kUTTypeStereolithography = @"public.standard-tesselated-geometry-format";
NSString *const kUTTypeUniversalSceneDescription = @"com.pixar.universal-scene-description";
NSString *const kUTTypeUniversalSceneDescriptionMobile = @"com.pixar.universal-scene-description-mobile";

static NSURL *in_folder(NSString *folder, NSString *name) {
  if (!name.length || !folder.length) return nil;
  NSFileManager *m = NSFileManager.defaultManager;
  for (NSString *n in @[name, [name stringByReplacingOccurrencesOfString:@"\\" withString:@"/"], [name stringByReplacingOccurrencesOfString:@"\\" withString:@"/"].lastPathComponent]) {  // files name pictures where they were on the machine they come from
    NSString *p = n.isAbsolutePath ? n : [folder stringByAppendingPathComponent:n];
    if (n.length && [m fileExistsAtPath:p]) return [NSURL fileURLWithPath:p];
  }
  return nil;
}
static NSURL *otherwise(NSString *folder, NSString *name) { return [NSURL fileURLWithPath:[folder ?: @"/" stringByAppendingPathComponent:name ?: @""]]; }
@implementation MDLRelativeAssetResolver
- (instancetype)initWithAsset:(MDLAsset *)asset { if ((self = [super init])) _asset = asset; return self; }
- (NSString *)_apxFolder { return _asset.URL.isFileURL ? _asset.URL.path.stringByDeletingLastPathComponent : nil; }
- (BOOL)canResolveAssetNamed:(NSString *)name { return in_folder(self._apxFolder, name) != nil; }
- (NSURL *)resolveAssetNamed:(NSString *)name { return in_folder(self._apxFolder, name) ?: otherwise(self._apxFolder, name); }
@end
@implementation MDLPathAssetResolver
- (instancetype)initWithPath:(NSString *)path { if ((self = [super init])) _path = [path copy]; return self; }
- (BOOL)canResolveAssetNamed:(NSString *)name { return in_folder(_path, name) != nil; }
- (NSURL *)resolveAssetNamed:(NSString *)name { return in_folder(_path, name) ?: otherwise(_path, name); }
@end
@implementation MDLBundleAssetResolver
- (instancetype)initWithBundle:(NSString *)path { if ((self = [super init])) _path = [path copy]; return self; }
- (NSURL *)_apxFind:(NSString *)name {
  NSBundle *b = _path.length ? [NSBundle bundleWithPath:_path] : NSBundle.mainBundle;
  return name.length ? [b URLForResource:name.lastPathComponent.stringByDeletingPathExtension withExtension:name.pathExtension subdirectory:name.stringByDeletingLastPathComponent.length ? name.stringByDeletingLastPathComponent : nil] ?: in_folder(b.resourcePath, name) : nil;
}
- (BOOL)canResolveAssetNamed:(NSString *)name { return [self _apxFind:name] != nil; }
- (NSURL *)resolveAssetNamed:(NSString *)name { return [self _apxFind:name] ?: otherwise(_path, name); }
@end

@implementation MDLAsset {
  NSMutableArray<MDLObject *> *_all;
}
+ (BOOL)canImportFileExtension:(NSString *)e { return [@[@"obj", @"stl", @"ply", @"usd", @"usda", @"usdc", @"usdz"] containsObject:e.lowercaseString ?: @""]; }
+ (BOOL)canExportFileExtension:(NSString *)e { return [@[@"obj", @"stl", @"ply"] containsObject:e.lowercaseString ?: @""]; }
- (instancetype)init { return [self initWithBufferAllocator:nil]; }
- (instancetype)initWithBufferAllocator:(id<MDLMeshBufferAllocator>)allocator {
  if ((self = [super init])) _all = [NSMutableArray new], _bufferAllocator = allocator ?: [MDLMeshBufferDataAllocator new], _upAxis = (V3){0, 1, 0}, _originals = [MDLObjectContainer new], _animations = [MDLObjectContainer new];
  return self;
}
- (instancetype)initWithURL:(NSURL *)url { return [self initWithURL:url vertexDescriptor:nil bufferAllocator:nil]; }
- (instancetype)initWithURL:(NSURL *)url vertexDescriptor:(MDLVertexDescriptor *)d bufferAllocator:(id<MDLMeshBufferAllocator>)allocator { return [self initWithURL:url vertexDescriptor:d bufferAllocator:allocator preserveTopology:NO error:NULL]; }
- (instancetype)initWithURL:(NSURL *)url vertexDescriptor:(MDLVertexDescriptor *)d bufferAllocator:(id<MDLMeshBufferAllocator>)allocator preserveTopology:(BOOL)whole error:(NSError **)error {
  if (!(self = [self initWithBufferAllocator:allocator])) return nil;
  _URL = url, _vertexDescriptor = [d copy];
  if (!url) return self;
  NSString *kind = url.pathExtension.lowercaseString, *why = nil;
  NSError *read = nil;
  NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:&read];
  BOOL fine = NO;
  if (!data) why = read.localizedDescription ?: @"The file cannot be read.";
  else if ([kind isEqual:@"obj"]) fine = [self _apxObj:data whole:whole error:&why];
  else if ([kind isEqual:@"stl"]) fine = [self _apxStl:data error:&why];
  else if ([kind isEqual:@"ply"]) fine = [self _apxPly:data whole:whole error:&why];
  else if ([MDLAsset canImportFileExtension:kind]) fine = [self _apxUsd:url error:&why];
  else why = [NSString stringWithFormat:@"Files with the extension \"%@\" cannot be read.", kind];
  if (!fine) {
    NSLog(@"MDLAsset: %@: %@", url.lastPathComponent, why);
    if (error) *error = read ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:@{NSLocalizedDescriptionKey: why ?: @"The file is damaged.", NSURLErrorKey: url}];
  }
  if (_vertexDescriptor) for (MDLMesh *m in [self childObjectsOfClass:MDLMesh.class]) m.vertexDescriptor = _vertexDescriptor;
  return self;
}
- (BOOL)exportAssetToURL:(NSURL *)url error:(NSError **)error {
  NSString *kind = url.pathExtension.lowercaseString;
  if (url.isFileURL && [MDLAsset canExportFileExtension:kind]) return [self _apxWrite:kind to:url error:error];
  if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnsupportedSchemeError userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Files with the extension \"%@\" cannot be written.", kind]}];
  return NO;
}
- (id<MDLObjectContainerComponent>)masters { return _originals; }
- (void)setMasters:(id<MDLObjectContainerComponent>)m { _originals = m; }
- (void)addObject:(MDLObject *)o { if (o && [_all indexOfObjectIdenticalTo:o] == NSNotFound) [_all addObject:o]; }
- (void)removeObject:(MDLObject *)o { if (o) [_all removeObjectIdenticalTo:o]; }
- (NSUInteger)count { return _all.count; }
- (MDLObject *)objectAtIndexedSubscript:(NSUInteger)i { return i < _all.count ? _all[i] : nil; }
- (MDLObject *)objectAtIndex:(NSUInteger)i { return _all[i]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained[])buffer count:(NSUInteger)n { return [_all countByEnumeratingWithState:state objects:buffer count:n]; }
- (id)copyWithZone:(NSZone *)zone {  // UNDOCUMENTED: with the same objects
  MDLAsset *a = [[self.class alloc] initWithBufferAllocator:_bufferAllocator];
  a->_all = [_all mutableCopy], a->_URL = _URL, a->_vertexDescriptor = _vertexDescriptor, a->_resolver = _resolver, a->_upAxis = _upAxis, a->_frameInterval = _frameInterval, a->_startTime = _startTime, a->_endTime = _endTime, a->_originals = _originals, a->_animations = _animations;
  return a;
}
- (MDLObject *)objectAtPath:(NSString *)path {
  for (MDLObject *o in _all) {
    NSString *own = o.path;
    if ([path isEqual:own]) return o;
    MDLObject *found = [path hasPrefix:[own stringByAppendingString:@"/"]] ? [o objectAtPath:[path substringFromIndex:own.length + 1]] : nil;
    if (found) return found;
  }
  return nil;
}
- (NSArray<MDLObject *> *)childObjectsOfClass:(Class)c {
  NSMutableArray *a = [NSMutableArray new];
  BOOL stop = NO;
  for (MDLObject *o in _all) [o enumerateChildObjectsOfClass:c root:o usingBlock:^(MDLObject *f, BOOL *s) { [a addObject:f]; } stopPointer:&stop];
  return a;
}
- (void)loadTextures {
  id<MDLAssetResolver> resolver = _resolver ?: [[MDLRelativeAssetResolver alloc] initWithAsset:self];
  NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
  for (id<MDLObjectContainerComponent> more in @[self, _originals]) for (MDLObject *top in (id)more) {
    BOOL stop = NO;
    [top enumerateChildObjectsOfClass:MDLMesh.class root:top usingBlock:^(MDLObject *m, BOOL *s) {
      for (MDLSubmesh *b in ((MDLMesh *)m).submeshes) for (MDLMaterial *k = b.material; k && ![seen containsObject:k]; k = k.baseMaterial) [seen addObject:k], [k loadTexturesUsingResolver:resolver];
    } stopPointer:&stop];
  }
}
- (MDLAxisAlignedBoundingBox)boundingBox { return [self boundingBoxAtTime:_startTime]; }
- (MDLAxisAlignedBoundingBox)boundingBoxAtTime:(NSTimeInterval)time {
  MDLAxisAlignedBoundingBox r = ApxNoBounds;
  time = _endTime > _startTime ? MAX(_startTime, MIN(_endTime, time)) : time;  // documented: kept between start and end
  int left = ApxMostObjects;
  for (MDLObject *o in _all) {
    id<MDLTransformComponent> t = o.transform;
    [o _apxBounds:&r at:!t ? matrix_identity_float4x4 : [(id)t respondsToSelector:@selector(localTransformAtTime:)] ? [t localTransformAtTime:time] : t.matrix time:time depth:0 left:&left];
  }
  return r;
}
static void each(MDLObject *o, M4 above, int depth, int *left, void (^block)(MDLObject *, M4)) {
  if (depth > ApxMostDepth || --*left < 0) return;
  id<MDLTransformComponent> t = o.transform;
  M4 m = t ? simd_mul(t.resetsTransform ? matrix_identity_float4x4 : above, t.matrix) : above;
  block(o, m);
  if (o.instance && o.instance != o) {
    block(o.instance, m);
    for (MDLObject *b in o.instance.children.objects) each(b, m, depth + 1, left, block);
  }
  for (MDLObject *b in o.children.objects) each(b, m, depth + 1, left, block);
}
- (void)_apxEach:(void (^)(MDLObject *, M4))block { int left = ApxMostObjects; for (MDLObject *o in [_all copy]) each(o, matrix_identity_float4x4, 0, &left, block); }
- (NSString *)description { return [NSString stringWithFormat:@"<MDLAsset: %p; %@; %lu objects>", self, _URL.lastPathComponent, (unsigned long)_all.count]; }
@end
