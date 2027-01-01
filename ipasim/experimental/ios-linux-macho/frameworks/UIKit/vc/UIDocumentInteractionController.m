// What an app does with a file through the system: its options are the sheet of UIActivityViewController, its preview the
// picture or the text of the file. There is no other app to open it in.
#import "VC_Private.h"
UIWindow *ApxMainWindow(void);

@interface ApxFilePreview : UIViewController
@property(nonatomic, strong) UIDocumentInteractionController *of;
@end

@implementation UIDocumentInteractionController {
  NSString *_name;
  __weak UIViewController *_sheet, *_preview;
}
+ (UIDocumentInteractionController *)interactionControllerWithURL:(NSURL *)url {
  if (!url.isFileURL) [NSException raise:NSInvalidArgumentException format:@"UIDocumentInteractionController: invalid scheme %@.  Only the file scheme is supported.", url.scheme];
  UIDocumentInteractionController *c = [self new];
  c.URL = url;
  return c;
}
- (NSString *)name { return _name ?: _URL.lastPathComponent; }
- (void)setName:(NSString *)name { _name = [name copy]; }
- (NSString *)UTI {
  if (_UTI) return _UTI;
  NSString *type = nil;
  [_URL getResourceValue:&type forKey:NSURLTypeIdentifierKey error:NULL];
  return type;
}
- (NSArray<UIImage *> *)icons {
  UIImage *doc = [UIImage systemImageNamed:@"doc"];
  return doc ? @[ doc ] : @[];
}
- (NSArray *)gestureRecognizers {
  UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTap)];
  UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPress:)];
  return @[ tap, press ];
}
- (void)_apxTap { [self presentPreviewAnimated:YES]; }
- (void)_apxPress:(UILongPressGestureRecognizer *)press {
  if (press.state == UIGestureRecognizerStateBegan) [self presentOptionsMenuFromRect:press.view.bounds inView:press.view animated:YES];
}

- (BOOL)_apxOptionsFrom:(UIViewController *)from at:(void (^)(UIPopoverPresentationController *))place animated:(BOOL)animated {
  if (!_URL || !from) return NO;
  while (from.presentedViewController) from = from.presentedViewController;
  id<UIDocumentInteractionControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(documentInteractionControllerWillPresentOptionsMenu:)]) [d documentInteractionControllerWillPresentOptionsMenu:self];
  UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[ _URL ] applicationActivities:nil];
  sheet.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *error) {
    if ([d respondsToSelector:@selector(documentInteractionControllerDidDismissOptionsMenu:)]) [d documentInteractionControllerDidDismissOptionsMenu:self];
  };
  place(sheet.popoverPresentationController);
  _sheet = sheet;
  [from presentViewController:sheet animated:animated completion:nil];
  return YES;
}
- (BOOL)presentOptionsMenuFromRect:(CGRect)rect inView:(UIView *)view animated:(BOOL)animated {
  return [self _apxOptionsFrom:view.window.rootViewController at:^(UIPopoverPresentationController *p) {
    p.sourceView = view;
    p.sourceRect = rect;
  } animated:animated];
}
- (BOOL)presentOptionsMenuFromBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
  return [self _apxOptionsFrom:ApxMainWindow().rootViewController at:^(UIPopoverPresentationController *p) { p.barButtonItem = item; } animated:animated];
}
- (BOOL)presentOpenInMenuFromRect:(CGRect)rect inView:(UIView *)view animated:(BOOL)animated { return NO; }
- (BOOL)presentOpenInMenuFromBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated { return NO; }
- (void)dismissMenuAnimated:(BOOL)animated { [_sheet dismissViewControllerAnimated:animated completion:nil]; }

