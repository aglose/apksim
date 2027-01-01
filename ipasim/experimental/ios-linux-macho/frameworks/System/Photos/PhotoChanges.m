// Changing the library: requests that are made in a block and carried out together when it returns.
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import "Photos_Private.h"

enum { kMostAssets = 20000, kMostImage = 128 << 20, kMostAdjustment = 2 << 20 };  // UNDOCUMENTED: how much adjustment data there may be
static const long long kMostVideo = 4LL << 30;
enum { kSetDate = 1, kSetLocation = 2, kSetFavorite = 4, kSetHidden = 8 };
static NSString *const kRequests = @"apksim.photos.requests";  // of the block that this thread runs

static NSError *problem(PHPhotosError code, NSString *why) {
  return [NSError errorWithDomain:PHPhotosErrorDomain code:code userInfo:why ? @{NSLocalizedDescriptionKey : why} : nil];
}
// What the requests of one block work on.
@interface ApxPhotoEdit : NSObject {
 @package
  NSMutableArray<NSDictionary *> *_assets, *_albums;
  NSMutableArray<NSURL *> *_made, *_gone;  // files: away again if the block fails, and away if it does not
}
@end
@implementation ApxPhotoEdit
static NSUInteger placeOf(NSArray<NSDictionary *> *records, NSString *identifier) {
  return [records indexOfObjectPassingTest:^BOOL(NSDictionary *r, NSUInteger i, BOOL *stop) { return [r[@"id"] isEqual:identifier]; }];
}
@end
@interface PHChangeRequest ()
- (NSError *)_apxApply:(ApxPhotoEdit *)edit;
@property (nonatomic, readonly) BOOL _apxAdds;  // which the right to add is enough for
@end
@implementation PHChangeRequest
- (instancetype)init {
  NSMutableArray *requests = NSThread.currentThread.threadDictionary[kRequests];
  if (!requests)
    [NSException raise:NSInternalInconsistencyException
                format:@"This method can only be called from inside of -[PHPhotoLibrary performChanges:completionHandler:] or -[PHPhotoLibrary performChangesAndWait:error:]"];
  if ((self = [super init])) [requests addObject:self];
  return self;
}
- (NSError *)_apxApply:(ApxPhotoEdit *)edit { return nil; }
- (BOOL)_apxAdds { return NO; }
@end

