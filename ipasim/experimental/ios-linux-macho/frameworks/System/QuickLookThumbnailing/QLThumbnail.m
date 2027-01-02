// https://developer.apple.com/documentation/quicklookthumbnailing
// Thumbnails of what this system can draw: pictures, PDF pages, films' first pictures and text. The rest has an icon and no thumbnail.
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <UIKit/UIKit.h>
#import "apx.h"

NSErrorDomain const QLThumbnailErrorDomain = @"QLThumbnailErrorDomain";

static NSError *failure(QLThumbnailError code, NSError *under) {
  return [NSError errorWithDomain:QLThumbnailErrorDomain code:code userInfo:under ? @{NSUnderlyingErrorKey : under} : nil];
}

@interface QLThumbnailGenerationRequest ()
@property(strong) NSURL *apxURL;
@property BOOL apxCancelled;
@end

@implementation QLThumbnailGenerationRequest {
  UTType *_contentType;
}
+ (BOOL)supportsSecureCoding {
  return YES;
}

- (instancetype)initWithFileAtURL:(NSURL *)url
                             size:(CGSize)size
                            scale:(CGFloat)scale
              representationTypes:(QLThumbnailGenerationRequestRepresentationTypes)types {
  if (!(self = [super init])) return nil;
  _apxURL = url;
  _size = size;
  _scale = scale;
  _representationTypes = types;
  return self;
}

- (UTType *)contentType {
  return _contentType ?: [UTType typeWithFilenameExtension:_apxURL.pathExtension] ?: UTTypeData;
}

- (void)setContentType:(UTType *)type {
  _contentType = [type copy];
}

- (id)copyWithZone:(NSZone *)zone {
  QLThumbnailGenerationRequest *copy = [[QLThumbnailGenerationRequest alloc] initWithFileAtURL:_apxURL size:_size scale:_scale representationTypes:_representationTypes];
  copy.contentType = _contentType;
  copy.minimumDimension = _minimumDimension;
  copy.iconMode = _iconMode;
  return copy;
}

- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_apxURL forKey:@"url"];
  [coder encodeCGSize:_size forKey:@"size"];
  [coder encodeDouble:_scale forKey:@"scale"];
  [coder encodeInteger:(NSInteger)_representationTypes forKey:@"types"];
  [coder encodeDouble:_minimumDimension forKey:@"minimumDimension"];
  [coder encodeBool:_iconMode forKey:@"iconMode"];
  [coder encodeObject:_contentType.identifier forKey:@"contentType"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
  NSURL *url = [coder decodeObjectOfClass:NSURL.class forKey:@"url"];
  if (!url) return nil;
  self = [self initWithFileAtURL:url
                            size:[coder decodeCGSizeForKey:@"size"]
                           scale:[coder decodeDoubleForKey:@"scale"]
             representationTypes:(NSUInteger)[coder decodeIntegerForKey:@"types"]];
  _minimumDimension = [coder decodeDoubleForKey:@"minimumDimension"];
  _iconMode = [coder decodeBoolForKey:@"iconMode"];
  NSString *type = [coder decodeObjectOfClass:NSString.class forKey:@"contentType"];
  if (type) _contentType = [UTType typeWithIdentifier:type];
  return self;
}
@end

@implementation QLThumbnailRepresentation
- (instancetype)initApx:(UIImage *)image type:(QLThumbnailRepresentationType)type content:(CGRect)rect {
  if (!(self = [super init])) return nil;
  _UIImage = image;
  _type = type;
  _contentRect = rect;
  return self;
}

- (CGImageRef)CGImage {
  return _UIImage.CGImage;
}
@end

// ---- Drawing ----

static UIImage *draw(CGSize size, CGFloat scale, BOOL opaque, void (^block)(CGContextRef)) {
  UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
  format.scale = scale;
  format.opaque = opaque;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
    block(context.CGContext);
  }];
}

// The biggest of a size's shape in the room, and not bigger than the picture itself.
static CGSize fitted(CGSize size, CGSize room, CGFloat most) {
  if (size.width <= 0 || size.height <= 0) return CGSizeZero;
  CGFloat by = MIN(MIN(room.width / size.width, room.height / size.height), most);
  return CGSizeMake(MAX(round(size.width * by), 1), MAX(round(size.height * by), 1));
}