- (BOOL)presentPreviewAnimated:(BOOL)animated {
  id<UIDocumentInteractionControllerDelegate> d = _delegate;
  if (![d respondsToSelector:@selector(documentInteractionControllerViewControllerForPreview:)]) return NO;
  UIViewController *from = [d documentInteractionControllerViewControllerForPreview:self];
  if (!from || ![NSFileManager.defaultManager isReadableFileAtPath:_URL.path ?: @""]) return NO;
  if ([d respondsToSelector:@selector(documentInteractionControllerWillBeginPreview:)]) [d documentInteractionControllerWillBeginPreview:self];
  ApxFilePreview *preview = [ApxFilePreview new];
  preview.of = self;
  _preview = preview;
  if ([from isKindOfClass:[UINavigationController class]]) {
    [(UINavigationController *)from pushViewController:preview animated:animated];
  } else {
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:preview];
    n.modalPresentationStyle = UIModalPresentationFullScreen;
    [from presentViewController:n animated:animated completion:nil];
  }
  return YES;
}
- (void)dismissPreviewAnimated:(BOOL)animated {
  UINavigationController *n = _preview.navigationController;
  if (n.viewControllers.firstObject == _preview) [n dismissViewControllerAnimated:animated completion:nil];
  else [n popViewControllerAnimated:animated];
}
@end

// ---- The pages of a PDF below one another ----
// Only the pages on the screen have a view, as a file may have thousands.
static CGSize page_size(CGPDFPageRef page) {
  CGSize s = CGPDFPageGetBoxRect(page, kCGPDFCropBox).size;
  return CGPDFPageGetRotationAngle(page) % 180 ? CGSizeMake(s.height, s.width) : s;
}
@interface ApxPDFSheet : UIView {
 @public
  CGPDFPageRef page;  // the document's
}
@end
@implementation ApxPDFSheet
- (void)drawRect:(CGRect)dirty {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGSize s = page_size(page);
  CGContextTranslateCTM(c, 0, self.bounds.size.height);
  CGContextScaleCTM(c, self.bounds.size.width / s.width, -self.bounds.size.height / s.height);
  CGContextConcatCTM(c, CGPDFPageGetDrawingTransform(page, kCGPDFCropBox, (CGRect){CGPointZero, s}, 0, true));
  CGContextDrawPDFPage(c, page);
}
@end

@interface ApxPDFSheets : UIScrollView <UIScrollViewDelegate>
@end
@implementation ApxPDFSheets {
  CGPDFDocumentRef _document;
  UIView *_all;
  NSMutableArray<NSValue *> *_frames;
  NSMutableDictionary<NSNumber *, ApxPDFSheet *> *_shown;
  CGFloat _width;  // the pages are laid out for
}
- (instancetype)initWithDocument:(CGPDFDocumentRef)document {
  self = [super initWithFrame:CGRectZero];
  _document = CGPDFDocumentRetain(document);
  _all = [UIView new];
  _frames = [NSMutableArray array];
  _shown = [NSMutableDictionary dictionary];
  [self addSubview:_all];
  self.backgroundColor = UIColor.secondarySystemBackgroundColor;
  self.alwaysBounceVertical = YES;
  self.maximumZoomScale = 4;
  self.delegate = self;
  return self;
}
- (void)dealloc { CGPDFDocumentRelease(_document); }
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat width = self.bounds.size.width;
  if (width != _width && width > 0) {
    _width = width;
    self.zoomScale = 1;
    [_shown.allValues makeObjectsPerformSelector:@selector(removeFromSuperview)];
    [_shown removeAllObjects];
    [_frames removeAllObjects];
    CGFloat y = 0;
    for (size_t n = 1; n <= CGPDFDocumentGetNumberOfPages(_document); n++) {
      CGPDFPageRef page = CGPDFDocumentGetPage(_document, n);
      CGSize s = page ? page_size(page) : CGSizeZero;
      CGFloat height = s.width > 0 && s.height > 0 ? round(width * s.height / s.width) : 0;
      [_frames addObject:[NSValue valueWithCGRect:CGRectMake(0, y, width, height)]];
      if (height > 0) y += height + 8;
    }
    _all.frame = CGRectMake(0, 0, width, MAX(y - 8, 0));
    self.contentSize = _all.frame.size;
  }
  CGRect seen = [self convertRect:self.bounds toView:_all];
  for (NSUInteger i = 0; i < _frames.count; i++) {
    CGRect frame = _frames[i].CGRectValue;
    ApxPDFSheet *sheet = _shown[@(i)];
    if (frame.size.height > 0 && CGRectIntersectsRect(seen, frame)) {
      if (sheet) continue;
      sheet = [[ApxPDFSheet alloc] initWithFrame:frame];
      sheet->page = CGPDFDocumentGetPage(_document, i + 1);
      sheet.backgroundColor = UIColor.whiteColor;
      sheet.isAccessibilityElement = YES;
      sheet.accessibilityLabel = [NSString stringWithFormat:@"Page %zu of %zu", (size_t)i + 1, (size_t)_frames.count];
      [self _apxSharpen:sheet];
      [_all addSubview:sheet];
      _shown[@(i)] = sheet;
    } else if (sheet) {
      [sheet removeFromSuperview];
      [_shown removeObjectForKey:@(i)];
    }
  }
}
- (void)_apxSharpen:(ApxPDFSheet *)sheet {
  CGFloat scale = UIScreen.mainScreen.scale * MAX(1, MIN(self.zoomScale, 3));
  if (sheet.contentScaleFactor == scale) return;
  sheet.contentScaleFactor = scale;
  [sheet setNeedsDisplay];
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return _all; }
- (void)scrollViewDidEndZooming:(UIScrollView *)scrollView withView:(UIView *)view atScale:(CGFloat)scale {
  for (ApxPDFSheet *sheet in _shown.allValues) [self _apxSharpen:sheet];
}
@end