@implementation PHAssetResourceCreationOptions
- (id)copyWithZone:(NSZone *)zone {
  PHAssetResourceCreationOptions *o = [PHAssetResourceCreationOptions new];
  o.originalFilename = _originalFilename;
  o.uniformTypeIdentifier = _uniformTypeIdentifier;
  o.shouldMoveFile = _shouldMoveFile;
  return o;
}
@end
@implementation PHAssetChangeRequest {
 @package
  NSString *_identifier;
  BOOL _creates;
  NSArray<PHAsset *> *_deleted;
  // Where a new one comes from: one of these.
  UIImage *_image;
  NSData *_data;
  NSURL *_url;
  PHAssetMediaType _type;
  PHAssetResourceCreationOptions *_options;
  int _set;  // kSet…
  NSMutableDictionary<NSNumber *, NSArray *> *_parts;  // its other resources: data or a URL, and the options or null
  BOOL _reverts, _wrong;
}
+ (instancetype)_apxNew:(PHAssetMediaType)type {
  PHAssetChangeRequest *r = [self new];
  r->_creates = YES;
  r->_type = type;
  r->_identifier = [NSUUID UUID].UUIDString;
  return r;
}
+ (instancetype)creationRequestForAssetFromImage:(UIImage *)image {
  PHAssetChangeRequest *r = [self _apxNew:PHAssetMediaTypeImage];
  r->_image = image;
  return r;
}
+ (instancetype)creationRequestForAssetFromImageAtFileURL:(NSURL *)url {
  if (!url.isFileURL) return nil;
  PHAssetChangeRequest *r = [self _apxNew:PHAssetMediaTypeImage];
  r->_url = url;
  return r;
}
+ (instancetype)creationRequestForAssetFromVideoAtFileURL:(NSURL *)url {
  if (!url.isFileURL) return nil;
  PHAssetChangeRequest *r = [self _apxNew:PHAssetMediaTypeVideo];
  r->_url = url;
  return r;
}
+ (void)deleteAssets:(id<NSFastEnumeration>)assets {
  PHAssetChangeRequest *r = [self new];
  NSMutableArray *all = [NSMutableArray array];
  for (PHAsset *a in assets) [all addObject:a];
  r->_deleted = all;
}
+ (instancetype)changeRequestForAsset:(PHAsset *)asset {
  PHAssetChangeRequest *r = [self new];
  r->_identifier = asset.localIdentifier;
  r->_creationDate = asset.creationDate;
  r->_location = asset.location;
  r->_favorite = asset.favorite;
  r->_hidden = asset.hidden;
  return r;
}
// Only what the app sets is changed: the asset may be another by now than the one that it holds.
- (void)setCreationDate:(NSDate *)date { _creationDate = date, _set |= kSetDate; }
- (void)setLocation:(CLLocation *)location { _location = location, _set |= kSetLocation; }
- (void)setFavorite:(BOOL)favorite { _favorite = favorite, _set |= kSetFavorite; }
- (void)setHidden:(BOOL)hidden { _hidden = hidden, _set |= kSetHidden; }
- (BOOL)_apxAdds { return _creates; }
- (void)revertAssetContentToOriginal { _reverts = YES; }
- (PHObjectPlaceholder *)placeholderForCreatedAsset {
  return _creates ? [[PHObjectPlaceholder alloc] _apxInitWithIdentifier:_identifier] : nil;
}
- (void)_apxDescribe:(NSMutableDictionary *)record {
  if (_set & kSetDate) record[@"created"] = _creationDate ?: record[@"created"];
  if (_set & kSetFavorite) record[@"favorite"] = @(_favorite);
  if (_set & kSetHidden) record[@"hidden"] = @(_hidden);
  if (_set & kSetLocation) {
    record[@"latitude"] = _location ? @(_location.coordinate.latitude) : nil;
    record[@"longitude"] = _location ? @(_location.coordinate.longitude) : nil;
  }
}
// What the file itself says that it is. nil: nothing that the library takes.
static NSDictionary *lookAt(NSURL *url, PHAssetMediaType type) {
  if (type == PHAssetMediaTypeVideo) {
    AVURLAsset *a = [AVURLAsset URLAssetWithURL:url options:nil];
    AVAssetTrack *track = [a tracksWithMediaType:AVMediaTypeVideo].firstObject;
    double seconds = CMTimeGetSeconds(a.duration);
    if (!track) return nil;
    CGRect r = CGRectApplyAffineTransform((CGRect){CGPointZero, track.naturalSize}, track.preferredTransform);
    NSString *uti = [UTType typeWithFilenameExtension:url.pathExtension].identifier;
    return @{@"width" : @(round(fabs(r.size.width))), @"height" : @(round(fabs(r.size.height))),
             @"duration" : @(isfinite(seconds) && seconds > 0 ? seconds : 0), @"uti" : uti ?: @"public.mpeg-4"};
  }
  CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
  if (!source) return nil;
  NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), NULL));
  NSString *uti = (__bridge NSString *)CGImageSourceGetType(source);
  NSNumber *w = p[(id)kCGImagePropertyPixelWidth], *h = p[(id)kCGImagePropertyPixelHeight];
  BOOL turned = [p[(id)kCGImagePropertyOrientation] integerValue] > 4;
  NSDictionary *found = uti && w.integerValue > 0 && h.integerValue > 0
                            ? @{@"uti" : [uti copy], @"width" : turned ? h : w, @"height" : turned ? w : h} : nil;
  CFRelease(source);
  return found;
}
// A copy of the data or the file in the library's folder; its name there, or nil. It goes away again if the changes fail.
static NSString *keep(ApxPhotoEdit *edit, NSData *data, NSURL *url, long long most, NSString *ending, NSError **error) {
  NSFileManager *files = NSFileManager.defaultManager;
  long long bytes = (long long)data.length;
  NSURL *from = url.URLByResolvingSymlinksInPath;
  if (!data) {
    NSDictionary *about = [files attributesOfItemAtPath:from.path ?: @"" error:NULL];
    *error = problem(PHPhotosErrorChangeNotSupported, @"There is no such file.");
    if (![about.fileType isEqual:NSFileTypeRegular]) return nil;
    bytes = (long long)about.fileSize;
  }
  *error = problem(PHPhotosErrorChangeNotSupported, @"The file is empty or too large.");
  if (!bytes || bytes > most) return nil;
  NSString *name = [NSUUID UUID].UUIDString, *file = [name stringByAppendingPathExtension:ending.lowercaseString ?: @""] ?: name;
  NSURL *folder = ApxPhotosFolder(), *to = [folder URLByAppendingPathComponent:file];
  [files createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  [edit->_made addObject:to];
  if (data ? ![data writeToURL:to options:0 error:error] : ![files copyItemAtURL:from toURL:to error:error]) return nil;
  *error = nil;
  return file;
}
static NSArray<NSString *> *const kVersion(void) { return @[ @"file", @"uti", @"width", @"height", @"duration" ]; }
static void leave(ApxPhotoEdit *edit, NSDictionary *version) {
  NSURL *url = version ? [[PHAsset _apxWith:version] _apxURL] : nil;
  if (url) [edit->_gone addObject:url];
}
static NSDictionary *version(NSDictionary *record) { return record ? [record dictionaryWithValuesForKeys:[kVersion() filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id key, NSDictionary *b) { return record[key] != nil; }]]] : nil; }
static void become(NSMutableDictionary *record, NSDictionary *version) {
  for (NSString *key in kVersion()) record[key] = version[key];
}
// Another file of it is what is seen from now on. `from`: the file that the edit began from.
static NSError *render(ApxPhotoEdit *edit, NSMutableDictionary *record, NSData *data, NSURL *url, NSDictionary *adjustment, NSString *from) {
  if (![adjustment[@"data"] length] || [adjustment[@"data"] length] > kMostAdjustment || ![adjustment[@"formatIdentifier"] length])
    return problem(PHPhotosErrorChangeNotSupported, @"The adjustment data is not there or too large.");
  PHAssetMediaType type = [record[@"type"] integerValue];
  NSError *error = nil;
  NSString *file = keep(edit, data, url, type == PHAssetMediaTypeVideo ? kMostVideo : kMostImage, type == PHAssetMediaTypeVideo ? @"mov" : @"jpg", &error);
  if (!file) return error;
  NSDictionary *found = lookAt([ApxPhotosFolder() URLByAppendingPathComponent:file], type);
  if (!found || (type == PHAssetMediaTypeImage && ![found[@"uti"] isEqual:UTTypeJPEG.identifier])) return problem(PHPhotosErrorChangeNotSupported, @"The edited content is no JPEG picture or no video.");
  NSDictionary *before = version(record);
  if (!record[@"original"]) record[@"original"] = before;
  else if ([from isEqual:before[@"file"]]) leave(edit, record[@"base"]), record[@"base"] = before;
  else leave(edit, before);
  become(record, found);
  record[@"file"] = file, record[@"adjustment"] = adjustment, record[@"adjusted"] = [NSDate date];
  return nil;
}
static NSDictionary *kept(PHAdjustmentData *a) { return a ? @{@"formatIdentifier" : a.formatIdentifier, @"formatVersion" : a.formatVersion, @"data" : a.data} : nil; }
- (NSError *)_apxEdit:(ApxPhotoEdit *)edit record:(NSMutableDictionary *)record {
  if (_reverts && record[@"original"]) {
    leave(edit, version(record)), leave(edit, record[@"base"]);
    become(record, record[@"original"]);
    record[@"original"] = record[@"base"] = record[@"adjustment"] = nil, record[@"adjusted"] = [NSDate date];
  }
  PHContentEditingOutput *out = _contentEditingOutput;
  if (!out) return nil;
  if (![out._apxAsset isEqual:_identifier]) return problem(PHPhotosErrorChangeNotSupported, @"The content is that of another asset.");
  return render(edit, record, nil, out.renderedContentURL, kept(out.adjustmentData), out._apxFrom);
}
static NSString *const kAdjustments = @"Adjustments.plist";
static NSDictionary *adjustmentOf(NSData *data) {  // the resource of this type is a property list
  NSDictionary *d = data.length && data.length <= kMostAdjustment + 4096 ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
  if (![d isKindOfClass:[NSDictionary class]] || ![d[@"formatIdentifier"] isKindOfClass:[NSString class]] || ![d[@"formatVersion"] isKindOfClass:[NSString class]] || ![d[@"data"] isKindOfClass:[NSData class]]) return nil;
  return d;
}
- (NSError *)_apxParts:(ApxPhotoEdit *)edit record:(NSMutableDictionary *)record {
  NSMutableArray *others = [NSMutableArray array];
  BOOL video = _type == PHAssetMediaTypeVideo;
  id (^part)(PHAssetResourceType, BOOL) = ^id(PHAssetResourceType type, BOOL data) {
    id v = self->_parts[@(type)][0];
    return [v isKindOfClass:data ? [NSData class] : [NSURL class]] ? v : nil;
  };
  for (NSNumber *type in [_parts.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    PHAssetResourceCreationOptions *o = _parts[type][1];
    if ((id)o == NSNull.null) o = nil;
    NSURL *url = part(type.integerValue, NO);
    if (url && o.shouldMoveFile) [edit->_gone addObject:url];
    if (type.integerValue != PHAssetResourceTypeAlternatePhoto && type.integerValue != PHAssetResourceTypePairedVideo) continue;
    NSString *ending = url.pathExtension.length ? url.pathExtension : o.originalFilename.pathExtension;
    if (!ending.length) ending = [UTType typeWithIdentifier:o.uniformTypeIdentifier ?: @""].preferredFilenameExtension ?: type.integerValue == PHAssetResourceTypePairedVideo ? @"mov" : @"jpg";
    NSError *error = nil;
    NSString *file = keep(edit, part(type.integerValue, YES), url, type.integerValue == PHAssetResourceTypePairedVideo ? kMostVideo : kMostImage, ending, &error);
    if (!file) return error;
    [others addObject:@{@"type" : type, @"file" : file, @"name" : o.originalFilename ?: url.lastPathComponent ?: [@"IMG" stringByAppendingPathExtension:ending.uppercaseString],
                        @"uti" : o.uniformTypeIdentifier ?: [UTType typeWithFilenameExtension:ending].identifier ?: @"public.data"}];
    if (type.integerValue == PHAssetResourceTypePairedVideo) apx_gap("Photos: Live Photos (the video is kept as a resource; the asset is a picture)");
  }
  if (others.count) record[@"others"] = others;
  PHAssetResourceType full = video ? PHAssetResourceTypeFullSizeVideo : PHAssetResourceTypeFullSizePhoto, base = video ? PHAssetResourceTypeAdjustmentBaseVideo : PHAssetResourceTypeAdjustmentBasePhoto;
  if (!_parts[@(full)]) return nil;
  NSURL *about = part(PHAssetResourceTypeAdjustmentData, NO);
  NSNumber *bytes = nil;
  [about getResourceValue:&bytes forKey:NSURLFileSizeKey error:NULL];
  NSDictionary *adjustment = adjustmentOf(!about ? part(PHAssetResourceTypeAdjustmentData, YES) : bytes.longLongValue <= kMostAdjustment + 4096 ? [NSData dataWithContentsOfURL:about] : nil);
  if (_parts[@(base)]) {
    NSError *error = render(edit, record, part(base, YES), part(base, NO), adjustment, nil);
    if (error) return error;
  }
  return render(edit, record, part(full, YES), part(full, NO), adjustment, record[@"file"]);
}
- (NSError *)_apxCreate:(ApxPhotoEdit *)edit {
  if (edit->_assets.count >= kMostAssets) return problem(PHPhotosErrorChangeNotSupported, @"The library is full.");
  NSMutableArray *types = [NSMutableArray arrayWithArray:_parts.allKeys];
  [types addObject:@(_type == PHAssetMediaTypeVideo ? PHAssetResourceTypeVideo : PHAssetResourceTypePhoto)];
  if (_wrong || _type == PHAssetMediaTypeUnknown || ![PHAssetCreationRequest supportsAssetResourceTypes:types]) return problem(PHPhotosErrorChangeNotSupported, @"No asset can be made of these resources.");
  NSData *data = _data;
  if (_image) {  // UNDOCUMENTED: a JPEG, or a PNG if some of it can be seen through
    CGImageAlphaInfo alpha = _image.CGImage ? CGImageGetAlphaInfo(_image.CGImage) : kCGImageAlphaNone;
    BOOL opaque = alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipLast || alpha == kCGImageAlphaNoneSkipFirst;
    data = opaque ? UIImageJPEGRepresentation(_image, 0.95) : UIImagePNGRepresentation(_image);
  }
  NSString *ending = data ? nil : _url.pathExtension;
  if (!ending.length) ending = _options.originalFilename.pathExtension;
  if (!ending.length) ending = [UTType typeWithIdentifier:_options.uniformTypeIdentifier ?: @""].preferredFilenameExtension;
  if (data && _type == PHAssetMediaTypeImage) {  // its first bytes say what it is
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (source) {
      ending = [UTType typeWithIdentifier:(__bridge NSString *)CGImageSourceGetType(source) ?: @""].preferredFilenameExtension ?: ending;
      CFRelease(source);
    }
  }
  if (!ending.length) ending = _type == PHAssetMediaTypeVideo ? @"mp4" : @"jpg";
  NSError *error = nil;
  NSString *file = keep(edit, data, _url, _type == PHAssetMediaTypeVideo ? kMostVideo : kMostImage, ending, &error);
  if (!file) return error;
  NSDictionary *found = lookAt([ApxPhotosFolder() URLByAppendingPathComponent:file], _type);
  if (!found) return problem(PHPhotosErrorChangeNotSupported, @"The file is no picture or video that can be read.");
  NSDate *now = [NSDate date];
  NSMutableDictionary *record = [found mutableCopy];
  [record addEntriesFromDictionary:@{@"id" : _identifier, @"type" : @(_type), @"file" : file, @"created" : now, @"modified" : now,
                                     @"name" : _options.originalFilename ?: _url.lastPathComponent ?: [@"IMG" stringByAppendingPathExtension:ending.uppercaseString]}];
  [self _apxDescribe:record];
  if ((error = [self _apxParts:edit record:record] ?: [self _apxEdit:edit record:record])) return error;
  [edit->_assets addObject:record];
  if (_url && _options.shouldMoveFile) [edit->_gone addObject:_url];
  return nil;
}
- (NSError *)_apxApply:(ApxPhotoEdit *)edit {
  if (_creates) return [self _apxCreate:edit];
  if (_deleted) {
    NSSet *gone = [NSSet setWithArray:[_deleted valueForKey:@"localIdentifier"]];
    NSIndexSet *places = [edit->_assets indexesOfObjectsPassingTest:^BOOL(NSDictionary *r, NSUInteger i, BOOL *stop) { return [gone containsObject:r[@"id"]]; }];
    for (NSDictionary *r in [edit->_assets objectsAtIndexes:places]) {
      leave(edit, r), leave(edit, r[@"original"]), leave(edit, r[@"base"]);
      for (NSDictionary *other in r[@"others"]) leave(edit, other);
    }
    [edit->_assets removeObjectsAtIndexes:places];
    for (NSUInteger i = 0; i < edit->_albums.count; i++) {
      NSMutableDictionary *album = [edit->_albums[i] mutableCopy];
      album[@"assets"] = [album[@"assets"] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id one, NSDictionary *b) { return ![gone containsObject:one]; }]];
      edit->_albums[i] = album;
    }
    return nil;
  }
  NSUInteger place = placeOf(edit->_assets, _identifier);
  if (place == NSNotFound) return problem(PHPhotosErrorChangeNotSupported, @"The asset is not in the library.");
  NSMutableDictionary *record = [edit->_assets[place] mutableCopy];
  [self _apxDescribe:record];
  NSError *error = [self _apxEdit:edit record:record];
  if (error) return error;
  if ([record isEqual:edit->_assets[place]]) return nil;
  record[@"modified"] = [NSDate date];
  edit->_assets[place] = record;
  return nil;
}
@end
@implementation PHAssetCreationRequest
+ (instancetype)creationRequestForAsset { return [self _apxNew:PHAssetMediaTypeUnknown]; }
// One photo or video, and what belongs to it. UNDOCUMENTED: which sets; an edited version only with its adjustment data, a base only with both.
+ (BOOL)supportsAssetResourceTypes:(NSArray<NSNumber *> *)types {
  NSSet *all = [NSSet setWithArray:types ?: @[]];
  BOOL video = [all containsObject:@(PHAssetResourceTypeVideo)];
  if (all.count != types.count || video == [all containsObject:@(PHAssetResourceTypePhoto)]) return NO;
  NSNumber *full = @(video ? PHAssetResourceTypeFullSizeVideo : PHAssetResourceTypeFullSizePhoto), *base = @(video ? PHAssetResourceTypeAdjustmentBaseVideo : PHAssetResourceTypeAdjustmentBasePhoto);
  NSMutableSet *rest = [all mutableCopy];
  [rest minusSet:[NSSet setWithObjects:@(PHAssetResourceTypePhoto), @(PHAssetResourceTypeVideo), full, base, @(PHAssetResourceTypeAdjustmentData), nil]];
  if (!video) [rest minusSet:[NSSet setWithObjects:@(PHAssetResourceTypeAlternatePhoto), @(PHAssetResourceTypePairedVideo), nil]];
  BOOL edited = [all containsObject:full];
  return !rest.count && edited == [all containsObject:@(PHAssetResourceTypeAdjustmentData)] && (edited || ![all containsObject:base]);
}
- (void)_apxTake:(PHAssetResourceType)type from:(id)from options:(PHAssetResourceCreationOptions *)options {
  if (!from) { _wrong = YES; return; }
  if (type != PHAssetResourceTypePhoto && type != PHAssetResourceTypeVideo) {
    if (!_parts) _parts = [NSMutableDictionary dictionary];
    if (_parts[@(type)]) _wrong = YES;
    _parts[@(type)] = @[ from, [options copy] ?: (id)NSNull.null ];
    return;
  }
  if (_type != PHAssetMediaTypeUnknown) _wrong = YES;
  _type = type == PHAssetResourceTypeVideo ? PHAssetMediaTypeVideo : PHAssetMediaTypeImage;
  _options = [options copy];
  if ([from isKindOfClass:[NSData class]]) _data = [from copy];
  else _url = from;
}
- (void)addResourceWithType:(PHAssetResourceType)type data:(NSData *)data options:(PHAssetResourceCreationOptions *)options { [self _apxTake:type from:data options:options]; }
- (void)addResourceWithType:(PHAssetResourceType)type fileURL:(NSURL *)url options:(PHAssetResourceCreationOptions *)options { [self _apxTake:type from:url options:options]; }
@end