static UIImage *ofPicture(UIImage *picture, CGSize room, CGFloat scale) {
  CGSize size = fitted(picture.size, room, picture.scale / scale);
  if (size.width <= 0) return nil;
  return draw(size, scale, NO, ^(CGContextRef context) {
    [picture drawInRect:CGRectMake(0, 0, size.width, size.height)];
  });
}

static UIImage *ofPage(NSURL *url, CGSize room, CGFloat scale) {
  CGPDFDocumentRef document = CGPDFDocumentCreateWithURL((__bridge CFURLRef)url);
  CGPDFPageRef page = document ? CGPDFDocumentGetPage(document, 1) : NULL;
  UIImage *image;
  if (page) {
    CGSize whole = CGPDFPageGetBoxRect(page, kCGPDFCropBox).size;
    if (CGPDFPageGetRotationAngle(page) % 180) whole = CGSizeMake(whole.height, whole.width);
    CGSize size = fitted(whole, room, CGFLOAT_MAX);
    if (size.width > 0)
      image = draw(size, scale, YES, ^(CGContextRef context) {
        [UIColor.whiteColor setFill];
        UIRectFill(CGRectMake(0, 0, size.width, size.height));
        CGContextTranslateCTM(context, 0, size.height);
        CGContextScaleCTM(context, size.width / whole.width, -size.height / whole.height);
        CGContextConcatCTM(context, CGPDFPageGetDrawingTransform(page, kCGPDFCropBox, (CGRect){CGPointZero, whole}, 0, true));
        CGContextDrawPDFPage(context, page);
      });
  }
  if (document) CGPDFDocumentRelease(document);
  return image;
}

static UIImage *ofText(NSURL *url, CGSize room, CGFloat scale) {
  NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:url.path];
  NSData *start = [file readDataOfLength:4096];
  [file closeFile];
  NSString *text;
  // The cut may be inside a character.
  for (NSUInteger less = 0; !text && less < 4 && less <= start.length; less++)
    text = [[NSString alloc] initWithData:[start subdataWithRange:NSMakeRange(0, start.length - less)] encoding:NSUTF8StringEncoding];
  if (!text) return nil;
  CGSize size = fitted(CGSizeMake(612, 792), room, CGFLOAT_MAX);
  return draw(size, scale, YES, ^(CGContextRef context) {
    [UIColor.whiteColor setFill];
    UIRectFill(CGRectMake(0, 0, size.width, size.height));
    CGFloat margin = size.width * 0.08;
    [text drawInRect:CGRectMake(margin, margin, size.width - 2 * margin, size.height - 2 * margin)
        withAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:MAX(size.width / 24, 3)], NSForegroundColorAttributeName : UIColor.blackColor}];
  });
}

// A sheet of paper with a turned corner and the name's extension. Ours: the system's icons are not here.
static UIImage *iconOf(QLThumbnailGenerationRequest *request) {
  CGSize size = fitted(CGSizeMake(3, 4), request.size, CGFLOAT_MAX);
  if (size.width <= 0) return nil;
  NSString *name = request.apxURL.pathExtension.uppercaseString;
  return draw(size, request.scale, NO, ^(CGContextRef context) {
    CGFloat w = size.width, h = size.height, corner = w * 0.28;
    UIBezierPath *sheet = [UIBezierPath bezierPath];
    [sheet moveToPoint:CGPointMake(0.5, 0.5)];
    [sheet addLineToPoint:CGPointMake(w - corner, 0.5)];
    [sheet addLineToPoint:CGPointMake(w - 0.5, corner)];
    [sheet addLineToPoint:CGPointMake(w - 0.5, h - 0.5)];
    [sheet addLineToPoint:CGPointMake(0.5, h - 0.5)];
    [sheet closePath];
    [UIColor.whiteColor setFill];
    [[UIColor colorWithWhite:0.75 alpha:1] setStroke];
    [sheet fill];
    [sheet stroke];
    UIBezierPath *fold = [UIBezierPath bezierPath];
    [fold moveToPoint:CGPointMake(w - corner, 0.5)];
    [fold addLineToPoint:CGPointMake(w - corner, corner)];
    [fold addLineToPoint:CGPointMake(w - 0.5, corner)];
    [fold stroke];
    if (!name.length) return;
    UIFont *font = [UIFont systemFontOfSize:w * 0.2 weight:UIFontWeightSemibold];
    NSDictionary *look = @{NSFontAttributeName : font, NSForegroundColorAttributeName : [UIColor colorWithWhite:0.45 alpha:1]};
    CGSize text = [name sizeWithAttributes:look];
    [name drawAtPoint:CGPointMake((w - text.width) / 2, h * 0.7 - text.height / 2) withAttributes:look];
  });
}

