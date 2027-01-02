#import <Foundation/NSItemProvider.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "apx.h"

NSString *const NSItemProviderErrorDomain = @"NSItemProviderErrorDomain";

typedef void (^GotData)(NSData *, NSError *);
typedef void (^GotFile)(NSURL *, BOOL, NSError *);
// One registered representation: exactly one of its blocks is set.
@interface APXRepresentation : NSObject {
 @package
  NSString *_type;
  NSProgress *(^_data)(GotData);
  NSProgress *(^_file)(GotFile);
  NSItemProviderLoadHandler _item;
  BOOL _inPlace, _asks;  // _asks: whether the file itself may be had comes with it, in the place of "coordinated"
}
@end
@implementation APXRepresentation
@end

@implementation NSItemProvider {
  id _object;
  NSString *_type;  // of an item given with its type
  NSMutableArray<APXRepresentation *> *_added;
}
- (instancetype)init { return [self initWithItem:nil typeIdentifier:nil]; }
- (instancetype)initWithObject:(id)object { return [self initWithItem:object typeIdentifier:nil]; }
- (instancetype)initWithItem:(id)item typeIdentifier:(NSString *)type {
  if ((self = [super init])) {
    _object = item;
    _type = [type copy];
    _added = [NSMutableArray array];
  }
  return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
  if (!url) return nil;
  if ((self = [self initWithItem:url
                  typeIdentifier:([UTType typeWithFilenameExtension:url.pathExtension] ?: UTTypeData).identifier]))
    _suggestedName = url.lastPathComponent;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSItemProvider *p = [[NSItemProvider alloc] initWithItem:_object typeIdentifier:_type];
  p.suggestedName = self.suggestedName;
  @synchronized(_added) { [p->_added addObjectsFromArray:_added]; }
  return p;
}
- (NSArray *)registeredTypeIdentifiers {
  NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSetWithArray:[self _apxOwnTypes]];
  @synchronized(_added) { for (APXRepresentation *r in _added) [all addObject:r->_type]; }
  return all.array;
}
- (NSArray *)registeredTypeIdentifiersWithFileOptions:(NSItemProviderFileOptions)options {
  if (!(options & NSItemProviderFileOptionOpenInPlace)) return self.registeredTypeIdentifiers;
  NSMutableArray *some = [NSMutableArray array];
  @synchronized(_added) { for (APXRepresentation *r in _added) if (r->_inPlace) [some addObject:r->_type]; }
  return some;
}