// The picture, the pages or the text in a file, for QuickLook as well.
UIView *ApxFilePreviewView(NSURL *url, NSString *name) {
  NSData *head = url ? [[NSFileHandle fileHandleForReadingFromURL:url error:NULL] readDataOfLength:5] : nil;
  if (head.length == 5 && !memcmp(head.bytes, "%PDF-", 5)) {
    CGPDFDocumentRef document = CGPDFDocumentCreateWithURL((__bridge CFURLRef)url);
    UIView *shown = document && CGPDFDocumentIsUnlocked(document) ? [[ApxPDFSheets alloc] initWithDocument:document] : nil;
    CGPDFDocumentRelease(document);
    if (shown) return shown;
  }
  UIImage *image = [UIImage imageWithContentsOfFile:url.path];
  if (image) {
    UIImageView *shown = [[UIImageView alloc] initWithImage:image];
    shown.contentMode = UIViewContentModeScaleAspectFit;
    return shown;
  }
  NSString *text = url ? [NSString stringWithContentsOfFile:url.path usedEncoding:NULL error:NULL] : nil;
  if (!text) apx_gap("a preview of anything but pictures, PDF and text, and of a PDF with a password");
  UITextView *shown = [[UITextView alloc] initWithFrame:CGRectZero];
  shown.editable = NO;
  shown.font = [UIFont systemFontOfSize:14];
  shown.text = text ?: name;
  return shown;
}

@implementation ApxFilePreview
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = _of.name;
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  if (self.navigationController.viewControllers.firstObject == self)
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_apxDone)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(_apxShare)];
  UIView *shown = ApxFilePreviewView(_of.URL, _of.name);
  shown.frame = self.view.bounds;
  shown.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:shown];
}
- (void)_apxDone { [_of dismissPreviewAnimated:YES]; }
- (void)_apxShare { [_of presentOptionsMenuFromBarButtonItem:self.navigationItem.rightBarButtonItem animated:YES]; }
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (!self.movingFromParentViewController && !self.navigationController.beingDismissed) return;
  id<UIDocumentInteractionControllerDelegate> d = _of.delegate;
  if ([d respondsToSelector:@selector(documentInteractionControllerDidEndPreview:)]) [d documentInteractionControllerDidEndPreview:_of];
}
@end