@implementation PHAssetCollectionChangeRequest {
  NSString *_identifier;
  BOOL _creates;
  NSArray<PHAssetCollection *> *_deleted;
  BOOL _renamed;
  NSArray<NSString *> *_seen;  // the members that the app knows of, and as it wants them
  NSMutableArray<NSString *> *_members;
  NSMutableSet<NSString *> *_added, *_removed;
}
- (instancetype)init {
  if ((self = [super init])) _added = [NSMutableSet set], _removed = [NSMutableSet set];
  return self;
}
- (void)setTitle:(NSString *)title { _title = [title copy], _renamed = YES; }
+ (instancetype)creationRequestForAssetCollectionWithTitle:(NSString *)title {
  PHAssetCollectionChangeRequest *r = [self new];
  r->_creates = YES;
  r->_identifier = [NSUUID UUID].UUIDString;
  r->_title = [title copy];
  r->_members = [NSMutableArray array];
  return r;
}
+ (void)deleteAssetCollections:(id<NSFastEnumeration>)collections {
  PHAssetCollectionChangeRequest *r = [self new];
  NSMutableArray *all = [NSMutableArray array];
  for (PHAssetCollection *c in collections) [all addObject:c];
  r->_deleted = all;
}
+ (instancetype)changeRequestForAssetCollection:(PHAssetCollection *)collection {
  return [self changeRequestForAssetCollection:collection assets:[PHAsset fetchAssetsInAssetCollection:collection options:nil]];
}
+ (instancetype)changeRequestForAssetCollection:(PHAssetCollection *)collection assets:(PHFetchResult<PHAsset *> *)assets {
  if (![collection _apxRecord]) return nil;  // of those that make themselves there is nothing to change
  PHAssetCollectionChangeRequest *r = [self new];
  r->_identifier = collection.localIdentifier;
  r->_title = collection.localizedTitle;
  r->_seen = [[(assets ?: [PHAsset fetchAssetsInAssetCollection:collection options:nil]) _apxAll] valueForKey:@"localIdentifier"];
  r->_members = [r->_seen mutableCopy];
  return r;
}
- (PHObjectPlaceholder *)placeholderForCreatedAssetCollection {
  return _creates ? [[PHObjectPlaceholder alloc] _apxInitWithIdentifier:_identifier] : nil;
}
static NSMutableArray<NSString *> *identifiers(id<NSFastEnumeration> objects) {
  NSMutableArray *all = [NSMutableArray array];
  for (PHObject *o in objects) if (o.localIdentifier) [all addObject:o.localIdentifier];
  return all;
}
- (NSMutableArray<NSString *> *)_apxAdding:(id<NSFastEnumeration>)assets {
  NSMutableArray *new = identifiers(assets);
  [_added addObjectsFromArray:new];
  [_removed minusSet:[NSSet setWithArray:new]];
  return new;
}
- (void)addAssets:(id<NSFastEnumeration>)assets {
  NSMutableArray *new = [self _apxAdding:assets];
  [new removeObjectsInArray:_members];
  [_members addObjectsFromArray:new];
}
- (void)insertAssets:(id<NSFastEnumeration>)assets atIndexes:(NSIndexSet *)indexes { [_members insertObjects:[self _apxAdding:assets] atIndexes:indexes]; }
- (void)removeAssets:(id<NSFastEnumeration>)assets {
  NSArray *gone = identifiers(assets);
  [_members removeObjectsInArray:gone];
  [_removed addObjectsFromArray:gone];
  [_added minusSet:[NSSet setWithArray:gone]];
}
- (void)removeAssetsAtIndexes:(NSIndexSet *)indexes { [_members removeObjectsAtIndexes:indexes]; }
- (void)replaceAssetsAtIndexes:(NSIndexSet *)indexes withAssets:(id<NSFastEnumeration>)assets {
  [_members replaceObjectsAtIndexes:indexes withObjects:[self _apxAdding:assets]];
}
- (void)moveAssetsAtIndexes:(NSIndexSet *)from toIndex:(NSUInteger)to {  // as documented `to` counts without those that move
  NSArray *moved = [_members objectsAtIndexes:from];
  [_members removeObjectsAtIndexes:from];
  [_members insertObjects:moved atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(to, moved.count)]];
}
// What the album has now, with this request's changes. Members that the app did not see (hidden ones, or those that its fetch
// left out) stay behind the member that they came after.
- (NSArray<NSString *> *)_apxMembersOver:(NSArray<NSString *> *)now {
  if (!_added.count && !_removed.count && [_members isEqual:_seen]) return now;
  NSSet *there = [NSSet setWithArray:now], *seen = [NSSet setWithArray:_seen ?: @[]];
  NSMutableOrderedSet<NSString *> *all = [NSMutableOrderedSet orderedSet];
  for (NSString *one in _members)
    if (![seen containsObject:one] || [there containsObject:one] || [_added containsObject:one]) [all addObject:one];
  NSUInteger after = 0;
  for (NSString *one in now) {
    NSUInteger place = [all indexOfObject:one];
    if (place != NSNotFound) after = place + 1;
    else if (![seen containsObject:one] && ![_removed containsObject:one]) [all insertObject:one atIndex:after++];
  }
  return all.array;
}
- (NSError *)_apxApply:(ApxPhotoEdit *)edit {
  if (_deleted) {
    for (PHAssetCollection *c in _deleted) {
      NSUInteger place = placeOf(edit->_albums, c.localIdentifier);
      if (place != NSNotFound) [edit->_albums removeObjectAtIndex:place];
    }
    return nil;
  }
  NSSet *there = [NSSet setWithArray:[edit->_assets valueForKey:@"id"]];
  NSUInteger place = placeOf(edit->_albums, _identifier);
  if (!_creates && place == NSNotFound) return problem(PHPhotosErrorChangeNotSupported, @"The album is not in the library.");
  NSMutableDictionary *record = _creates ? [@{@"id" : _identifier, @"created" : [NSDate date]} mutableCopy] : [edit->_albums[place] mutableCopy];
  NSMutableOrderedSet *members = [NSMutableOrderedSet orderedSetWithArray:_creates ? _members : [self _apxMembersOver:record[@"assets"] ?: @[]]];
  [members intersectSet:there];
  if (_creates || _renamed) record[@"title"] = _title ?: @"";
  record[@"assets"] = members.array;
  if (_creates) [edit->_albums addObject:record];
  else edit->_albums[place] = record;
  return nil;
}
@end

