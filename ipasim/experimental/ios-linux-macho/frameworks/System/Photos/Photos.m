// The library as an app reads it: fetches, what changed, and the pictures themselves.
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Photos_Private.h"

NSErrorDomain const PHPhotosErrorDomain = @"PHPhotosErrorDomain";
CGSize const PHImageManagerMaximumSize = {-1, -1};
NSString *const PHImageErrorKey = @"PHImageErrorKey", *const PHImageResultIsDegradedKey = @"PHImageResultIsDegradedKey",
                *const PHImageCancelledKey = @"PHImageCancelledKey",
                *const PHImageResultIsInCloudKey = @"PHImageResultIsInCloudKey",
                *const PHImageResultRequestIDKey = @"PHImageResultRequestIDKey";
NSString *const PHLivePhotoInfoErrorKey = @"PHLivePhotoInfoErrorKey",
                *const PHLivePhotoInfoIsDegradedKey = @"PHLivePhotoInfoIsDegradedKey",
                *const PHLivePhotoInfoCancelledKey = @"PHLivePhotoInfoCancelledKey",
                *const PHLivePhotoShouldRenderAtPlaybackTime = @"PHLivePhotoShouldRenderAtPlaybackTime",
                *const PHContentEditingInputErrorKey = @"PHContentEditingInputErrorKey",
                *const PHContentEditingInputCancelledKey = @"PHContentEditingInputCancelledKey",
                *const PHContentEditingInputResultIsInCloudKey = @"PHContentEditingInputResultIsInCloudKey",
                *const PHLocalIdentifiersErrorKey = @"PHLocalIdentifiersErrorKey",
                *const PHLocalIdentifierNotFound = @"PHLocalIdentifierNotFound";


