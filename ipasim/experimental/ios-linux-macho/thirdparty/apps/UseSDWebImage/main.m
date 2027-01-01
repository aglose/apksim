// An album over HTTP with SDWebImage: rows that load as they come up, animated images, caches, transformers, prefetching.
@import UIKit;
#import <SDWebImage/SDWebImage.h>

static NSString *base = @"";
static NSURL *at(NSString *path) { return [NSURL URLWithString:[base stringByAppendingString:path]]; }

static NSString *from(SDImageCacheType type) { return type == SDImageCacheTypeMemory ? @"memory" : type == SDImageCacheTypeDisk ? @"disk" : @"network"; }

// "aarrggbb" of a point of an image.
static NSString *colour(UIImage *image, double x, double y) {
  CGFloat c[4] = {0};
  UIColor *found = [image sd_colorAtPoint:CGPointMake(x, y)];
  if (!found) return @"none";
  [found getRed:&c[0] green:&c[1] blue:&c[2] alpha:&c[3]];
  return [NSString stringWithFormat:@"%02lx%02lx%02lx%02lx", lround(c[3] * 255), lround(c[0] * 255), lround(c[1] * 255), lround(c[2] * 255)];
}

// ---- Trials, one after the other on a thread of their own ----

@interface Trials : NSObject
@property (nonatomic, readonly) NSMutableArray *wrong;
@end
@implementation Trials {
  UIImage *_image;
  NSData *_data;
  NSError *_error;
  SDImageCacheType _type;
  int _progress;
}
- (UIImage *)load:(NSString *)path options:(SDWebImageOptions)options context:(SDWebImageContext *)context {
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  _progress = 0;
  [SDWebImageManager.sharedManager loadImageWithURL:path ? at(path) : nil options:options context:context
      progress:^(NSInteger received, NSInteger expected, NSURL *url) { if (received == expected && received > 0) self->_progress++; }
      completed:^(UIImage *image, NSData *data, NSError *error, SDImageCacheType type, BOOL finished, NSURL *url) {
        if (!finished) return;
        self->_image = image, self->_data = data, self->_error = error, self->_type = type;
        dispatch_semaphore_signal(done);
      }];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  return _image;
}
- (UIImage *)load:(NSString *)path { return [self load:path options:0 context:nil]; }
#define TRY(...) \
  if (!(__VA_ARGS__)) [_wrong addObject:@(#__VA_ARGS__)]
#define SAME(a, b) \
  if (![(a) isEqual:(b)]) [_wrong addObject:[NSString stringWithFormat:@"%s = %@", #a, (a)]]

- (void)caches {
  SDImageCache *cache = SDImageCache.sharedImageCache;
  UIImage *one = [self load:@"/pic/101.png"];
  TRY(one && !_error && _type == SDImageCacheTypeNone && _data.length > 0 && _progress > 0);
  TRY(one.size.width == 60 && one.size.height == 40 && one.scale == 1 && one.sd_imageFormat == SDImageFormatPNG && one.sd_isDecoded);
  SAME(colour(one, 5, 5), @"ff9978e7");
  TRY([self load:@"/pic/101.png"] == one && _type == SDImageCacheTypeMemory);
  NSString *key = [SDWebImageManager.sharedManager cacheKeyForURL:at(@"/pic/101.png")];
  SAME(key, at(@"/pic/101.png").absoluteString);
  while (![cache diskImageDataExistsWithKey:key]) usleep(10000);
  TRY([[cache cachePathForKey:key].pathExtension isEqual:@"png"] && [NSFileManager.defaultManager fileExistsAtPath:[cache cachePathForKey:key]]);
  [cache removeImageFromMemoryForKey:key];
  TRY([self load:@"/pic/101.png"] && _type == SDImageCacheTypeDisk && _image != one);
  SAME(colour(_image, 5, 5), @"ff9978e7");
  TRY([self load:@"/pic/101.png" options:SDWebImageFromLoaderOnly context:nil] && _type == SDImageCacheTypeNone);
  TRY(![self load:@"/pic/102.png" options:SDWebImageFromCacheOnly context:nil]);
  // The image at the same address has changed
  TRY([self load:@"/changing.png" options:SDWebImageRefreshCached context:nil]);
  SAME(colour(_image, 1, 1), @"ffff0000");
  // A request joins a download of the same address that is not quite over, and gets its picture
  while (SDWebImageDownloader.sharedDownloader.currentDownloadCount) usleep(1000);
  [self load:@"/changing.png" options:SDWebImageRefreshCached context:nil];  // the old one at once, and the new one when it is there
  for (int i = 0; i < 500 && ![colour([cache imageFromCacheForKey:at(@"/changing.png").absoluteString], 1, 1) isEqual:@"ff0000ff"]; i++) usleep(20000);
  SAME(colour([cache imageFromCacheForKey:at(@"/changing.png").absoluteString], 1, 1), @"ff0000ff");
  // A cache of one's own
  SDImageCache *mine = [[SDImageCache alloc] initWithNamespace:@"mine"];
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  for (int i = 0; i < 5; i++) {
    [mine storeImage:one forKey:[NSString stringWithFormat:@"k%d", i] completion:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  }
  TRY(mine.totalDiskCount == 5 && mine.totalDiskSize > 300 && [mine imageFromMemoryCacheForKey:@"k3"]);
  mine.config.maxDiskAge = 1000;
  [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate : [NSDate dateWithTimeIntervalSinceNow:-5000]} ofItemAtPath:[mine cachePathForKey:@"k1"] error:NULL];
  mine.config.diskCacheExpireType = SDImageCacheConfigExpireTypeModificationDate;
  [mine deleteOldFilesWithCompletionBlock:^{ dispatch_semaphore_signal(done); }];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  TRY(mine.totalDiskCount == 4 && ![mine diskImageDataForKey:@"k1"] && [mine diskImageDataForKey:@"k2"]);
  [mine clearMemory];
  TRY(![mine imageFromMemoryCacheForKey:@"k3"] && [mine imageFromDiskCacheForKey:@"k3"]);
  [mine clearDiskOnCompletion:^{ dispatch_semaphore_signal(done); }];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  TRY(mine.totalDiskCount == 0);
}

- (void)errors {
  TRY(![self load:@"/missing.png"] && [_error.domain isEqual:SDWebImageErrorDomain] && _error.code == SDWebImageErrorInvalidDownloadStatusCode);
  SAME(_error.userInfo[SDWebImageErrorDownloadStatusCodeKey], @404);
  TRY(![self load:@"/text.png"] && _error.code == SDWebImageErrorBadImageData);
  for (int i = 0; i < 50 && _error.code != SDWebImageErrorBlackListed; i++) [self load:@"/text.png"];  // it is blocked only after the completion was called
  TRY(!_image && _error.code == SDWebImageErrorBlackListed);
  TRY(![self load:@"/text.png" options:SDWebImageRetryFailed context:nil] && _error.code == SDWebImageErrorBadImageData);
  TRY(![self load:nil] && _error.code == SDWebImageErrorInvalidURL);
  NSString *kept = base;
  base = @"http://127.0.0.1:9";
  TRY(![self load:@"/a.png"] && [_error.domain isEqual:NSURLErrorDomain] && _error.code == NSURLErrorCannotConnectToHost);
  base = kept;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  dispatch_async(dispatch_get_main_queue(), ^{
    SDWebImageCombinedOperation *op = [SDWebImageManager.sharedManager loadImageWithURL:at(@"/held/1.png") options:0 progress:nil
        completed:^(UIImage *image, NSData *data, NSError *error, SDImageCacheType type, BOOL finished, NSURL *url) {
          self->_error = error;
          dispatch_semaphore_signal(done);
        }];
    [op cancel];
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  TRY([_error.domain isEqual:SDWebImageErrorDomain] && _error.code == SDWebImageErrorCancelled);
  // A header of the request
  id modifier = [SDWebImageDownloaderRequestModifier requestModifierWithBlock:^(NSURLRequest *r) {
    NSMutableURLRequest *m = [r mutableCopy];
    [m setValue:@"album" forHTTPHeaderField:@"X-From"];
    return [m copy];
  }];
  TRY([self load:@"/pic/103.png?modified" options:0 context:@{SDWebImageContextDownloadRequestModifier : modifier}]);
}

- (void)shapes {
  // The picture: 60 x 40, its right half and its lower half in other colours: 1 2 / 3 4
  UIImage *q = [self load:@"/quarters.png"];
  SAME(([@[ colour(q, 1, 1), colour(q, 58, 1), colour(q, 1, 38), colour(q, 58, 38) ] componentsJoinedByString:@" "]), @"ffff0000 ff00ff00 ff0000ff ffffffff");
  UIImage *f = [q sd_flippedImageWithHorizontal:YES vertical:NO];
  SAME(([@[ colour(f, 1, 1), colour(f, 58, 1) ] componentsJoinedByString:@" "]), @"ff00ff00 ffff0000");
  f = [q sd_flippedImageWithHorizontal:NO vertical:YES];
  SAME(([@[ colour(f, 1, 1), colour(f, 58, 1) ] componentsJoinedByString:@" "]), @"ff0000ff ffffffff");
  f = [q sd_rotatedImageWithAngle:M_PI_2 fitSize:YES];  // anticlockwise
  TRY(CGSizeEqualToSize(f.size, CGSizeMake(40, 60)));
  SAME(([@[ colour(f, 1, 1), colour(f, 38, 1), colour(f, 1, 58) ] componentsJoinedByString:@" "]), @"ff00ff00 ffffffff ffff0000");
  f = [q sd_croppedImageWithRect:CGRectMake(20, 10, 20, 20)];
  TRY(CGSizeEqualToSize(f.size, CGSizeMake(20, 20)));
  SAME(([@[ colour(f, 1, 1), colour(f, 18, 18) ] componentsJoinedByString:@" "]), @"ffff0000 ffffffff");
  f = [q sd_resizedImageWithSize:CGSizeMake(40, 40) scaleMode:SDImageScaleModeAspectFill];
  TRY(CGSizeEqualToSize(f.size, CGSizeMake(40, 40)));
  SAME(colour(f, 1, 38), @"ff0000ff");
  f = [q sd_resizedImageWithSize:CGSizeMake(60, 60) scaleMode:SDImageScaleModeAspectFit];
  SAME(([@[ colour(f, 1, 1), colour(f, 1, 11) ] componentsJoinedByString:@" "]), @"00000000 ffff0000");
  f = [q sd_roundedCornerImageWithRadius:15 corners:UIRectCornerTopLeft | UIRectCornerBottomRight borderWidth:4 borderColor:UIColor.blackColor];
  SAME(([@[ colour(f, 0, 0), colour(f, 59, 39), colour(f, 30, 4), colour(f, 4, 25), colour(f, 20, 10) ] componentsJoinedByString:@" "]),
       @"00000000 00000000 ff000000 ff000000 ffff0000");
  f = [q sd_tintedImageWithColor:[UIColor colorWithRed:0 green:0 blue:1 alpha:1]];
  SAME(colour(f, 1, 1), @"ff0000ff");
  f = [q sd_tintedImageWithColor:[UIColor colorWithRed:0 green:0 blue:1 alpha:1] blendMode:kCGBlendModePlusLighter];
  SAME(colour(f, 1, 1), @"ffff00ff");
  f = [q sd_blurredImageWithRadius:8];
  UIColor *middle = [f sd_colorAtPoint:CGPointMake(30, 5)];
  CGFloat r, g, b, a;
  [middle getRed:&r green:&g blue:&b alpha:&a];
  TRY(CGSizeEqualToSize(f.size, q.size) && r > 0.3 && r < 0.7 && g > 0.3 && g < 0.7 && a > 0.95);
  CIFilter *invert = [CIFilter filterWithName:@"CIColorInvert"];
  SAME(colour([q sd_filteredImageWithFilter:invert], 1, 1), @"ff00ffff");
  // In the manager: kept under its own key, beside the original
  id t = [SDImagePipelineTransformer transformerWithTransformers:@[ [SDImageResizingTransformer transformerWithSize:CGSizeMake(30, 20) scaleMode:SDImageScaleModeFill],
                                                                    [SDImageFlippingTransformer transformerWithHorizontal:YES vertical:NO] ]];
  UIImage *made = [self load:@"/quarters.png" options:0 context:@{SDWebImageContextImageTransformer : t}];
  TRY(CGSizeEqualToSize(made.size, CGSizeMake(30, 20)) && made.sd_isTransformed);
  SAME(colour(made, 1, 1), @"ff00ff00");
  TRY([self load:@"/quarters.png" options:0 context:@{SDWebImageContextImageTransformer : t}] == made && _type == SDImageCacheTypeMemory);
  UIImage *small = [self load:@"/quarters.png" options:0 context:@{SDWebImageContextImageThumbnailPixelSize : @(CGSizeMake(30, 30))}];
  TRY(CGSizeEqualToSize(small.size, CGSizeMake(30, 20)) && small.sd_isThumbnail);
  SAME(colour(small, 28, 1), @"ff00ff00");
  UIImage *twice = [self load:@"/quarters@2x.png"];
  TRY(twice.scale == 2 && CGSizeEqualToSize(twice.size, CGSizeMake(30, 20)) && twice.sd_memoryCost == 60 * 40 * 4);
  UIImage *turned = [self load:@"/turned.jpg"];
  TRY(turned.sd_imageFormat == SDImageFormatJPEG && CGSizeEqualToSize(turned.size, [UIImage imageWithData:_data].size) && turned.size.width > 0);
}

- (void)formats {
  [SDImageCache.sharedImageCache clearMemory];  // SDWebImage keeps a thumbnail it made of the file as the image itself
  UIImage *q = [self load:@"/quarters.png"];
  NSData *png = [q sd_imageDataAsFormat:SDImageFormatPNG], *jpeg = [q sd_imageDataAsFormat:SDImageFormatJPEG compressionQuality:0.9];
  TRY([NSData sd_imageFormatForImageData:png] == SDImageFormatPNG && [NSData sd_imageFormatForImageData:jpeg] == SDImageFormatJPEG);
  SAME(colour([UIImage sd_imageWithData:png], 1, 38), @"ff0000ff");
  TRY(CGSizeEqualToSize([UIImage sd_imageWithData:jpeg].size, q.size));
  // GIF
  UIImage *gif = [self load:@"/anim.gif"];
  TRY(gif.sd_isAnimated && gif.images.count > 1 && fabs(gif.duration - 1.0) < 0.001 && gif.sd_imageLoopCount == 3 && gif.sd_imageFrameCount == 3);
  SDAnimatedImage *moving = [SDAnimatedImage imageWithData:_data];
  TRY(moving.animatedImageFrameCount == 3 && moving.animatedImageLoopCount == 3 && moving.animatedImageFormat == SDImageFormatGIF);
  TRY(fabs([moving animatedImageDurationAtIndex:0] - 0.3) < 0.001 && fabs([moving animatedImageDurationAtIndex:2] - 0.4) < 0.001);
  SAME(([@[ colour([moving animatedImageFrameAtIndex:0], 1, 1), colour([moving animatedImageFrameAtIndex:1], 1, 1), colour([moving animatedImageFrameAtIndex:2], 1, 1) ]
           componentsJoinedByString:@" "]), @"ffff0000 ff00ff00 ff0000ff");
  NSData *again = [SDImageGIFCoder.sharedCoder encodedDataWithImage:gif format:SDImageFormatGIF options:nil];
  SDAnimatedImage *back = [SDAnimatedImage imageWithData:again];
  TRY(back.animatedImageFrameCount == 3 && back.animatedImageLoopCount == 3 && fabs([back animatedImageDurationAtIndex:1] - 0.3) < 0.001);
  NSArray<SDImageFrame *> *frames = [SDImageCoderHelper framesFromAnimatedImage:gif];
  TRY(frames.count == 3 && fabs(frames[2].duration - 0.4) < 0.001);
  // Piece by piece
  SDImageIOCoder *growing = [[SDImageIOCoder alloc] initIncrementalWithOptions:nil];
  NSData *whole = [self load:@"/tall.png" options:SDWebImageFromLoaderOnly context:nil] ? _data : nil;
  [growing updateIncrementalData:[whole subdataWithRange:NSMakeRange(0, whole.length / 2)] finished:NO];
  UIImage *half = [growing incrementalDecodedImageWithOptions:nil];
  TRY(half && half.size.width == 100 && half.size.height == 200);
  [growing updateIncrementalData:whole finished:YES];
  SAME(colour([growing incrementalDecodedImageWithOptions:nil], 1, 199), @"ff0000ff");
  TRY(SDImageCoderHelper.defaultScaleDownLimitBytes > 0 && [UIImage sd_decodedImageWithImage:q].sd_isDecoded);
}

- (void)prefetch {
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  NSMutableArray *urls = [NSMutableArray array];
  for (int i = 200; i < 210; i++) [urls addObject:at([NSString stringWithFormat:@"/pic/%d.png", i])];
  [urls addObject:at(@"/missing2.png")];
  __block NSUInteger finished = 0, skipped = 0, steps = 0;
  [SDWebImagePrefetcher.sharedImagePrefetcher prefetchURLs:urls options:SDWebImageLowPriority context:nil progress:^(NSUInteger n, NSUInteger total) { steps++; }
      completed:^(NSUInteger n, NSUInteger s) {
        finished = n, skipped = s;
        dispatch_semaphore_signal(done);
      }];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  TRY(finished == 11 && skipped == 1 && steps == 11);
  TRY([self load:@"/pic/205.png"] && _type != SDImageCacheTypeNone);
}
- (NSString *)run {
  _wrong = [NSMutableArray array];
  for (NSString *part in @[ @"caches", @"errors", @"shapes", @"formats", @"prefetch" ]) {
    NSLog(@"trials: %@", part);
    ((void (*)(id, SEL))[self methodForSelector:NSSelectorFromString(part)])(self, NSSelectorFromString(part));
  }
  return _wrong.count ? [_wrong componentsJoinedByString:@"\n"] : @"All trials pass";
}
@end

// ---- The album ----

@interface AlbumViewController : UITableViewController
@end
@implementation AlbumViewController {
  UILabel *_said;
  NSUInteger _cancelled;
  UIImage *_placeholder;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Album";
  self.tableView.rowHeight = 60;
  _placeholder = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(60, 40)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [UIColor.grayColor setFill];
    [c fillRect:CGRectMake(0, 0, 60, 40)];
  }];
  NSMutableArray *items = [NSMutableArray array];
  for (NSArray *b in @[ @[ @"Forget", @"forget" ], @[ @"Count", @"count" ], @[ @"Moving", @"moving" ], @[ @"Trials", @"trials" ] ])
    [items addObject:[[UIBarButtonItem alloc] initWithTitle:b[0] style:UIBarButtonItemStylePlain target:self action:NSSelectorFromString(b[1])]];
  self.toolbarItems = items;
  _said = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 300, 30)];
  _said.numberOfLines = 0;
  _said.font = [UIFont systemFontOfSize:12];
  self.tableView.tableHeaderView = _said;
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  self.navigationController.toolbarHidden = NO;
}
- (void)say:(NSString *)text {
  _said.text = text;
  [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
}
- (void)forget {
  [SDImageCache.sharedImageCache clearMemory];
  [self.tableView reloadData];
}
- (void)count {
  [SDImageCache.sharedImageCache calculateSizeWithCompletionBlock:^(NSUInteger files, NSUInteger size) {
    self.title = [NSString stringWithFormat:@"%lu files, %lu cancelled", (unsigned long)files, (unsigned long)self->_cancelled];
  }];
}
- (void)trials {
  [self say:@"trying"];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSString *result = [[Trials new] run];
    dispatch_async(dispatch_get_main_queue(), ^{ [self say:result]; });
  });
}
- (void)moving {
  UIViewController *page = [UIViewController new];
  page.title = @"Moving";
  page.view.backgroundColor = UIColor.whiteColor;
  SDAnimatedImageView *a = [[SDAnimatedImageView alloc] initWithFrame:CGRectMake(20, 200, 100, 100)];
  UILabel *loops = [[UILabel alloc] initWithFrame:CGRectMake(20, 320, 350, 30)];
  [page.view addSubview:loops];
  [a sd_setImageWithURL:at(@"/anim.gif?player") completed:^(UIImage *image, NSError *error, SDImageCacheType type, NSURL *url) {
    loops.text = [NSString stringWithFormat:@"%@, %lu frames", image.class, (unsigned long)[(SDAnimatedImage *)image animatedImageFrameCount]];
  }];
  UIImageView *b = [[UIImageView alloc] initWithFrame:CGRectMake(140, 200, 100, 100)];
  b.sd_imageIndicator = SDWebImageActivityIndicator.grayIndicator;
  b.sd_imageTransition = SDWebImageTransition.fadeTransition;
  [b sd_setImageWithURL:at(@"/anim.gif?forever")];
  UIButton *c = [[UIButton alloc] initWithFrame:CGRectMake(260, 200, 60, 40)];
  [c sd_setImageWithURL:at(@"/pic/7.png") forState:UIControlStateNormal];
  [c sd_setBackgroundImageWithURL:at(@"/quarters.png") forState:UIControlStateHighlighted];
  for (UIView *v in @[ a, b, c ]) [page.view addSubview:v];
  [self.navigationController pushViewController:page animated:YES];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return 60; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"p"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"p"];
  NSInteger n = path.row;
  cell.textLabel.text = [NSString stringWithFormat:@"%ld: loading", (long)n];
  SDWebImageContext *round = n % 5 ? nil : @{SDWebImageContextImageTransformer : [SDImageRoundCornerTransformer transformerWithRadius:20 corners:UIRectCornerAllCorners borderWidth:0 borderColor:nil]};
  [cell.imageView sd_setImageWithURL:at([NSString stringWithFormat:@"/pic/%ld.png", (long)n]) placeholderImage:_placeholder options:0 context:round progress:nil
      completed:^(UIImage *image, NSError *error, SDImageCacheType type, NSURL *url) {
        if ([error.domain isEqual:SDWebImageErrorDomain] && error.code == SDWebImageErrorCancelled) self->_cancelled++;
        else cell.textLabel.text = [NSString stringWithFormat:@"%ld: %@", (long)n, error.localizedDescription ?: from(type)];
      }];
  return cell;
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  base = NSProcessInfo.processInfo.environment[@"ALBUM"] ?: @"";
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[AlbumViewController new]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
