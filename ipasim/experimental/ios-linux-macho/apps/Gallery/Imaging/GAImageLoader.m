#import "GAImageLoader.h"
#import "GAPhotoLibrary.h"
#import "GAPhotoRenderer.h"

/// Draws one photo and its thumbnail unless it is cancelled before.
@interface GARenderOperation : NSOperation
@property (nonatomic, readonly) GAPhoto *photo;
@property (nonatomic, readonly) NSMutableArray<GAImageHandler> *handlers;  // main thread
@property (atomic, strong, nullable) UIImage *thumbnail;
- (instancetype)initWithPhoto:(GAPhoto *)photo side:(CGFloat)side scale:(CGFloat)scale;
@end

@implementation GARenderOperation {
  CGFloat _side, _scale;
}

- (instancetype)initWithPhoto:(GAPhoto *)photo side:(CGFloat)side scale:(CGFloat)scale {
  if ((self = [super init])) {
    _photo = photo;
    _side = side;
    _scale = scale;
    _handlers = [NSMutableArray array];
    self.name = photo.identifier;
  }
  return self;
}

- (void)main {
  if (self.cancelled) return;
  @autoreleasepool {
    UIImage *image = [GAPhotoRenderer imageOfPhoto:self.photo];
    if (self.cancelled) return;
    self.thumbnail = [GAPhotoRenderer thumbnailOfImage:image side:_side scale:_scale];
  }
}

@end

@implementation GAImageLoader {
  CGFloat _scale;
  NSCache<NSString *, UIImage *> *_thumbnails, *_images;
  NSOperationQueue *_queue;
  NSMutableDictionary<NSString *, GARenderOperation *> *_running;
}

- (instancetype)initWithThumbnailSide:(CGFloat)side scale:(CGFloat)scale {
  if ((self = [super init])) {
    _thumbnailSide = side;
    _scale = scale;
    _thumbnails = [[NSCache alloc] init];
    _thumbnails.name = @"Thumbnails";
    _thumbnails.totalCostLimit = 24 << 20;
    _images = [[NSCache alloc] init];
    _images.countLimit = 6;
    _queue = [[NSOperationQueue alloc] init];
    _queue.name = @"dev.apksim.Gallery.render";
    _queue.maxConcurrentOperationCount = 2;
    _queue.qualityOfService = NSQualityOfServiceUserInitiated;
    _running = [NSMutableDictionary dictionary];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(memoryIsLow)
                                               name:UIApplicationDidReceiveMemoryWarningNotification
                                             object:nil];
  }
  return self;
}

- (void)memoryIsLow {
  [_thumbnails removeAllObjects];
  [_images removeAllObjects];
}

- (UIImage *)cachedThumbnailOfPhoto:(GAPhoto *)photo {
  return [_thumbnails objectForKey:photo.identifier];
}

- (void)loadThumbnailOfPhoto:(GAPhoto *)photo handler:(GAImageHandler)handler {
  NSAssert(NSThread.isMainThread, @"main thread only");
  UIImage *cached = [self cachedThumbnailOfPhoto:photo];
  if (cached) {
    if (handler) handler(photo, cached);
    return;
  }
  GARenderOperation *operation = _running[photo.identifier];
  if (!operation) {
    operation = [[GARenderOperation alloc] initWithPhoto:photo side:self.thumbnailSide scale:_scale];
    _running[photo.identifier] = operation;
    __weak GARenderOperation *weakOperation = operation;
    operation.completionBlock = ^{
      GARenderOperation *done = weakOperation;
      dispatch_async(dispatch_get_main_queue(), ^{ [self finish:done]; });
    };
    [_queue addOperation:operation];
  }
  if (handler) {
    [operation.handlers addObject:[handler copy]];
    operation.queuePriority = NSOperationQueuePriorityHigh;  // on screen, before what is only prefetched
  }
}

- (void)finish:(GARenderOperation *)operation {
  NSString *key = operation.photo.identifier;
  if (!operation || _running[key] != operation) return;
  [_running removeObjectForKey:key];
  UIImage *image = operation.thumbnail;
  if (!image) return;
  _thumbnailsMade++;
  [_thumbnails setObject:image forKey:key cost:(NSUInteger)(image.size.width * image.size.height * _scale * _scale * 4)];
  for (GAImageHandler handler in operation.handlers) handler(operation.photo, image);
}

- (void)cancelThumbnailOfPhoto:(GAPhoto *)photo {
  GARenderOperation *operation = _running[photo.identifier];
  if (operation.handlers.count) return;  // a cell waits for it
  [operation cancel];
  [_running removeObjectForKey:photo.identifier];
}

- (void)loadImageOfPhoto:(GAPhoto *)photo handler:(GAImageHandler)handler {
  UIImage *cached = [_images objectForKey:photo.identifier];
  if (cached) {
    handler(photo, cached);
    return;
  }
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    UIImage *image = [GAPhotoRenderer imageOfPhoto:photo];
    dispatch_async(dispatch_get_main_queue(), ^{
      [self->_images setObject:image forKey:photo.identifier];
      handler(photo, image);
    });
  });
}

@end
