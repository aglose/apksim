// Preview extensions: PlugIns/*.appex of the app that name the type of a file. As with UserNotifications/UNContentExtension.m an extension has no process of its
// own: its code is loaded into the app.
#import <QuickLook/QuickLook.h>
#import "ApxSystem_Private.h"
#include "UIKitCore_Private.h"
#include "QLExtension.h"
#include <dlfcn.h>

@interface QLFilePreviewRequest ()
@property (nonatomic, readwrite) NSURL *fileURL;
@end
@implementation QLFilePreviewRequest
@end
@interface QLPreviewReply ()
- (UIView *)_apxView:(NSString *)name error:(NSError **)error;
@end
@implementation QLPreviewReplyAttachment
- (instancetype)initWithData:(NSData *)data contentType:(UTType *)contentType {
  if ((self = [super init])) _data = [data copy], _contentType = contentType;
  return self;
}
@end
@implementation QLPreviewProvider
@end
@implementation QLPreviewSceneOptions
@end
@implementation QLPreviewSceneActivationConfiguration
- (instancetype)initWithItemsAtURLs:(NSArray<NSURL *> *)urls options:(QLPreviewSceneOptions *)options {
  NSUserActivity *activity = [[NSUserActivity alloc] initWithActivityType:@"com.apple.quicklook.preview"];  // UNDOCUMENTED: its type and content
  activity.userInfo = @{@"urls" : [urls valueForKey:@"absoluteString"] ?: @[], @"index" : @(options.initialPreviewIndex)};
  return [super initWithUserActivity:activity];
}
@end

// Exactly one of these makes what is shown.
@implementation QLPreviewReply {
  NSURL *_file;
  UTType *_type;
  CGSize _size;
  BOOL (^_draw)(CGContextRef, QLPreviewReply *, NSError **);
  NSData *(^_data)(QLPreviewReply *, NSError **);
  PDFDocument *(^_document)(QLPreviewReply *, NSError **);
}
- (instancetype)init {
  if ((self = [super init])) _stringEncoding = NSUTF8StringEncoding, _attachments = @{}, _title = @"";
  return self;
}
- (instancetype)initWithContextSize:(CGSize)size isBitmap:(BOOL)bitmap drawingBlock:(BOOL (^)(CGContextRef, QLPreviewReply *, NSError **))draw {
  if ((self = [self init])) _size = size, _draw = [draw copy];  // drawn as a picture in either case
  return self;
}
- (instancetype)initWithFileURL:(NSURL *)url {
  if ((self = [self init])) _file = [url copy];
  return self;
}
- (instancetype)initWithDataOfContentType:(UTType *)type contentSize:(CGSize)size dataCreationBlock:(NSData *(^)(QLPreviewReply *, NSError **))make {
  if ((self = [self init])) _type = type, _size = size, _data = [make copy];
  return self;
}
- (instancetype)initForPDFWithPageSize:(CGSize)size documentCreationBlock:(PDFDocument *(^)(QLPreviewReply *, NSError **))make {
  if ((self = [self init])) _size = size, _document = [make copy];
  return self;
}
// A page of HTML names an attachment as cid:NAME.
- (UIView *)_apxPage:(NSData *)data {
  NSMutableString *html = [[NSMutableString alloc] initWithData:data encoding:_stringEncoding ?: NSUTF8StringEncoding];
  if (!html) return nil;
  // The longest names first: cid:img10 is not cid:img1 and a 0.
  for (NSString *name in [_attachments.allKeys sortedArrayUsingComparator:^(NSString *a, NSString *b) { return [@(b.length) compare:@(a.length)]; }]) {
    QLPreviewReplyAttachment *a = _attachments[name];
    NSString *url = [NSString stringWithFormat:@"data:%@;base64,%@", a.contentType.preferredMIMEType ?: @"application/octet-stream",
                                               [a.data base64EncodedStringWithOptions:0]];
    [html replaceOccurrencesOfString:[@"cid:" stringByAppendingString:name] withString:url options:NSLiteralSearch range:NSMakeRange(0, html.length)];
  }
  WKWebView *view = ApxBrowserView(CGRectZero, YES);
  [(id)view performSelector:@selector(loadHTMLString:baseURL:) withObject:html withObject:nil];
  return (UIView *)view;
}
- (UIView *)_apxView:(NSString *)name error:(NSError **)error {
  NSURL *file = _file;
  NSData *data;
  NSString *ending = @"txt";
  if (_draw) {
    if (!(_size.width >= 1 && _size.height >= 1 && _size.width <= 16384 && _size.height <= 16384)) return nil;
    CGFloat most = MAX(_size.width, _size.height);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    if (most * format.scale > 4096) format.scale = MAX(4096 / most, .25);  // a picture larger than any screen is of no use
    __block BOOL ok = NO;
    __block NSError *failure;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:_size format:format] imageWithActions:^(UIGraphicsImageRendererContext *c) {
      NSError *e;
      ok = self->_draw(c.CGContext, self, &e);
      failure = e;
    }];
    if (!ok) {
      if (error) *error = failure;
      return nil;
    }
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
    view.contentMode = UIViewContentModeScaleAspectFit;
    return view;
  }
  if (_data) {
    data = _data(self, error);
    if (!data) return nil;
    if ([_type conformsToType:UTTypeHTML]) return [self _apxPage:data];
    ending = _type.preferredFilenameExtension ?: @"txt";
    if ([_type conformsToType:UTTypeText] && _stringEncoding && _stringEncoding != NSUTF8StringEncoding)
      data = [[[NSString alloc] initWithData:data encoding:_stringEncoding] dataUsingEncoding:NSUTF8StringEncoding] ?: data;
  } else if (_document) {
    data = [(id)_document(self, error) performSelector:@selector(dataRepresentation)];
    if (!data) return nil;
    ending = @"pdf";
  }
  if (data) {
    file = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", [NSUUID UUID].UUIDString, ending]];
    if (![data writeToURL:file options:0 error:error]) return nil;
  }
  UIView *view = ApxFilePreviewView(file, name);
  if (data) [[NSFileManager defaultManager] removeItemAtURL:file error:NULL];  // it has been read
  return view;
}
@end