- (void)_apxAdd:(APXRepresentation *)r type:(NSString *)type {
  r->_type = [type copy];
  @synchronized(_added) { [_added addObject:r]; }
}
- (void)registerDataRepresentationForTypeIdentifier:(NSString *)type visibility:(NSItemProviderRepresentationVisibility)visibility
                                        loadHandler:(NSProgress * (^)(GotData))handler {
  APXRepresentation *r = [[APXRepresentation alloc] init];
  r->_data = [handler copy];
  [self _apxAdd:r type:type];
}
- (void)registerFileRepresentationForTypeIdentifier:(NSString *)type fileOptions:(NSItemProviderFileOptions)options
                                         visibility:(NSItemProviderRepresentationVisibility)visibility loadHandler:(NSProgress * (^)(GotFile))handler {
  APXRepresentation *r = [[APXRepresentation alloc] init];
  r->_file = [handler copy];
  r->_inPlace = (options & NSItemProviderFileOptionOpenInPlace) != 0;
  [self _apxAdd:r type:type];
}
// For CoreTransferable. `handler` answers with a file and whether others may have that one: they get a copy if not.
void ApxItemProviderRegisterFile(NSItemProvider *p, NSString *type, BOOL inPlace, NSProgress * (^handler)(GotFile)) {
  APXRepresentation *r = [[APXRepresentation alloc] init];
  r->_file = [handler copy];
  r->_inPlace = inPlace;
  r->_asks = YES;
  [p _apxAdd:r type:type];
}
- (void)registerItemForTypeIdentifier:(NSString *)type loadHandler:(NSItemProviderLoadHandler)handler {
  APXRepresentation *r = [[APXRepresentation alloc] init];
  r->_item = [handler copy];
  [self _apxAdd:r type:type];
}
- (void)registerObjectOfClass:(Class)type visibility:(NSItemProviderRepresentationVisibility)visibility
                  loadHandler:(NSProgress * (^)(void (^)(__kindof id<NSItemProviderWriting>, NSError *)))handler {
  for (NSString *one in [type writableTypeIdentifiersForItemProvider])
    [self registerDataRepresentationForTypeIdentifier:one visibility:visibility loadHandler:^NSProgress *(GotData completion) {
      return handler(^(id<NSItemProviderWriting> object, NSError *error) {
        if (!object) { completion(nil, error); return; }
        [object loadDataWithTypeIdentifier:one forItemProviderCompletionHandler:completion];
      });
    }];
}
- (void)registerObject:(id<NSItemProviderWriting>)object visibility:(NSItemProviderRepresentationVisibility)visibility {
  [self registerObjectOfClass:[(id)object class] visibility:visibility loadHandler:^NSProgress *(void (^completion)(id, NSError *)) {
    completion(object, nil);
    return nil;
  }];
}
// The representation for a type: one of it, or else the first that conforms to it.
static BOOL conforms(NSString *one, NSString *to) {
  if ([one isEqual:to]) return YES;
  UTType *wanted = [UTType typeWithIdentifier:to];
  return wanted && [[UTType typeWithIdentifier:one] conformsToType:wanted];
}
- (APXRepresentation *)_apxRepresentation:(NSString *)type {
  for (NSString *one in [self _apxOwnTypes]) if (conforms(one, type)) return nil;  // the object's own comes first
  @synchronized(_added) {
    for (APXRepresentation *r in _added) if ([r->_type isEqual:type]) return r;
    for (APXRepresentation *r in _added) if (conforms(r->_type, type)) return r;
  }
  return nil;
}