static UIImage *thumbnailOf(QLThumbnailGenerationRequest *request) {
  UTType *type = request.contentType;
  CGSize room = request.size;
  CGFloat scale = request.scale;
  if ([type conformsToType:UTTypePDF]) return ofPage(request.apxURL, room, scale);
  if ([type conformsToType:UTTypeText]) return ofText(request.apxURL, room, scale);
  if ([type conformsToType:UTTypeMovie] || [type conformsToType:UTTypeVideo]) {
    AVAssetImageGenerator *frames = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset URLAssetWithURL:request.apxURL options:nil]];
    frames.appliesPreferredTrackTransform = YES;
    CGImageRef frame = [frames copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
    if (!frame) return nil;
    UIImage *image = ofPicture([UIImage imageWithCGImage:frame], room, scale);
    CGImageRelease(frame);
    return image;
  }
  UIImage *picture = [UIImage imageWithContentsOfFile:request.apxURL.path];
  return picture ? ofPicture(picture, room, scale) : nil;
}

// In icon mode a thumbnail has a frame.
static QLThumbnailRepresentation *finished(UIImage *image, QLThumbnailRepresentationType type, BOOL icon) {
  CGRect whole = {CGPointZero, image.size};
  if (!icon || type == QLThumbnailRepresentationTypeIcon) return [[QLThumbnailRepresentation alloc] initApx:image type:type content:whole];
  UIImage *framed = draw(image.size, image.scale, NO, ^(CGContextRef context) {
    [[UIBezierPath bezierPathWithRoundedRect:whole cornerRadius:3] addClip];
    [image drawInRect:whole];
    [[UIColor colorWithWhite:0 alpha:0.2] setStroke];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectInset(whole, 0.5, 0.5) cornerRadius:3] stroke];
  });
  return [[QLThumbnailRepresentation alloc] initApx:framed type:type content:whole];
}

// ---- The generator ----

@implementation QLThumbnailGenerator {
  dispatch_queue_t _queue;
}
+ (QLThumbnailGenerator *)sharedGenerator {
  static QLThumbnailGenerator *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [self new];
  });
  return shared;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  _queue = dispatch_queue_create("apksim.thumbnails", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
  return self;
}

static NSError *wrong(QLThumbnailGenerationRequest *request) {
  if (request.apxCancelled) return failure(QLThumbnailErrorRequestCancelled, nil);
  if (!request.apxURL.fileURL || request.size.width <= 0 || request.size.height <= 0 || request.scale <= 0) return failure(QLThumbnailErrorRequestInvalid, nil);
  if (![NSFileManager.defaultManager isReadableFileAtPath:request.apxURL.path])
    return failure(QLThumbnailErrorGenerationFailed, [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil]);
  return nil;
}

static QLThumbnailRepresentation *made(QLThumbnailGenerationRequest *request, BOOL quick, NSError **error) {
  if ((*error = wrong(request))) return nil;
  UIImage *image = quick ? iconOf(request) : thumbnailOf(request);
  if (request.apxCancelled) *error = failure(QLThumbnailErrorRequestCancelled, nil);
  else if (!image) {
    apx_gap("QuickLookThumbnailing: a thumbnail of anything but pictures, PDF, films and text");
    *error = failure(QLThumbnailErrorGenerationFailed, nil);
  } else if (MAX(image.size.width, image.size.height) < request.minimumDimension) *error = failure(QLThumbnailErrorGenerationFailed, nil);
  else return finished(image, quick ? QLThumbnailRepresentationTypeIcon : QLThumbnailRepresentationTypeThumbnail, request.iconMode);
  return nil;
}

static const QLThumbnailGenerationRequestRepresentationTypes kPictures =
    QLThumbnailGenerationRequestRepresentationTypeThumbnail | QLThumbnailGenerationRequestRepresentationTypeLowQualityThumbnail;