// ---- What is kept ----
// An index in the container, and next to it a folder with the files.
os_unfair_lock ApxPhotosLock = OS_UNFAIR_LOCK_INIT;
static NSDictionary *gLibrary;
static NSArray *recordsOf(id kept) {
  NSMutableArray *good = [NSMutableArray array];
  if ([kept isKindOfClass:[NSArray class]])
    for (NSDictionary *r in kept)
      if ([r isKindOfClass:[NSDictionary class]] && [r[@"id"] isKindOfClass:[NSString class]]) [good addObject:r];
  return good;
}
// The name of a file in the folder, and never the folder itself: the file of an asset goes when the asset does.
static BOOL named(NSString *file) {
  return [file isKindOfClass:[NSString class]] && file.length && ![file isEqual:@"."] && ![file isEqual:@".."] && ![file containsString:@"/"];
}
static void load(void) {  // with the lock held
  NSDictionary *kept = ApxStoreRead(@"photos");
  if (![kept isKindOfClass:[NSDictionary class]]) kept = nil;
  NSPredicate *whole = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *r, NSDictionary *bindings) { return named(r[@"file"]); }];
  gLibrary = @{@"assets" : [recordsOf(kept[@"assets"]) filteredArrayUsingPredicate:whole], @"albums" : recordsOf(kept[@"albums"])};
}
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&ApxPhotosLock, load); }
NSDictionary *ApxPhotos(void) {
  os_unfair_lock_lock(&ApxPhotosLock);
  if (!gLibrary) load();
  NSDictionary *now = gLibrary;
  os_unfair_lock_unlock(&ApxPhotosLock);
  return now;
}
BOOL ApxPhotosReplace(NSDictionary *with) {  // with the lock held
  if (!ApxStoreWrite(@"photos", with)) return NO;
  gLibrary = with;
  return YES;
}
NSURL *ApxPhotosFolder(void) {
  return [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/.apksim/photos"] isDirectory:YES];
}

// ---- Objects ----
@implementation PHObject
- (instancetype)_apxInitWithIdentifier:(NSString *)identifier {
  if ((self = [super init])) _localIdentifier = [identifier copy];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
// Fetched again it is the same object, also if something about it has changed.
- (BOOL)isEqual:(id)o {
  return o == self || ([o isKindOfClass:[PHObject class]] && [[o localIdentifier] isEqual:_localIdentifier]);
}
- (NSUInteger)hash { return _localIdentifier.hash; }
@end
@implementation PHObjectPlaceholder
@end
@implementation PHAsset {
  NSDictionary *_record;
}
+ (PHAsset *)_apxWith:(NSDictionary *)record {
  PHAsset *a = [[self alloc] _apxInitWithIdentifier:record[@"id"]];
  a->_record = record;
  return a;
}
- (NSDictionary *)_apxRecord { return _record; }
- (NSURL *)_apxURL {
  return named(_record[@"file"]) ? [ApxPhotosFolder() URLByAppendingPathComponent:_record[@"file"]] : nil;
}
- (PHAsset *)_apxVersion:(NSString *)which {
  NSDictionary *v = [_record[which] isKindOfClass:[NSDictionary class]] ? _record[which] : nil;
  if (!v) return self;
  NSMutableDictionary *r = [_record mutableCopy];
  [r addEntriesFromDictionary:v];
  return [PHAsset _apxWith:r];
}
static double number(NSDictionary *r, NSString *key) { return [r[key] isKindOfClass:[NSNumber class]] ? [r[key] doubleValue] : 0; }
static NSDate *date(NSDictionary *r, NSString *key) { return [r[key] isKindOfClass:[NSDate class]] ? r[key] : nil; }
- (PHAssetMediaType)mediaType { return (PHAssetMediaType)number(_record, @"type"); }
- (PHAssetMediaSubtype)mediaSubtypes { return PHAssetMediaSubtypeNone; }
- (NSUInteger)pixelWidth { return (NSUInteger)number(_record, @"width"); }
- (NSUInteger)pixelHeight { return (NSUInteger)number(_record, @"height"); }
- (NSTimeInterval)duration { return number(_record, @"duration"); }
- (NSDate *)creationDate { return date(_record, @"created"); }
- (NSDate *)modificationDate { return date(_record, @"modified"); }
- (BOOL)isFavorite { return number(_record, @"favorite") != 0; }
- (BOOL)isHidden { return number(_record, @"hidden") != 0; }
- (CLLocation *)location {
  return _record[@"latitude"] ? [[CLLocation alloc] initWithLatitude:number(_record, @"latitude") longitude:number(_record, @"longitude")] : nil;
}
- (PHAssetPlaybackStyle)playbackStyle {
  if (self.mediaType == PHAssetMediaTypeVideo) return PHAssetPlaybackStyleVideo;
  if (self.mediaType != PHAssetMediaTypeImage) return PHAssetPlaybackStyleUnsupported;
  return [_record[@"uti"] isEqual:@"com.compuserve.gif"] ? PHAssetPlaybackStyleImageAnimated : PHAssetPlaybackStyleImage;
}
- (BOOL)canPerformEditOperation:(PHAssetEditOperation)operation { return _record != nil; }

// ---- Fetching ----
static BOOL mayRead(void) {
  PHAuthorizationStatus s = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
  return s == PHAuthorizationStatusAuthorized || s == PHAuthorizationStatusLimited;  // all that is here is the app's own
}
static NSArray *applied(NSArray *found, PHFetchOptions *options) {
  if (options.predicate) found = [found filteredArrayUsingPredicate:options.predicate];
  if (options.sortDescriptors.count) found = [found sortedArrayUsingDescriptors:options.sortDescriptors];
  if (options.fetchLimit && found.count > options.fetchLimit) found = [found subarrayWithRange:NSMakeRange(0, options.fetchLimit)];
  return found;
}
// UNDOCUMENTED: without an order to sort by they come as they were added.
static PHFetchResult *assets(PHFetchOptions *options, BOOL (^test)(NSDictionary *record)) {
  options = [options copy];
  return [PHFetchResult _apxOf:^NSArray *(NSDictionary *library) {
    NSMutableArray *found = [NSMutableArray array];
    if (!mayRead()) return found;
    for (NSDictionary *r in library[@"assets"])
      if ((options.includeHiddenAssets || !number(r, @"hidden")) && (!test || test(r))) [found addObject:[PHAsset _apxWith:r]];
    return applied(found, options);
  }];
}
+ (PHFetchResult *)fetchAssetsWithOptions:(PHFetchOptions *)options { return assets(options, nil); }
+ (PHFetchResult *)fetchAssetsWithMediaType:(PHAssetMediaType)type options:(PHFetchOptions *)options {
  return assets(options, ^BOOL(NSDictionary *r) { return number(r, @"type") == type; });
}
+ (PHFetchResult *)fetchAssetsWithLocalIdentifiers:(NSArray *)identifiers options:(PHFetchOptions *)options {
  NSSet *wanted = [NSSet setWithArray:identifiers ?: @[]];
  return assets(options, ^BOOL(NSDictionary *r) { return [wanted containsObject:r[@"id"]]; });
}
+ (PHFetchResult *)fetchAssetsInAssetCollection:(PHAssetCollection *)collection options:(PHFetchOptions *)options {
  options = [options copy];
  switch (collection.assetCollectionSubtype) {
    case PHAssetCollectionSubtypeSmartAlbumFavorites: return assets(options, ^BOOL(NSDictionary *r) { return number(r, @"favorite") != 0; });
    case PHAssetCollectionSubtypeSmartAlbumVideos: return [self fetchAssetsWithMediaType:PHAssetMediaTypeVideo options:options];
    case PHAssetCollectionSubtypeSmartAlbumUserLibrary: return assets(options, nil);
    default: break;
  }
  NSString *album = collection.localIdentifier;
  return [PHFetchResult _apxOf:^NSArray *(NSDictionary *library) {  // in the album's order
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    NSMutableArray *found = [NSMutableArray array];
    if (!mayRead()) return found;
    for (NSDictionary *r in library[@"assets"])
      if (options.includeHiddenAssets || !number(r, @"hidden")) all[r[@"id"]] = r;
    for (NSDictionary *r in library[@"albums"])
      if ([r[@"id"] isEqual:album])
        for (NSString *one in r[@"assets"])
          if (all[one]) [found addObject:[PHAsset _apxWith:all[one]]];
    return applied(found, options);
  }];
}
@end
@implementation PHCollection
+ (PHFetchResult *)fetchTopLevelUserCollectionsWithOptions:(PHFetchOptions *)options {
  return [PHAssetCollection fetchAssetCollectionsWithType:PHAssetCollectionTypeAlbum subtype:PHAssetCollectionSubtypeAny options:options];
}
- (NSString *)localizedTitle { return nil; }
- (BOOL)canContainAssets { return YES; }
- (BOOL)canContainCollections { return NO; }
@end
@implementation PHAssetCollection {
  NSDictionary *_record;
  NSString *_name;
}
static PHAssetCollection *smart(PHAssetCollectionSubtype subtype, NSString *name) {
  PHAssetCollection *c = [[PHAssetCollection alloc] _apxInitWithIdentifier:[@"smart-" stringByAppendingString:name.lowercaseString]];
  c->_name = name;
  c->_assetCollectionSubtype = subtype;
  c->_assetCollectionType = PHAssetCollectionTypeSmartAlbum;
  return c;
}
static PHAssetCollection *album(NSDictionary *record) {
  PHAssetCollection *c = [[PHAssetCollection alloc] _apxInitWithIdentifier:record[@"id"]];
  c->_record = record;
  c->_name = [record[@"title"] isKindOfClass:[NSString class]] ? record[@"title"] : @"";
  c->_assetCollectionSubtype = PHAssetCollectionSubtypeAlbumRegular;
  c->_assetCollectionType = PHAssetCollectionTypeAlbum;
  return c;
}
- (NSDictionary *)_apxRecord { return _record; }
- (NSString *)localizedTitle { return _name; }
- (NSUInteger)estimatedAssetCount { return _record ? [_record[@"assets"] count] : NSNotFound; }
- (BOOL)canPerformEditOperation:(PHCollectionEditOperation)operation { return _record != nil; }
static PHFetchResult *collections(PHFetchOptions *options, BOOL (^test)(PHAssetCollection *c)) {
  options = [options copy];
  return [PHFetchResult _apxOf:^NSArray *(NSDictionary *library) {
    NSMutableArray *found = [NSMutableArray array];
    if (!mayRead()) return found;
    NSMutableArray *all = [@[ smart(PHAssetCollectionSubtypeSmartAlbumUserLibrary, @"Recents"),
                              smart(PHAssetCollectionSubtypeSmartAlbumFavorites, @"Favorites"),
                              smart(PHAssetCollectionSubtypeSmartAlbumVideos, @"Videos") ] mutableCopy];
    for (NSDictionary *r in library[@"albums"]) [all addObject:album(r)];
    for (PHAssetCollection *c in all) if (test(c)) [found addObject:c];
    return applied(found, options);
  }];
}
+ (PHFetchResult *)fetchAssetCollectionsWithType:(PHAssetCollectionType)type
                                         subtype:(PHAssetCollectionSubtype)subtype
                                         options:(PHFetchOptions *)options {
  return collections(options, ^BOOL(PHAssetCollection *c) {
    return c.assetCollectionType == type && (subtype == PHAssetCollectionSubtypeAny || c.assetCollectionSubtype == subtype);
  });
}
+ (PHFetchResult *)fetchAssetCollectionsWithLocalIdentifiers:(NSArray *)identifiers options:(PHFetchOptions *)options {
  NSSet *wanted = [NSSet setWithArray:identifiers ?: @[]];
  return collections(options, ^BOOL(PHAssetCollection *c) { return [wanted containsObject:c.localIdentifier]; });
}
+ (PHFetchResult *)fetchAssetCollectionsContainingAsset:(PHAsset *)asset withType:(PHAssetCollectionType)type options:(PHFetchOptions *)options {
  NSString *one = asset.localIdentifier;
  return collections(options, ^BOOL(PHAssetCollection *c) {
    return type == PHAssetCollectionTypeAlbum && [c._apxRecord[@"assets"] containsObject:one];
  });
}
@end
@implementation PHFetchOptions
- (id)copyWithZone:(NSZone *)zone {
  PHFetchOptions *o = [PHFetchOptions new];
  o.predicate = _predicate;
  o.sortDescriptors = _sortDescriptors;
  o.includeHiddenAssets = _includeHiddenAssets;
  o.fetchLimit = _fetchLimit;
  return o;
}
@end
@implementation PHFetchResult {
  NSArray *_all;
  NSArray * (^_find)(NSDictionary *);
}
+ (PHFetchResult *)_apxOf:(NSArray * (^)(NSDictionary *))find {
  PHFetchResult *r = [self new];
  r->_find = [find copy];
  r->_all = [find(ApxPhotos()) copy];
  return r;
}
- (PHFetchResult *)_apxIn:(NSDictionary *)library {
  PHFetchResult *r = [PHFetchResult new];
  r->_find = _find;
  r->_all = _find ? [_find(library) copy] : _all;
  return r;
}
- (NSArray *)_apxAll { return _all; }
- (instancetype)init {
  if ((self = [super init])) _all = @[];
  return self;
}
- (NSUInteger)count { return _all.count; }
- (id)objectAtIndex:(NSUInteger)i { return _all[i]; }
- (id)objectAtIndexedSubscript:(NSUInteger)i { return _all[i]; }
- (BOOL)containsObject:(id)o { return [_all containsObject:o]; }
- (NSUInteger)indexOfObject:(id)o { return [_all indexOfObject:o]; }
- (id)firstObject { return _all.firstObject; }
- (id)lastObject { return _all.lastObject; }
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes { return [_all objectsAtIndexes:indexes]; }
- (void)enumerateObjectsUsingBlock:(void (^)(id, NSUInteger, BOOL *))block { [_all enumerateObjectsUsingBlock:block]; }
- (NSUInteger)countOfAssetsWithMediaType:(PHAssetMediaType)type {
  NSUInteger n = 0;
  for (id one in _all) n += [one isKindOfClass:[PHAsset class]] && [(PHAsset *)one mediaType] == type;
  return n;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained[])buffer
                                    count:(NSUInteger)n {
  return [_all countByEnumeratingWithState:state objects:buffer count:n];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

// ---- What changed ----
@interface PHObjectChangeDetails ()
- (instancetype)_apxFrom:(PHObject *)before to:(PHObject *)after content:(BOOL)content __attribute__((objc_method_family(init)));
@end
@implementation PHObjectChangeDetails
- (instancetype)_apxFrom:(PHObject *)before to:(PHObject *)after content:(BOOL)content {
  if ((self = [super init])) {
    _objectBeforeChanges = before;
    _objectAfterChanges = after;
    _objectWasDeleted = !after;
    _assetContentChanged = content;
  }
  return self;
}
@end
@implementation PHFetchResultChangeDetails
+ (instancetype)changeDetailsFromFetchResult:(PHFetchResult *)from toFetchResult:(PHFetchResult *)to changedObjects:(NSArray *)changed {
  PHFetchResultChangeDetails *d = [self new];
  NSArray *before = [from _apxAll], *after = [to _apxAll];
  NSSet *old = [NSSet setWithArray:before], *now = [NSSet setWithArray:after], *other = [NSSet setWithArray:changed ?: @[]];
  d->_fetchResultBeforeChanges = from;
  d->_fetchResultAfterChanges = to;
  d->_removedIndexes = [before indexesOfObjectsPassingTest:^BOOL(id o, NSUInteger i, BOOL *stop) { return ![now containsObject:o]; }];
  d->_insertedIndexes = [after indexesOfObjectsPassingTest:^BOOL(id o, NSUInteger i, BOOL *stop) { return ![old containsObject:o]; }];
  d->_changedIndexes = [after indexesOfObjectsPassingTest:^BOOL(id o, NSUInteger i, BOOL *stop) {
    return [old containsObject:o] && [other containsObject:o];
  }];
  d->_removedObjects = [before objectsAtIndexes:d->_removedIndexes];
  d->_insertedObjects = [after objectsAtIndexes:d->_insertedIndexes];
  d->_changedObjects = [after objectsAtIndexes:d->_changedIndexes];
  // Moves are not told one by one: if what stayed has another order, the app is to read the whole result again.
  NSMutableArray *stayed = [before mutableCopy], *stays = [after mutableCopy];
  [stayed removeObjectsAtIndexes:d->_removedIndexes];
  [stays removeObjectsAtIndexes:d->_insertedIndexes];
  d->_hasIncrementalChanges = [stayed isEqual:stays];
  return d;
}
- (void)enumerateMovesWithBlock:(void (^)(NSUInteger, NSUInteger))handler {}
@end
@implementation PHChange {
  NSDictionary *_before, *_after;
}
- (instancetype)_apxFrom:(NSDictionary *)before to:(NSDictionary *)after {
  if ((self = [super init])) _before = before, _after = after;
  return self;
}
static NSDictionary *recordIn(NSDictionary *library, NSString *kind, NSString *identifier) {
  for (NSDictionary *r in library[kind]) if ([r[@"id"] isEqual:identifier]) return r;
  return nil;
}
- (PHObjectChangeDetails *)changeDetailsForObject:(PHObject *)object {
  BOOL asset = [object isKindOfClass:[PHAsset class]];
  NSString *kind = asset ? @"assets" : @"albums";
  NSDictionary *was = recordIn(_before, kind, object.localIdentifier), *is = recordIn(_after, kind, object.localIdentifier);
  if (!was || (is && [is isEqual:was])) return nil;
  PHObject *now = !is ? nil : asset ? [PHAsset _apxWith:is] : album(is);
  return [[PHObjectChangeDetails alloc] _apxFrom:object to:now content:asset && is && ![is[@"file"] isEqual:was[@"file"]]];
}
- (PHFetchResultChangeDetails *)changeDetailsForFetchResult:(PHFetchResult *)result {
  PHFetchResult *now = [result _apxIn:_after];
  NSMutableDictionary *old = [NSMutableDictionary dictionary];
  for (PHObject *o in result) if ([o isKindOfClass:[PHAsset class]] || [o isKindOfClass:[PHAssetCollection class]]) old[o.localIdentifier] = [(PHAsset *)o _apxRecord];
  NSMutableArray *changed = [NSMutableArray array];
  for (PHObject *o in now)
    if (old[o.localIdentifier] && ![old[o.localIdentifier] isEqual:[(PHAsset *)o _apxRecord]]) [changed addObject:o];
  if (!changed.count && [[now _apxAll] isEqual:[result _apxAll]]) return nil;
  return [PHFetchResultChangeDetails changeDetailsFromFetchResult:result toFetchResult:now changedObjects:changed];
}
@end

// ---- Pictures ----
UIImage *ApxPhotoImage(PHAsset *asset, CGFloat longest) {
  NSURL *url = [asset _apxURL];
  CGImageRef cg = NULL;
  if (asset.mediaType == PHAssetMediaTypeVideo) {
    AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset URLAssetWithURL:url options:nil]];
    g.appliesPreferredTrackTransform = YES;
    if (longest > 0) g.maximumSize = CGSizeMake(longest, longest);
    cg = [g copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
  } else {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return nil;
    CGFloat whole = MAX(asset.pixelWidth, asset.pixelHeight);
    if (longest > 0) whole = MIN(whole, ceil(longest));
    cg = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), (__bridge CFDictionaryRef)@{
      (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
      (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
      (id)kCGImageSourceThumbnailMaxPixelSize : @(MAX(whole, 1)),
    });
    CFRelease(source);
  }
  if (!cg) return nil;
  UIImage *image = [UIImage imageWithCGImage:cg];
  CGImageRelease(cg);
  return image;
}
@implementation PHImageRequestOptions
- (instancetype)init {
  if ((self = [super init])) _resizeMode = PHImageRequestOptionsResizeModeFast;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  PHImageRequestOptions *o = [PHImageRequestOptions new];
  o.version = _version;
  o.deliveryMode = _deliveryMode;
  o.resizeMode = _resizeMode;
  o.normalizedCropRect = _normalizedCropRect;
  o.networkAccessAllowed = _networkAccessAllowed;
  o.synchronous = _synchronous;
  o.progressHandler = _progressHandler;
  return o;
}
@end
@implementation PHVideoRequestOptions
@end
@implementation PHImageManager {
  NSMutableSet<NSNumber *> *_running;  // those asked for that were not cancelled
}
- (instancetype)init {
  if ((self = [super init])) _running = [NSMutableSet set];
  return self;
}
+ (PHImageManager *)defaultManager {
  static PHImageManager *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [self new]; });
  return shared;
}
// `make` gives a block that hands out what it made, or nil if there is nothing. It runs at once for a synchronous
// request, and otherwise on some thread, with its answer on the main one. UNDOCUMENTED: a cancelled request answers too.
- (PHImageRequestID)_apxRequest:(BOOL)now make:(id (^)(void))make answer:(void (^)(id made, NSDictionary *info))answer {
  static _Atomic PHImageRequestID last;
  PHImageRequestID i = ++last;
  void (^tell)(id, BOOL) = ^(id made, BOOL cancelled) {
    NSMutableDictionary *info = [@{PHImageResultRequestIDKey : @(i), PHImageResultIsDegradedKey : @NO, PHImageResultIsInCloudKey : @NO} mutableCopy];
    if (cancelled) info[PHImageCancelledKey] = @YES;
    else if (!made) info[PHImageErrorKey] = [NSError errorWithDomain:PHPhotosErrorDomain code:PHPhotosErrorInternalError userInfo:nil];
    answer(cancelled ? nil : made, info);
  };
  if (now) {
    tell(make(), NO);
    return i;
  }
  @synchronized(_running) { [_running addObject:@(i)]; }
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    BOOL wanted;
    @synchronized(self->_running) { wanted = [self->_running containsObject:@(i)]; }
    id made;
    @autoreleasepool { made = wanted ? make() : nil; }
    ApxOnMain(^{
      BOOL still;
      @synchronized(self->_running) {
        still = [self->_running containsObject:@(i)];
        [self->_running removeObject:@(i)];
      }
      tell(made, !still);
    });
  });
  return i;
}
- (void)cancelImageRequest:(PHImageRequestID)i { @synchronized(_running) { [_running removeObject:@(i)]; } }
// Before any edit, if that is what is asked for.
static PHAsset *version(PHAsset *asset, NSInteger v) { return v == PHImageRequestOptionsVersionCurrent ? asset : [asset _apxVersion:@"original"]; }
- (PHImageRequestID)requestImageForAsset:(PHAsset *)asset
                              targetSize:(CGSize)size
                             contentMode:(PHImageContentMode)mode
                                 options:(PHImageRequestOptions *)options
                           resultHandler:(void (^)(UIImage *, NSDictionary *))handler {
  asset = version(asset, options.version);
  CGFloat w = MAX(asset.pixelWidth, 1), h = MAX(asset.pixelHeight, 1), longest = 0;
  if (size.width > 0 && size.height > 0) {
    CGFloat x = size.width / w, y = size.height / h, scale = mode == PHImageContentModeAspectFill ? MAX(x, y) : MIN(x, y);
    longest = scale < 1 ? MAX(w, h) * scale : 0;
  }
  return [self _apxRequest:options.synchronous make:^id { return ApxPhotoImage(asset, longest); } answer:handler];
}
- (PHImageRequestID)requestImageDataAndOrientationForAsset:(PHAsset *)asset
                                                   options:(PHImageRequestOptions *)options
                                             resultHandler:(void (^)(NSData *, NSString *, CGImagePropertyOrientation, NSDictionary *))handler {
  asset = version(asset, options.version);
  __block CGImagePropertyOrientation way = kCGImagePropertyOrientationUp;
  return [self _apxRequest:options.synchronous make:^id {
    NSData *data = asset.mediaType == PHAssetMediaTypeImage
                       ? [NSData dataWithContentsOfURL:[asset _apxURL] options:NSDataReadingMappedIfSafe error:NULL] : nil;
    CGImageSourceRef source = data ? CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL) : NULL;
    if (source) {
      NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
      NSInteger o = [p[(id)kCGImagePropertyOrientation] integerValue];
      if (o >= 1 && o <= 8) way = (CGImagePropertyOrientation)o;
      CFRelease(source);
    }
    return data;
  } answer:^(id made, NSDictionary *info) { handler(made, made ? [asset _apxRecord][@"uti"] : nil, way, info); }];
}
- (PHImageRequestID)requestImageDataForAsset:(PHAsset *)asset options:(PHImageRequestOptions *)options
                               resultHandler:(void (^)(NSData *, NSString *, UIImageOrientation, NSDictionary *))handler {
  static const UIImageOrientation ways[] = {UIImageOrientationUp, UIImageOrientationUp, UIImageOrientationUpMirrored,
      UIImageOrientationDown, UIImageOrientationDownMirrored, UIImageOrientationLeftMirrored, UIImageOrientationRight,
      UIImageOrientationRightMirrored, UIImageOrientationLeft};
  return [self requestImageDataAndOrientationForAsset:asset options:options
                                        resultHandler:^(NSData *data, NSString *type, CGImagePropertyOrientation way, NSDictionary *info) {
    handler(data, type, ways[way], info);
  }];
}
static AVAsset *videoOf(PHAsset *asset) {
  return asset.mediaType == PHAssetMediaTypeVideo ? [AVURLAsset URLAssetWithURL:[asset _apxURL] options:nil] : nil;
}
// UNDOCUMENTED: on the main thread, as everything here. Any version but 0 is the one before the edits.
- (PHImageRequestID)requestAVAssetForVideo:(PHAsset *)asset options:(PHVideoRequestOptions *)options
                             resultHandler:(void (^)(AVAsset *, AVAudioMix *, NSDictionary *))handler {
  return [self _apxRequest:NO make:^id { return videoOf(version(asset, options.version)); } answer:^(id made, NSDictionary *info) { handler(made, nil, info); }];
}
- (PHImageRequestID)requestPlayerItemForVideo:(PHAsset *)asset options:(PHVideoRequestOptions *)options
                                resultHandler:(void (^)(AVPlayerItem *, NSDictionary *))handler {
  return [self _apxRequest:NO make:^id { return videoOf(version(asset, options.version)); } answer:^(id made, NSDictionary *info) {
    handler(made ? [AVPlayerItem playerItemWithAsset:made] : nil, info);
  }];
}
@end
@implementation PHCachingImageManager  // pictures are read when they are wanted
- (void)startCachingImagesForAssets:(NSArray *)assets targetSize:(CGSize)size contentMode:(PHImageContentMode)mode
                            options:(PHImageRequestOptions *)options {}
- (void)stopCachingImagesForAssets:(NSArray *)assets targetSize:(CGSize)size contentMode:(PHImageContentMode)mode
                           options:(PHImageRequestOptions *)options {}
- (void)stopCachingImagesForAllAssets {}
@end