- (NSArray *)_apxOwnTypes {
  if (_type) return @[ _type ];
  if ([_object isKindOfClass:[NSString class]]) return @[ @"public.utf8-plain-text" ];
  if ([_object isKindOfClass:[NSAttributedString class]]) return @[ @"public.utf8-plain-text" ];
  if ([_object isKindOfClass:[NSURL class]])
    return [_object isFileURL] ? @[ @"public.file-url", @"public.url" ] : @[ @"public.url" ];
  if ([_object isKindOfClass:[UIImage class]]) return @[ @"public.png", @"public.jpeg" ];
  if ([[_object class] respondsToSelector:@selector(writableTypeIdentifiersForItemProvider)])
    return [[_object class] writableTypeIdentifiersForItemProvider];
  return @[];
}
- (BOOL)hasRepresentationConformingToTypeIdentifier:(NSString *)identifier fileOptions:(NSItemProviderFileOptions)options {
  for (NSString *one in [self registeredTypeIdentifiersWithFileOptions:options]) if (conforms(one, identifier)) return YES;
  return NO;
}
- (BOOL)hasItemConformingToTypeIdentifier:(NSString *)identifier { return [self hasRepresentationConformingToTypeIdentifier:identifier fileOptions:0]; }
// Strings, links and images; and any class that reads data of a type offered here.
- (NSString *)_apxTypeReadBy:(Class)type {
  if (![type respondsToSelector:@selector(readableTypeIdentifiersForItemProvider)]) return nil;
  for (NSString *one in [type readableTypeIdentifiersForItemProvider])
    if ([self hasItemConformingToTypeIdentifier:one]) return one;
  return nil;
}
- (BOOL)canLoadObjectOfClass:(Class)type {
  if ([_object isKindOfClass:type]) return YES;
  if (type == [UIImage class]) return [self hasItemConformingToTypeIdentifier:@"public.image"];
  if (type == [NSString class]) return [self hasItemConformingToTypeIdentifier:@"public.plain-text"];
  return [self _apxTypeReadBy:type] != nil;
}
static NSError *failure(NSInteger code, NSString *why) {
  return [NSError errorWithDomain:NSItemProviderErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : why}];
}
// Runs `begin` away from the caller, whose completion so never comes before it has the progress. `begin` hands `ended` what is to be told, which
// happens once. Cancelling goes on to the progress that `begin` returns, and ends this with an error at once.
static NSProgress *later(NSProgress * (^begin)(void (^ended)(dispatch_block_t)), void (^failed)(NSError *)) {
  NSProgress *whole = [NSProgress progressWithTotalUnitCount:1];
  __block BOOL over = NO;
  __block NSProgress *inner = nil;
  NSObject *lock = [NSObject new];
  void (^ended)(dispatch_block_t) = ^(dispatch_block_t tell) {
    @synchronized(lock) {
      if (over) return;
      over = YES;
    }
    if (!whole.cancelled) whole.completedUnitCount = 1;
    whole.cancellationHandler = nil;
    tell();
  };
  dispatch_queue_t away = dispatch_get_global_queue(0, 0);
  whole.cancellationHandler = ^{
    NSProgress *p;
    @synchronized(lock) { p = inner; }
    [p cancel];
    dispatch_async(away, ^{
      ended(^{ failed([NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]); });
    });
  };
  dispatch_async(away, ^{
    if (whole.cancelled) return;
    NSProgress *p = begin(ended);
    @synchronized(lock) { inner = p; }
    if (whole.cancelled) [p cancel];
  });
  return whole;
}
static NSProgress *finished(void) {
  NSProgress *p = [NSProgress progressWithTotalUnitCount:1];
  p.completedUnitCount = 1;
  return p;
}
- (NSProgress *)loadObjectOfClass:(Class)type completionHandler:(void (^)(__kindof id<NSItemProviderReading>, NSError *))completion {
  id object = _object;
  NSString *offered = type == [UIImage class] ? @"public.image" : type == [NSString class] ? @"public.plain-text" : [self _apxTypeReadBy:type];
  if (![object isKindOfClass:type] && offered && [self _apxRepresentation:offered])
    return [self loadDataRepresentationForTypeIdentifier:offered completionHandler:^(NSData *data, NSError *error) {
      id made = !data                      ? nil
                : type == [UIImage class]  ? [UIImage imageWithData:data]
                : type == [NSString class] ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
                                           : [type objectWithItemProviderData:data typeIdentifier:offered error:&error];
      completion(made, made ? nil : error ?: failure(NSItemProviderItemUnavailableError, @"Cannot load an object of this class."));
    }];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    if ([object isKindOfClass:type]) {
      completion(object, nil);
      return;
    }
    NSString *read = type == [UIImage class] || type == [NSString class] ? [self _apxOwnTypes].firstObject
                                                                         : [self _apxTypeReadBy:type];
    NSData *data = read && [self canLoadObjectOfClass:type] ? [self _apxDataOf:read] : nil;
    NSError *error = nil;
    id made = !data                      ? nil
              : type == [UIImage class]  ? [UIImage imageWithData:data]
              : type == [NSString class] ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
                                         : [type objectWithItemProviderData:data typeIdentifier:read error:&error];
    completion(made, made ? nil : error ?: failure(NSItemProviderItemUnavailableError, @"Cannot load an object of this class."));
  });
  return finished();
}
- (NSData *)_apxDataOf:(NSString *)type {
  if ([_object isKindOfClass:[NSData class]]) return _object;
  if ([_object isKindOfClass:[NSURL class]]) {
    BOOL link = !_type || [[UTType typeWithIdentifier:_type] conformsToType:UTTypeURL];  // or it names a file of _type
    return link || ![_object isFileURL] ? [[_object absoluteString] dataUsingEncoding:NSUTF8StringEncoding]
                                        : [NSData dataWithContentsOfURL:_object];
  }
  if ([_object isKindOfClass:[NSAttributedString class]])
    return [[_object string] dataUsingEncoding:NSUTF8StringEncoding];
  if ([_object isKindOfClass:[NSString class]]) return [_object dataUsingEncoding:NSUTF8StringEncoding];
  if ([_object isKindOfClass:[UIImage class]])
    return [type isEqual:@"public.jpeg"] ? UIImageJPEGRepresentation(_object, 0.9) : UIImagePNGRepresentation(_object);
  return nil;
}
- (NSProgress *)loadDataRepresentationForTypeIdentifier:(NSString *)type
                                      completionHandler:(void (^)(NSData *, NSError *))completion {
  void (^answer)(NSData *, NSError *) = ^(NSData *data, NSError *error) {
    completion(data, data ? nil : error ?: failure(NSItemProviderItemUnavailableError, @"Cannot load representation of this type."));
  };
  APXRepresentation *r = [self _apxRepresentation:type];
  if (r) {
    return later(^NSProgress *(void (^over)(dispatch_block_t)) {
      GotData ended = ^(NSData *data, NSError *error) { over(^{ answer(data, error); }); };
      if (r->_data) return r->_data(ended);
      if (r->_file) return r->_file(^(NSURL *url, BOOL coordinated, NSError *error) { ended(url ? [NSData dataWithContentsOfURL:url] : nil, error); });
      r->_item(^(id item, NSError *error) {
        if ([item isKindOfClass:[NSURL class]] && [item isFileURL] && !conforms(r->_type, UTTypeURL.identifier)) item = [NSData dataWithContentsOfURL:item];
        else if (item && ![item isKindOfClass:[NSData class]]) item = [[[NSItemProvider alloc] initWithItem:item typeIdentifier:nil] _apxDataOf:r->_type];
        ended(item, error);
      }, [NSData class], @{});
      return nil;
    }, ^(NSError *error) { completion(nil, error); });
  }
  BOOL has = [self hasItemConformingToTypeIdentifier:type], ours = NO;
  for (Class c in @[ [NSData class], [NSURL class], [NSString class], [NSAttributedString class], [UIImage class] ])
    ours |= [_object isKindOfClass:c];
  if (has && !ours && [_object respondsToSelector:@selector(loadDataWithTypeIdentifier:forItemProviderCompletionHandler:)])
    return [_object loadDataWithTypeIdentifier:type forItemProviderCompletionHandler:answer];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ answer(has ? [self _apxDataOf:type] : nil, nil); });
  return finished();
}
// Hands over a file that `fill` makes in a folder of its own, which is gone when the completion returns.
static void give(NSString *name, BOOL (^fill)(NSURL *, NSError **), void (^completion)(NSURL *, NSError *)) {
  NSURL *folder = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[NSUUID UUID].UUIDString isDirectory:YES];
  NSURL *file = [folder URLByAppendingPathComponent:name];
  NSError *error = nil;
  BOOL ok = [[NSFileManager defaultManager] createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error] && fill(file, &error);
  completion(ok ? file : nil, ok ? nil : error);
  [[NSFileManager defaultManager] removeItemAtURL:folder error:NULL];
}
// `itself`: the file of the app is wanted, not a copy.
static NSProgress *loadFile(APXRepresentation *r, BOOL itself, GotFile completion) {
  return later(^NSProgress *(void (^over)(dispatch_block_t)) {
    return r->_file(^(NSURL *url, BOOL flag, NSError *error) {
      over(^{
        if (!url) completion(nil, NO, error ?: failure(NSItemProviderItemUnavailableError, @"Cannot load representation of this type."));
        else if (itself && (flag || !r->_asks)) completion(url, YES, nil);
        else give(url.lastPathComponent, ^BOOL(NSURL *to, NSError **e) { return [[NSFileManager defaultManager] copyItemAtURL:url toURL:to error:e]; },
                  ^(NSURL *copy, NSError *e) { completion(copy, NO, e); });
      });
    });
  }, ^(NSError *error) { completion(nil, NO, error); });
}
- (NSProgress *)loadInPlaceFileRepresentationForTypeIdentifier:(NSString *)type completionHandler:(GotFile)completion {
  APXRepresentation *r = [self _apxRepresentation:type];
  if (r && r->_inPlace) return loadFile(r, YES, completion);
  return [self loadFileRepresentationForTypeIdentifier:type completionHandler:^(NSURL *url, NSError *error) { completion(url, NO, error); }];
}
- (NSProgress *)loadFileRepresentationForTypeIdentifier:(NSString *)type completionHandler:(void (^)(NSURL *, NSError *))completion {
  APXRepresentation *r = [self _apxRepresentation:type];
  NSString *suggested = self.suggestedName;
  if (r && r->_file) return loadFile(r, NO, ^(NSURL *url, BOOL itself, NSError *error) { completion(url, error); });
  return [self loadDataRepresentationForTypeIdentifier:type completionHandler:^(NSData *data, NSError *error) {
    if (!data) { completion(nil, error); return; }
    NSString *ending = [UTType typeWithIdentifier:r ? r->_type : type].preferredFilenameExtension, *name = suggested.length ? [suggested stringByReplacingOccurrencesOfString:@"/" withString:@"-"] : @"file";
    if (ending && !name.pathExtension.length) name = [name stringByAppendingPathExtension:ending];
    give(name, ^BOOL(NSURL *to, NSError **e) { return [data writeToURL:to options:0 error:e]; }, completion);
  }];
}
- (void)loadItemForTypeIdentifier:(NSString *)type
                          options:(NSDictionary *)options
                completionHandler:(void (^)(id, NSError *))completion {
  if (!completion) return;
  APXRepresentation *r = [self _apxRepresentation:type];
  if (r && r->_item) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ r->_item(^(id item, NSError *error) { completion(item, error); }, Nil, options ?: @{}); });
    return;
  }
  if (r) {
    [self loadDataRepresentationForTypeIdentifier:type completionHandler:^(NSData *data, NSError *error) { completion(data, error); }];
    return;
  }
  id object = [self hasItemConformingToTypeIdentifier:type] ? _object : nil;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    completion(object,
               object ? nil : failure(NSItemProviderItemUnavailableError, @"Cannot load representation of this type."));
  });
}
@end

