#import "RDRImageLoader.h"

@interface RDRImageDownload : NSObject
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, strong) NSMutableDictionary<NSUUID *, RDRImageCompletion> *handlers;
@end

@implementation RDRImageDownload
@end

@implementation RDRImageLoader {
    NSURLSession *_session;
    NSCache<NSURL *, UIImage *> *_cache;
    NSMutableDictionary<NSURL *, RDRImageDownload *> *_downloads;
    dispatch_queue_t _decodeQueue;
}

+ (RDRImageLoader *)sharedLoader {
    static RDRImageLoader *loader;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        loader = [[self alloc] init];
    });
    return loader;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration defaultSessionConfiguration];
        // Pictures never change under their address: what is on disk is good, also without a connection.
        configuration.requestCachePolicy = NSURLRequestReturnCacheDataElseLoad;
        configuration.HTTPMaximumConnectionsPerHost = 4;
        _session = [NSURLSession sessionWithConfiguration:configuration];
        _cache = [[NSCache alloc] init];
        _cache.name = @"Thumbnails";
        _cache.totalCostLimit = 24 * 1024 * 1024;
        _downloads = [NSMutableDictionary dictionary];
        _decodeQueue = dispatch_queue_create("dev.apksim.tests.Reader.decode",
                                             dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_USER_INITIATED, 0));
    }
    return self;
}

- (UIImage *)cachedImageForURL:(NSURL *)url {
    return [_cache objectForKey:url];
}

- (id<NSObject>)loadImageAtURL:(NSURL *)url pointSize:(CGSize)size completion:(RDRImageCompletion)completion {
    NSUUID *token = [NSUUID UUID];
    RDRImageDownload *download = _downloads[url];
    if (download) {
        download.handlers[token] = completion;
        return token;
    }
    download = [[RDRImageDownload alloc] init];
    download.handlers = [NSMutableDictionary dictionaryWithObject:completion forKey:token];
    _downloads[url] = download;

    CGFloat scale = [UIScreen mainScreen].scale;
    __weak typeof(self) weakSelf = self;
    __weak RDRImageDownload *weakDownload = download;
    download.task = [_session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || error.code == NSURLErrorCancelled) {
            return;
        }
        dispatch_async(strongSelf->_decodeQueue, ^{
            BOOL ok = [(NSHTTPURLResponse *)response statusCode] == 200;
            UIImage *image = ok && data ? [strongSelf thumbnailWithData:data size:size scale:scale] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishDownload:weakDownload ofURL:url withImage:image];
            });
        });
    }];
    [download.task resume];
    return token;
}

- (void)finishDownload:(RDRImageDownload *)download ofURL:(NSURL *)url withImage:(UIImage *)image {
    if (image) {
        NSUInteger cost = (NSUInteger)(image.size.width * image.scale * image.size.height * image.scale * 4);
        [_cache setObject:image forKey:url cost:cost];
    }
    if (!download || _downloads[url] != download) {
        return; // cancelled, or asked for again since
    }
    [_downloads removeObjectForKey:url];
    for (RDRImageCompletion handler in download.handlers.allValues) {
        handler(image);
    }
}

- (void)cancelLoad:(id<NSObject>)token {
    if (!token) {
        return;
    }
    __block NSURL *unused = nil;
    [_downloads enumerateKeysAndObjectsUsingBlock:^(NSURL *url, RDRImageDownload *download, BOOL *stop) {
        if (download.handlers[(NSUUID *)token]) {
            [download.handlers removeObjectForKey:(NSUUID *)token];
            if (download.handlers.count == 0) {
                [download.task cancel];
                unused = url;
            }
            *stop = YES;
        }
    }];
    if (unused) {
        [_downloads removeObjectForKey:unused];
    }
}

/// Fills `size` with the middle of the picture.
- (UIImage *)thumbnailWithData:(NSData *)data size:(CGSize)size scale:(CGFloat)scale {
    UIImage *full = [UIImage imageWithData:data];
    if (!full || full.size.width <= 0 || full.size.height <= 0) {
        return nil;
    }
    UIGraphicsImageRendererFormat *format = [[UIGraphicsImageRendererFormat alloc] init];
    format.scale = scale;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGFloat ratio = MAX(size.width / full.size.width, size.height / full.size.height);
        CGSize drawn = CGSizeMake(full.size.width * ratio, full.size.height * ratio);
        [full drawInRect:CGRectMake((size.width - drawn.width) / 2, (size.height - drawn.height) / 2, drawn.width, drawn.height)];
    }];
}

@end