// ---- The library ----
static PHAuthorizationStatus statusOf(NSInteger a) {
  return !a ? PHAuthorizationStatusNotDetermined : a < 0 ? PHAuthorizationStatusDenied
      : a == 2 ? PHAuthorizationStatusLimited : PHAuthorizationStatusAuthorized;
}
@implementation PHPhotoLibrary {
  NSHashTable<id<PHPhotoLibraryChangeObserver>> *_observers;  // under @synchronized of the library
}
+ (PHPhotoLibrary *)sharedPhotoLibrary {
  static PHPhotoLibrary *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [self new]; });
  return shared;
}
+ (PHAuthorizationStatus)authorizationStatusForAccessLevel:(PHAccessLevel)level {
  NSInteger all = ApxPermission(@"photos");
  if (level != PHAccessLevelAddOnly) return statusOf(all);
  return statusOf(all > 0 ? 1 : ApxPermission(@"photos-add") ?: all);
}
+ (PHAuthorizationStatus)authorizationStatus {  // does not know "limited"
  PHAuthorizationStatus s = [self authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
  return s == PHAuthorizationStatusLimited ? PHAuthorizationStatusAuthorized : s;
}
+ (void)requestAuthorizationForAccessLevel:(PHAccessLevel)level handler:(void (^)(PHAuthorizationStatus))handler {
  void (^done)(NSInteger) = ^(NSInteger a) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      if (handler) handler([self authorizationStatusForAccessLevel:level]);
    });
  };
  if (level == PHAccessLevelAddOnly) {
    if ([self authorizationStatusForAccessLevel:level] != PHAuthorizationStatusNotDetermined) done(0);
    else ApxPermissionAskSimple(@"photos-add", @"NSPhotoLibraryAddUsageDescription", @"Add to your Photos", done);
    return;
  }
  ApxPermissionAsk(@"photos", @"NSPhotoLibraryUsageDescription",
                   [NSString stringWithFormat:@"“%@” Would Like to Access Your Photo Library", ApxAppName()],
                   ApxUsage(@"NSPhotoLibraryUsageDescription"),
                   @[ @"Limit Access…", @"Allow Full Access", @"Don’t Allow" ], @[ @2, @1, @-1 ], done);
}
+ (void)requestAuthorization:(void (^)(PHAuthorizationStatus))handler {
  [self requestAuthorizationForAccessLevel:PHAccessLevelReadWrite handler:^(PHAuthorizationStatus s) {
    if (handler) handler([self authorizationStatus]);
  }];
}