@implementation NSItemProvider (UTType)
- (instancetype)initWithContentsOfURL:(NSURL *)url contentType:(UTType *)type openInPlace:(BOOL)openInPlace coordinated:(BOOL)coordinated
                           visibility:(NSItemProviderRepresentationVisibility)visibility {
  if ((self = [self init])) {
    self.suggestedName = url.lastPathComponent;  // UNDOCUMENTED; as with a file without its type
    [self registerFileRepresentationForContentType:type ?: [UTType typeWithFilenameExtension:url.pathExtension] ?: UTTypeData visibility:visibility
                                       openInPlace:openInPlace loadHandler:^NSProgress *(GotFile completion) { completion(url, coordinated, nil); return nil; }];
  }
  return self;
}
static NSArray<UTType *> *types(NSArray<NSString *> *identifiers) {
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *one in identifiers) { UTType *t = [UTType typeWithIdentifier:one]; if (t) [all addObject:t]; }
  return all;
}
- (NSArray<UTType *> *)registeredContentTypes { return types(self.registeredTypeIdentifiers); }
- (NSArray<UTType *> *)registeredContentTypesForOpenInPlace { return types([self registeredTypeIdentifiersWithFileOptions:NSItemProviderFileOptionOpenInPlace]); }
- (NSArray<UTType *> *)registeredContentTypesConformingToContentType:(UTType *)type {
  return [self.registeredContentTypes filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UTType *one, NSDictionary *d) { return [one conformsToType:type]; }]];
}
- (void)registerDataRepresentationForContentType:(UTType *)type visibility:(NSItemProviderRepresentationVisibility)visibility loadHandler:(NSProgress * (^)(GotData))handler {
  [self registerDataRepresentationForTypeIdentifier:type.identifier visibility:visibility loadHandler:handler];
}
- (void)registerFileRepresentationForContentType:(UTType *)type visibility:(NSItemProviderRepresentationVisibility)visibility openInPlace:(BOOL)openInPlace
                                     loadHandler:(NSProgress * (^)(GotFile))handler {
  [self registerFileRepresentationForTypeIdentifier:type.identifier fileOptions:openInPlace ? NSItemProviderFileOptionOpenInPlace : 0 visibility:visibility loadHandler:handler];
}
- (NSProgress *)loadDataRepresentationForContentType:(UTType *)type completionHandler:(GotData)completion {
  return [self loadDataRepresentationForTypeIdentifier:type.identifier completionHandler:completion];
}
- (NSProgress *)loadFileRepresentationForContentType:(UTType *)type openInPlace:(BOOL)openInPlace completionHandler:(GotFile)completion {
  if (openInPlace) return [self loadInPlaceFileRepresentationForTypeIdentifier:type.identifier completionHandler:completion];
  return [self loadFileRepresentationForTypeIdentifier:type.identifier completionHandler:^(NSURL *url, NSError *error) { completion(url, NO, error); }];
}
@end
