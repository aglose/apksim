// Editing the content of an asset: what an app gets to begin with, and what it gives back.
#import <ImageIO/ImageIO.h>
#import "Photos_Private.h"

@implementation PHAdjustmentData
- (instancetype)initWithFormatIdentifier:(NSString *)identifier formatVersion:(NSString *)version data:(NSData *)data {
  if ((self = [super init])) _formatIdentifier = [identifier copy] ?: @"", _formatVersion = [version copy] ?: @"", _data = [data copy] ?: [NSData data];
  return self;
}
@end
@interface PHContentEditingInput ()
@property (nonatomic) PHAsset *_apxOf;  // the version that it is about
@end
@implementation PHContentEditingInput {
 @package
  PHAdjustmentData *_adjustmentData;
  UIImage *_displaySizeImage;
}
- (PHAssetMediaType)mediaType { return __apxOf.mediaType; }
- (PHAssetMediaSubtype)mediaSubtypes { return __apxOf.mediaSubtypes; }
- (PHAssetPlaybackStyle)playbackStyle { return __apxOf.playbackStyle; }
- (NSDate *)creationDate { return __apxOf.creationDate; }
- (CLLocation *)location { return __apxOf.location; }
- (NSString *)uniformTypeIdentifier { return [__apxOf _apxRecord][@"uti"]; }
- (UTType *)contentType { return self.uniformTypeIdentifier ? [UTType typeWithIdentifier:self.uniformTypeIdentifier] : nil; }
- (NSURL *)fullSizeImageURL { return self.mediaType == PHAssetMediaTypeImage ? [__apxOf _apxURL] : nil; }
- (int)fullSizeImageOrientation {
  CGImageSourceRef source = self.fullSizeImageURL ? CGImageSourceCreateWithURL((__bridge CFURLRef)self.fullSizeImageURL, NULL) : NULL;
  if (!source) return 1;
  NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), NULL));
  CFRelease(source);
  int way = [p[(id)kCGImagePropertyOrientation] intValue];
  return way >= 1 && way <= 8 ? way : 1;
}
- (AVAsset *)audiovisualAsset { return self.mediaType == PHAssetMediaTypeVideo ? [AVURLAsset URLAssetWithURL:[__apxOf _apxURL] options:nil] : nil; }
- (AVAsset *)avAsset { return self.audiovisualAsset; }
@end
@implementation PHContentEditingInputRequestOptions
@end
@implementation PHContentEditingOutput {
  NSString *_asset, *_from;
  BOOL _video;
}
- (instancetype)_apxInit:(NSString *)asset video:(BOOL)video __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _asset = asset;
    _video = video;
    NSString *name = [[NSUUID UUID].UUIDString stringByAppendingPathExtension:video ? @"mov" : @"jpg"];
    _renderedContentURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
  }
  return self;
}
- (instancetype)initWithContentEditingInput:(PHContentEditingInput *)input {
  if ((self = [self _apxInit:input._apxOf.localIdentifier video:input.mediaType == PHAssetMediaTypeVideo])) _from = [input._apxOf _apxRecord][@"file"];
  return self;
}
// UNDOCUMENTED: of a placeholder it is not known what it will be: a picture, as in the documentation's example.
- (instancetype)initWithPlaceholderForCreatedAsset:(PHObjectPlaceholder *)placeholder { return [self _apxInit:placeholder.localIdentifier video:NO]; }
- (void)dealloc { [NSFileManager.defaultManager removeItemAtURL:_renderedContentURL error:NULL]; }
- (NSString *)_apxAsset { return _asset; }
- (NSString *)_apxFrom { return _from; }
- (UTType *)defaultRenderedContentType { return _video ? UTTypeQuickTimeMovie : UTTypeJPEG; }
- (NSArray<UTType *> *)supportedRenderedContentTypes { return @[ self.defaultRenderedContentType ]; }
- (NSURL *)renderedContentURLForType:(UTType *)type error:(NSError **)error {
  if ([type isEqual:self.defaultRenderedContentType]) return _renderedContentURL;
  if (error) *error = [NSError errorWithDomain:PHPhotosErrorDomain code:PHPhotosErrorChangeNotSupported userInfo:nil];
  return nil;
}
@end

@implementation PHAsset (Editing)
- (BOOL)hasAdjustments { return [self _apxRecord][@"adjustment"] != nil; }
- (NSString *)adjustmentFormatIdentifier { return [self _apxRecord][@"adjustment"][@"formatIdentifier"]; }
- (NSDate *)adjustmentTimestamp { return [self _apxRecord][@"adjusted"]; }
static NSMutableIndexSet *gRunning;  // under @synchronized of the class
// The app is asked on the main thread whether it knows the last edit, and gets the answer there. UNDOCUMENTED: both; without a block for the
// question it is taken for no; no picture for the display has a side of more than 2048 pixels.
- (PHContentEditingInputRequestID)requestContentEditingInputWithOptions:(PHContentEditingInputRequestOptions *)options completionHandler:(void (^)(PHContentEditingInput *, NSDictionary *))handler {
  static PHContentEditingInputRequestID last;
  PHContentEditingInputRequestID mine;
  @synchronized([PHAsset class]) {
    mine = ++last;
    if (!gRunning) gRunning = [NSMutableIndexSet indexSet];
    [gRunning addIndex:mine];
  }
  BOOL (^knows)(PHAdjustmentData *) = options.canHandleAdjustmentData;
  BOOL shows = !options.skipsDisplaySizeImage;
  dispatch_async(dispatch_get_main_queue(), ^{
    NSDictionary *a = [self _apxRecord][@"adjustment"];
    PHContentEditingInput *input = [PHContentEditingInput new];
    if (a) input->_adjustmentData = [[PHAdjustmentData alloc] initWithFormatIdentifier:a[@"formatIdentifier"] formatVersion:a[@"formatVersion"] data:a[@"data"]];
    // What the last edit began from, or else what it has made, whose recipe then says nothing to the app.
    if (a && knows && knows(input->_adjustmentData)) input._apxOf = [self _apxRecord][@"base"] ? [self _apxVersion:@"base"] : [self _apxVersion:@"original"];
    else input._apxOf = self, input->_adjustmentData = nil;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      BOOL there = [[input._apxOf _apxURL] checkResourceIsReachableAndReturnError:NULL];
      if (there && shows) @autoreleasepool { input->_displaySizeImage = ApxPhotoImage(input._apxOf, 2048); }
      dispatch_async(dispatch_get_main_queue(), ^{
        BOOL wanted;
        @synchronized([PHAsset class]) { wanted = [gRunning containsIndex:mine], [gRunning removeIndex:mine]; }
        NSMutableDictionary *info = [@{PHContentEditingInputResultIsInCloudKey : @NO} mutableCopy];
        if (!wanted) info[PHContentEditingInputCancelledKey] = @YES;
        else if (!there) info[PHContentEditingInputErrorKey] = [NSError errorWithDomain:PHPhotosErrorDomain code:PHPhotosErrorInternalError userInfo:nil];
        handler(wanted && there ? input : nil, info);
      });
    });
  });
  return mine;
}
- (void)cancelContentEditingInputRequest:(PHContentEditingInputRequestID)request {
  @synchronized([PHAsset class]) { if (request && request < NSNotFound) [gRunning removeIndex:request]; }
}
@end