// Asks if nobody has: for the right to add if the app says what for, and otherwise for all.
- (void)_apxAllowed:(void (^)(PHAuthorizationStatus))then {
  if ([PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly] != PHAuthorizationStatusNotDetermined)
    return then([PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly]);
  [PHPhotoLibrary requestAuthorizationForAccessLevel:ApxUsage(@"NSPhotoLibraryAddUsageDescription") ? PHAccessLevelAddOnly : PHAccessLevelReadWrite
                                             handler:^(PHAuthorizationStatus s) { then(s); }];
}
- (BOOL)_apxPerform:(dispatch_block_t)block may:(PHAuthorizationStatus)add error:(NSError **)error {
  NSMutableDictionary *mine = NSThread.currentThread.threadDictionary;
  NSArray *outer = mine[kRequests];
  NSMutableArray<PHChangeRequest *> *requests = [NSMutableArray array];
  mine[kRequests] = requests;
  @try {
    block();
  } @finally {
    mine[kRequests] = outer;
  }
  if (!requests.count) return YES;
  PHAuthorizationStatus all = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
  BOOL may = all == PHAuthorizationStatusAuthorized || all == PHAuthorizationStatusLimited;
  if (!may) may = add == PHAuthorizationStatusAuthorized && ![[requests valueForKey:@"_apxAdds"] containsObject:@NO];
  NSError *failed = may ? nil : problem(PHPhotosErrorAccessUserDenied, nil);
  ApxPhotoEdit *edit = [ApxPhotoEdit new];
  NSDictionary *before, *after;
  @synchronized(self) {  // one block of changes at a time; the lock of the store is not held while files are copied
    before = ApxPhotos();
    edit->_assets = [before[@"assets"] mutableCopy];
    edit->_albums = [before[@"albums"] mutableCopy];
    edit->_made = [NSMutableArray array];
    edit->_gone = [NSMutableArray array];
    for (int others = 0; others < 2; others++)  // an album may take what is only made after it was asked to
      for (PHChangeRequest *r in requests)
        @autoreleasepool { if (!failed && r._apxAdds == !others) failed = [r _apxApply:edit]; }
    after = @{@"assets" : edit->_assets, @"albums" : edit->_albums};
    if (!failed) {
      os_unfair_lock_lock(&ApxPhotosLock);
      if (!ApxPhotosReplace(after)) failed = problem(PHPhotosErrorInternalError, @"The library could not be saved.");
      os_unfair_lock_unlock(&ApxPhotosLock);
    }
  }
  for (NSURL *url in failed ? edit->_made : edit->_gone) [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
  if (error) *error = failed;
  if (failed) return NO;
  NSArray *told;
  @synchronized(self) { told = _observers.allObjects; }
  if (told.count) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("apksim.photos.observers", DISPATCH_QUEUE_SERIAL); });
    PHChange *change = [[PHChange alloc] _apxFrom:before to:after];
    dispatch_async(queue, ^{ for (id<PHPhotoLibraryChangeObserver> o in told) [o photoLibraryDidChange:change]; });
  }
  return YES;
}
- (BOOL)performChangesAndWait:(dispatch_block_t)block error:(NSError **)error {
  __block PHAuthorizationStatus may = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly];
  if (may == PHAuthorizationStatusNotDetermined && !NSThread.isMainThread) {  // the main thread shows the question
    dispatch_semaphore_t answered = dispatch_semaphore_create(0);
    [self _apxAllowed:^(PHAuthorizationStatus s) {
      may = s;
      dispatch_semaphore_signal(answered);
    }];
    dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);
  }
  return [self _apxPerform:block may:may error:error];
}
- (void)performChanges:(dispatch_block_t)block completionHandler:(void (^)(BOOL, NSError *))handler {
  [self _apxAllowed:^(PHAuthorizationStatus s) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      NSError *error = nil;
      BOOL fine = [self _apxPerform:block may:s error:&error];
      if (handler) handler(fine, error);
    });
  }];
}
- (void)registerChangeObserver:(id<PHPhotoLibraryChangeObserver>)observer {
  @synchronized(self) {
    if (!_observers) _observers = [NSHashTable weakObjectsHashTable];
    if (observer) [_observers addObject:observer];
  }
}
- (void)unregisterChangeObserver:(id<PHPhotoLibraryChangeObserver>)observer { @synchronized(self) { [_observers removeObject:observer]; } }
@end