// ---- Finding an extension ----
static id kind(Class class, id value) { return [value isKindOfClass:class] ? value : nil; }
static NSDictionary *about(NSBundle *bundle) { return kind([NSDictionary class], bundle.infoDictionary[@"NSExtension"]); }
static NSArray<NSBundle *> *extensions(void) {
  static NSArray<NSBundle *> *found;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray *all = [NSMutableArray array];
    NSString *folder = [[NSBundle mainBundle].bundlePath stringByAppendingPathComponent:@"PlugIns"];
    NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL];
    for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)]) {
      if (![name.pathExtension isEqual:@"appex"]) continue;
      NSBundle *bundle = [NSBundle bundleWithPath:[folder stringByAppendingPathComponent:name]];
      if ([about(bundle)[@"NSExtensionPointIdentifier"] isEqual:@"com.apple.quicklook.preview"]) [all addObject:bundle];
    }
    found = all;
  });
  return found;
}
NSBundle *ApxQLExtensionFor(NSURL *url) {
  if (!url.isFileURL || !url.pathExtension.length) return nil;
  UTType *type = [UTType typeWithFilenameExtension:url.pathExtension];
  for (NSBundle *bundle in extensions()) {
    NSDictionary *attributes = kind([NSDictionary class], about(bundle)[@"NSExtensionAttributes"]);
    for (NSString *one in kind([NSArray class], attributes[@"QLSupportedContentTypes"]))
      if (kind([NSString class], one) && [type.identifier isEqual:one]) return bundle;  // only the types themselves count, not those that they conform to
  }
  return nil;
}
void ApxQLExtensionShow(NSBundle *bundle, NSURL *url, void (^done)(UIViewController *controller, UIView *view, NSString *title, NSError *error)) {
  NSString *program = kind([NSString class], bundle.infoDictionary[@"CFBundleExecutable"]);
  if (program.length && !dlopen([bundle.bundlePath stringByAppendingPathComponent:program].fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL)) {
    apx_gap([NSString stringWithFormat:@"QuickLook: the preview extension %@ does not load", bundle.bundlePath.lastPathComponent].UTF8String);
    return done(nil, nil, nil, [NSError errorWithDomain:NSCocoaErrorDomain code:NSExecutableNotLoadableError userInfo:nil]);
  }
  NSString *board = kind([NSString class], about(bundle)[@"NSExtensionMainStoryboard"]), *principal = kind([NSString class], about(bundle)[@"NSExtensionPrincipalClass"]);
  id object = board.length ? [[UIStoryboard storyboardWithName:board bundle:bundle] instantiateInitialViewController] : [[NSClassFromString(principal ?: @"") alloc] init];
  UIViewController *controller = kind([UIViewController class], object);
  if (controller) [controller _apxSetExtensionContext:[NSExtensionContext new]];
  if ([object respondsToSelector:@selector(providePreviewForFileRequest:completionHandler:)]) {
    QLFilePreviewRequest *request = [QLFilePreviewRequest new];
    request.fileURL = url;
    [(id<QLPreviewingController>)object providePreviewForFileRequest:request completionHandler:^(QLPreviewReply *reply, NSError *error) {
      ApxOnMain(^{
        NSError *failure = error;
        UIView *view = [reply _apxView:url.lastPathComponent error:&failure];
        done(nil, view, reply.title.length ? reply.title : nil, view ? nil : failure);
        (void)object;  // it lives until it has answered
      });
    }];
  } else if (controller && [object respondsToSelector:@selector(preparePreviewOfFileAtURL:completionHandler:)]) {
    [controller loadViewIfNeeded];
    [(id<QLPreviewingController>)object preparePreviewOfFileAtURL:url completionHandler:^(NSError *error) {
      ApxOnMain(^{ done(error ? nil : controller, error ? nil : controller.view, nil, error); });
    }];
  } else {
    apx_gap([NSString stringWithFormat:@"QuickLook: the preview extension %@ has nothing that gives a preview of a file", bundle.bundlePath.lastPathComponent].UTF8String);
    done(nil, nil, nil, nil);
  }
}