static QLThumbnailRepresentation *best(QLThumbnailGenerationRequest *request, NSError **error) {
  QLThumbnailRepresentation *found;
  *error = nil;
  if (request.representationTypes & kPictures) found = made(request, NO, error);
  if (!found && !request.apxCancelled && (request.representationTypes & QLThumbnailGenerationRequestRepresentationTypeIcon)) found = made(request, YES, error);
  if (!found && !*error) *error = failure(QLThumbnailErrorRequestInvalid, nil);
  return found;
}

- (void)generateBestRepresentationForRequest:(QLThumbnailGenerationRequest *)request
                           completionHandler:(void (^)(QLThumbnailRepresentation *, NSError *))completion {
  dispatch_async(_queue, ^{
    NSError *error;
    QLThumbnailRepresentation *found = best(request, &error);
    completion(found, found ? nil : error);
  });
}

// The quick one of low quality is skipped, as the documentation lets it be.
- (void)generateRepresentationsForRequest:(QLThumbnailGenerationRequest *)request
                            updateHandler:(void (^)(QLThumbnailRepresentation *, QLThumbnailRepresentationType, NSError *))update {
  dispatch_async(_queue, ^{
    NSError *error;
    if (request.representationTypes & QLThumbnailGenerationRequestRepresentationTypeIcon) {
      QLThumbnailRepresentation *icon = made(request, YES, &error);
      if (update) update(icon, QLThumbnailRepresentationTypeIcon, error);
    }
    if (request.representationTypes & kPictures) {
      QLThumbnailRepresentation *picture = made(request, NO, &error);
      BOOL full = (request.representationTypes & QLThumbnailGenerationRequestRepresentationTypeThumbnail) != 0;
      if (update) update(picture, full ? QLThumbnailRepresentationTypeThumbnail : QLThumbnailRepresentationTypeLowQualityThumbnail, error);
    }
    if (!(request.representationTypes & 7) && update) update(nil, QLThumbnailRepresentationTypeIcon, failure(QLThumbnailErrorRequestInvalid, nil));
  });
}

- (void)saveBestRepresentationForRequest:(QLThumbnailGenerationRequest *)request
                             toFileAtURL:(NSURL *)url
                           asContentType:(UTType *)type
                       completionHandler:(void (^)(NSError *))completion {
  [self saveBestRepresentationForRequest:request toFileAtURL:url withContentType:type.identifier completionHandler:completion];
}

- (void)saveBestRepresentationForRequest:(QLThumbnailGenerationRequest *)request
                             toFileAtURL:(NSURL *)url
                         withContentType:(NSString *)type
                       completionHandler:(void (^)(NSError *))completion {
  dispatch_async(_queue, ^{
    NSError *error;
    QLThumbnailRepresentation *found = best(request, &error);
    if (found) {
      CGImageDestinationRef file = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, (__bridge CFStringRef)type, 1, NULL);
      if (file) CGImageDestinationAddImage(file, found.CGImage, NULL);
      error = file && CGImageDestinationFinalize(file) ? nil : failure(QLThumbnailErrorSavingToURLFailed, nil);
      if (file) CFRelease(file);
    }
    completion(error);
  });
}

- (void)cancelRequest:(QLThumbnailGenerationRequest *)request {
  request.apxCancelled = YES;
}
@end

// ---- For an extension that makes thumbnails of the app's own files ----
// Nothing starts extensions here, so nothing asks a provider.

@implementation QLThumbnailProvider
- (void)provideThumbnailForFileRequest:(QLFileThumbnailRequest *)request completionHandler:(void (^)(QLThumbnailReply *, NSError *))handler {
  handler(nil, nil);
}
@end

@implementation QLFileThumbnailRequest
@end

@implementation QLThumbnailReply
+ (instancetype)replyWithContextSize:(CGSize)size drawingBlock:(BOOL (^)(CGContextRef))block {
  return [self new];
}

+ (instancetype)replyWithContextSize:(CGSize)size currentContextDrawingBlock:(BOOL (^)(void))block {
  return [self new];
}

+ (instancetype)replyWithImageFileURL:(NSURL *)url {
  return [self new];
}

- (instancetype)init {
  if ((self = [super init])) apx_gap("QuickLookThumbnailing: thumbnail extensions are not started");
  return self;
}
@end