// ---- The files of an asset ----
@implementation PHAssetResource {
 @package
  NSURL *_url;
  NSData *_data;  // if there is no file
}
static PHAssetResource *resource(PHAsset *asset, PHAssetResourceType type, NSDictionary *of, NSString *name) {
  PHAssetResource *r = [PHAssetResource new];
  r->_type = type;
  r->_assetLocalIdentifier = asset.localIdentifier;
  r->_uniformTypeIdentifier = of[@"uti"] ?: @"public.data";
  r->_originalFilename = name ?: @"";
  r->_url = [[PHAsset _apxWith:of] _apxURL];
  return r;
}
// UNDOCUMENTED: how the files of an edit are called, and that adjustment data comes as a property list with its three parts.
+ (NSArray<PHAssetResource *> *)assetResourcesForAsset:(PHAsset *)asset {
  NSDictionary *record = [asset _apxRecord], *original = record[@"original"], *base = record[@"base"];
  if (!record) return @[];
  BOOL video = asset.mediaType == PHAssetMediaTypeVideo;
  NSMutableArray *all = [NSMutableArray array];
  [all addObject:resource(asset, video ? PHAssetResourceTypeVideo : PHAssetResourceTypePhoto, original ?: record, record[@"name"])];
  for (NSDictionary *other in record[@"others"]) [all addObject:resource(asset, [other[@"type"] integerValue], other, other[@"name"])];
  if (!original) return all;
  NSString *ending = [record[@"file"] pathExtension];
  [all addObject:resource(asset, video ? PHAssetResourceTypeFullSizeVideo : PHAssetResourceTypeFullSizePhoto, record, [@"Edited" stringByAppendingPathExtension:ending])];
  if (base) [all addObject:resource(asset, video ? PHAssetResourceTypeAdjustmentBaseVideo : PHAssetResourceTypeAdjustmentBasePhoto, base, [@"Base" stringByAppendingPathExtension:ending])];
  PHAssetResource *r = resource(asset, PHAssetResourceTypeAdjustmentData, @{@"id" : @"", @"uti" : @"com.apple.property-list"}, kAdjustments);
  r->_data = [NSPropertyListSerialization dataWithPropertyList:record[@"adjustment"] ?: @{} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
  [all addObject:r];
  return all;
}
@end
@implementation PHAssetResourceRequestOptions
@end
@implementation PHAssetResourceManager
+ (PHAssetResourceManager *)defaultManager {
  static PHAssetResourceManager *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [self new]; });
  return shared;
}
- (PHAssetResourceDataRequestID)requestDataForAssetResource:(PHAssetResource *)resource
                                                    options:(PHAssetResourceRequestOptions *)options
                                        dataReceivedHandler:(void (^)(NSData *))received
                                          completionHandler:(void (^)(NSError *))done {
  static _Atomic PHAssetResourceDataRequestID last;
  NSURL *url = resource->_url;
  NSData *made = resource->_data;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSError *error = nil;
    NSData *data = made ?: [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:&error];
    if (data) received(data);
    done(data ? nil : error);
  });
  return ++last;
}
- (void)cancelDataRequest:(PHAssetResourceDataRequestID)request {}  // it has all been read by then
- (void)writeDataForAssetResource:(PHAssetResource *)resource toFile:(NSURL *)file
                          options:(PHAssetResourceRequestOptions *)options completionHandler:(void (^)(NSError *))done {
  NSURL *url = resource->_url;
  NSData *made = resource->_data;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSError *error = nil;
    BOOL fine = made ? [made writeToURL:file options:0 error:&error] : [NSFileManager.defaultManager copyItemAtURL:url toURL:file error:&error];
    done(fine ? nil : error);
  });
}
@end

// ---- UIKit's short ways ----
// `selector` has the object, the error and the context for arguments, as documented.
static void add(id object, id target, SEL selector, void *context, void (^change)(void)) {
  [PHPhotoLibrary.sharedPhotoLibrary performChanges:change completionHandler:^(BOOL fine, NSError *error) {
    if (!target || !selector) return;
    dispatch_async(dispatch_get_main_queue(), ^{
      ((void (*)(id, SEL, id, NSError *, void *))objc_msgSend)(target, selector, object, fine ? nil : error, context);
    });
  }];
}
void UIImageWriteToSavedPhotosAlbum(UIImage *image, id target, SEL selector, void *context) {
  add(image, target, selector, context, ^{ [PHAssetChangeRequest creationRequestForAssetFromImage:image]; });
}
BOOL UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(NSString *path) { return path && lookAt([NSURL fileURLWithPath:path], PHAssetMediaTypeVideo); }
void UISaveVideoAtPathToSavedPhotosAlbum(NSString *path, id target, SEL selector, void *context) {
  if (path) add(path, target, selector, context, ^{ [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:[NSURL fileURLWithPath:path]]; });
}
