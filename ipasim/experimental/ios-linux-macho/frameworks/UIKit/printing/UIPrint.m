// Printing without a printer. The one that is offered is "PDF": it writes a file in the app's container and says where.
#import "Print_Private.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "ApxSystem_Private.h"
#import "apx.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

NSErrorDomain const UIPrintErrorDomain = @"UIPrintErrorDomain";
static NSString *const kPrinter = @"ipp://localhost/apksim-pdf";
static NSError *errorOf(UIPrintErrorCode code, NSString *text) {
  return [NSError errorWithDomain:UIPrintErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : text}];
}

// A TXT record: strings, each after a byte with its length, most of them KEY=VALUE (RFC 6763).
static NSDictionary<NSString *, NSString *> *facts(NSData *record) {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  const uint8_t *p = record.bytes, *end = p + record.length;
  while (p < end && end - p > *p) {
    NSString *s = [[NSString alloc] initWithBytes:p + 1 length:*p encoding:NSUTF8StringEncoding];
    NSRange is = [s rangeOfString:@"="];
    if (s && is.length && is.location) {
      NSString *key = [s substringToIndex:is.location].lowercaseString;
      if (!all[key]) all[key] = [s substringFromIndex:NSMaxRange(is)];  // the first one counts
    }
    p += 1 + *p;
  }
  return all;
}
@implementation UIPrinterDestination
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super init])) _URL = [url copy];
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:self.URL forKey:@"url"], [c encodeObject:self.displayName forKey:@"name"], [c encodeObject:self.txtRecord forKey:@"txt"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSURL *url = [c decodeObjectOfClass:NSURL.class forKey:@"url"];
  if (!url || !(self = [super init])) return nil;
  _URL = url, _displayName = [c decodeObjectOfClass:NSString.class forKey:@"name"], _txtRecord = [c decodeObjectOfClass:NSData.class forKey:@"txt"];
  return self;
}
@end
@implementation UIPrintServiceExtension
- (NSArray<UIPrinterDestination *> *)printerDestinationsForPrintInfo:(UIPrintInfo *)info { return @[]; }
@end
@implementation UIPrinter {
  NSURL *_URL;
  NSString *_name;
  NSDictionary<NSString *, NSString *> *_facts;
}
+ (UIPrinter *)_apxPrinterOf:(UIPrinterDestination *)d {
  UIPrinter *p = [self printerWithURL:d.URL];
  p->_facts = facts(d.txtRecord), p->_name = d.displayName.length ? [d.displayName copy] : p->_facts[@"ty"];
  return p;
}
+ (UIPrinter *)printerWithURL:(NSURL *)url {
  UIPrinter *p = [self new];
  p->_URL = [url copy];
  return p;
}
- (BOOL)_apxIsOurs { return [_URL.absoluteString isEqual:kPrinter]; }
- (NSURL *)URL { return _URL; }
- (NSString *)displayName { return [self _apxIsOurs] ? @"PDF" : _name ?: _URL.lastPathComponent ?: @""; }
- (NSString *)displayLocation { return _facts[@"note"]; }
- (NSString *)makeAndModel { return [self _apxIsOurs] ? @"A file in the app’s container" : _facts[@"ty"]; }
- (UIPrinterJobTypes)supportedJobTypes { return [self _apxIsOurs] ? UIPrinterJobTypeDocument | UIPrinterJobTypePhoto : UIPrinterJobTypeUnknown; }
- (BOOL)supportsColor { return [self _apxIsOurs] || [_facts[@"color"] isEqualToString:@"T"]; }
- (BOOL)supportsDuplex { return [_facts[@"duplex"] isEqualToString:@"T"]; }
- (void)contactPrinter:(void (^)(BOOL))completionHandler {
  dispatch_async(dispatch_get_main_queue(), ^{ if (completionHandler) completionHandler([self _apxIsOurs]); });
}
@end

@implementation UIPrintInfo
@synthesize duplex = _duplex, jobName = _jobName, orientation = _orientation, outputType = _outputType, printerID = _printerID;
+ (UIPrintInfo *)printInfo { return [self new]; }
- (instancetype)init {
  if ((self = [super init])) _jobName = [ApxAppName() copy];
  return self;
}
+ (UIPrintInfo *)printInfoWithDictionary:(NSDictionary *)d {
  UIPrintInfo *p = [self new];
  p.duplex = [d[@"duplex"] integerValue];
  if (d[@"jobName"]) p.jobName = d[@"jobName"];
  p.orientation = [d[@"orientation"] integerValue];
  p.outputType = [d[@"outputType"] integerValue];
  p.printerID = d[@"printerID"];
  return p;
}
- (NSDictionary *)dictionaryRepresentation {
  NSMutableDictionary *d = [@{@"duplex" : @(_duplex), @"jobName" : _jobName ?: @"", @"orientation" : @(_orientation), @"outputType" : @(_outputType)} mutableCopy];
  d[@"printerID"] = _printerID;
  return d;
}
- (id)copyWithZone:(NSZone *)zone { return [UIPrintInfo printInfoWithDictionary:self.dictionaryRepresentation]; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:self.dictionaryRepresentation forKey:@"info"]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return (id)[UIPrintInfo printInfoWithDictionary:[coder decodeObjectForKey:@"info"]]; }
@end

@implementation UIPrintPaper {
  CGSize _size;
  CGFloat _margin;
  NSString *_name;
}
- (instancetype)_initApx:(CGSize)size margin:(CGFloat)margin name:(NSString *)name {
  if (!(self = [super init])) return nil;
  _size = size;
  _margin = margin;
  _name = name;
  return self;
}
- (NSString *)_apxName { return _name; }
- (UIPrintPaper *)_apxTurned { return [[UIPrintPaper alloc] _initApx:CGSizeMake(_size.height, _size.width) margin:_margin name:_name]; }
- (CGSize)paperSize { return _size; }
- (CGRect)printableRect { return CGRectInset((CGRect){CGPointZero, _size}, _margin, _margin); }
- (CGRect)printRect { return self.printableRect; }
// The smallest that holds the page either way round, or else the largest.
+ (UIPrintPaper *)bestPaperForPageSize:(CGSize)page withPapersFromArray:(NSArray<UIPrintPaper *> *)papers {
  UIPrintPaper *best, *largest;
  CGFloat a = MIN(page.width, page.height), b = MAX(page.width, page.height);
  for (UIPrintPaper *p in papers) {
    CGFloat w = MIN(p.paperSize.width, p.paperSize.height), h = MAX(p.paperSize.width, p.paperSize.height), area = w * h;
    if (!largest || area > largest.paperSize.width * largest.paperSize.height) largest = p;
    if (w + 1 >= a && h + 1 >= b && (!best || area < best.paperSize.width * best.paperSize.height)) best = p;
  }
  return best ?: largest;
}
@end
// The first is the default. The margins, a quarter of an inch, are those of common printers (UNDOCUMENTED).
static NSArray<UIPrintPaper *> *papers(UIPrintInfoOutputType type) {
  BOOL inches = [@[ @"US", @"CA", @"MX", @"PH", @"CL", @"CO" ] containsObject:NSLocale.currentLocale.countryCode ?: @"US"];
  BOOL photo = type == UIPrintInfoOutputPhoto;
  UIPrintPaper *letter = [[UIPrintPaper alloc] _initApx:CGSizeMake(612, 792) margin:18 name:@"US Letter"],
               *a4 = [[UIPrintPaper alloc] _initApx:CGSizeMake(595, 842) margin:18 name:@"A4"],
               *four = [[UIPrintPaper alloc] _initApx:CGSizeMake(288, 432) margin:0 name:@"4 × 6"],
               *a6 = [[UIPrintPaper alloc] _initApx:CGSizeMake(298, 420) margin:0 name:@"A6"];
  NSArray *documents = inches ? @[ letter, a4 ] : @[ a4, letter ], *photos = inches ? @[ four, a6 ] : @[ a6, four ];
  return photo ? [photos arrayByAddingObjectsFromArray:documents] : [documents arrayByAddingObjectsFromArray:photos];
}

NSData *ApxPrintedPages(UIPrintPageRenderer *renderer, UIPrintPaper *paper, NSString *title, NSInteger *pages) {
  [renderer _apxSetPaper:paper];
  *pages = renderer.numberOfPages;
  if (*pages <= 0) return nil;
  NSMutableData *data = [NSMutableData data];
  UIGraphicsBeginPDFContextToData(data, renderer.paperRect, title ? @{(__bridge id)kCGPDFContextTitle : title} : nil);
  [renderer prepareForDrawingPages:NSMakeRange(0, *pages)];
  for (NSInteger i = 0; i < *pages; i++) {
    UIGraphicsBeginPDFPage();
    [renderer drawPageAtIndex:i inRect:renderer.printableRect];
  }
  UIGraphicsEndPDFContext();
  return data;
}
// Pictures, one to a page, as large as they fit; turned with the paper where they are wider than high.
static NSData *printedPictures(NSArray<UIImage *> *images, UIPrintPaper *paper, NSString *title) {
  NSMutableData *data = [NSMutableData data];
  UIGraphicsBeginPDFContextToData(data, (CGRect){CGPointZero, paper.paperSize}, title ? @{(__bridge id)kCGPDFContextTitle : title} : nil);
  for (UIImage *image in images) {
    CGSize s = image.size;
    BOOL turn = (s.width > s.height) != (paper.paperSize.width > paper.paperSize.height) && s.width != s.height;
    UIPrintPaper *p = turn ? [paper _apxTurned] : paper;
    UIGraphicsBeginPDFPageWithInfo((CGRect){CGPointZero, p.paperSize}, nil);
    CGRect r = p.printableRect;
    CGFloat k = MIN(r.size.width / s.width, r.size.height / s.height);
    [image drawInRect:CGRectMake(CGRectGetMidX(r) - s.width * k / 2, CGRectGetMidY(r) - s.height * k / 2, s.width * k, s.height * k)];
  }
  UIGraphicsEndPDFContext();
  return data;
}

// An item is a picture or a PDF document, or its data, or where that is.
static id contentOf(id item) {
  if ([item isKindOfClass:[UIImage class]]) return item;
  NSData *d = [item isKindOfClass:[NSURL class]] ? [NSData dataWithContentsOfURL:item options:NSDataReadingMappedIfSafe error:NULL]
                                                      : [item isKindOfClass:[NSData class]] ? item : nil;  // a document can be larger than the memory
  if (d.length > 4 && !memcmp(d.bytes, "%PDF", 4)) return d;
  return d ? [UIImage imageWithData:d] : nil;
}

// Whether it is one, by how it begins: a share sheet asks for each file that is shared, which may be a long film.
static BOOL prints(id item) {
  NSData *head = [item isKindOfClass:[NSData class]] ? item : nil;
  if ([item isKindOfClass:[NSURL class]] && [item isFileURL]) {
    int f = open([item fileSystemRepresentation], O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    struct stat st;
    char b[4096];
    ssize_t n = f >= 0 && !fstat(f, &st) && S_ISREG(st.st_mode) ? read(f, b, sizeof b) : -1;
    if (f >= 0) close(f);
    if (n > 0) head = [NSData dataWithBytes:b length:(NSUInteger)n];
  } else if (!head) return contentOf(item) != nil;
  if (head.length > 4 && !memcmp(head.bytes, "%PDF", 4)) return YES;
  CGImageSourceRef source = head.length ? CGImageSourceCreateWithData((__bridge CFDataRef)head, NULL) : NULL;
  BOOL picture = source && CGImageSourceGetType(source);
  if (source) CFRelease(source);
  return picture;
}

// ---- The options ----
@interface ApxPrintSheet : UITableViewController
@property (nonatomic) UIPrintInteractionController *printing;
@property (nonatomic) NSArray<UIPrintPaper *> *papers;  // empty where the paper has no say, as with a PDF document
@property (nonatomic) UIPrintPaper *paper;
@property (nonatomic) BOOL landscape;
@property (nonatomic, copy) void (^done)(BOOL print);
@property (nonatomic) BOOL said;
@end
@implementation ApxPrintSheet
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Print Options";
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Print" style:UIBarButtonItemStyleDone target:self action:@selector(print)];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 1 + (self.papers.count > 0) + (self.papers.count && self.printing.showsPaperOrientation); }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return !s ? 1 : s == 1 ? self.papers.count : 2; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return !s ? nil : s == 1 ? @"Paper Size" : @"Orientation"; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  return s ? nil : @"There is no printer. The pages are kept as a PDF in the app’s container.";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)at {
  UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
  if (!at.section) {
    cell.textLabel.text = @"Printer";
    cell.detailTextLabel.text = @"PDF";
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
  }
  BOOL on = at.section == 1 ? self.papers[at.row] == self.paper : at.row == self.landscape;
  cell.textLabel.text = at.section == 1 ? self.papers[at.row]._apxName : at.row ? @"Landscape" : @"Portrait";
  cell.accessoryType = on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)at {
  [t deselectRowAtIndexPath:at animated:YES];
  if (at.section == 1) self.paper = self.papers[at.row];
  else if (at.section == 2) self.landscape = at.row == 1;
  [t reloadData];
}
- (void)end:(BOOL)print {
  if (self.said) return;
  self.said = YES;
  id<UIPrintInteractionControllerDelegate> d = self.printing.delegate;
  if ([d respondsToSelector:@selector(printInteractionControllerWillDismissPrinterOptions:)]) [d printInteractionControllerWillDismissPrinterOptions:self.printing];
  void (^after)(void) = ^{
    if ([d respondsToSelector:@selector(printInteractionControllerDidDismissPrinterOptions:)]) [d printInteractionControllerDidDismissPrinterOptions:self.printing];
    self.done(print);
  };
  UIViewController *shown = self.navigationController;
  if (shown.presentingViewController && !shown.beingDismissed) [shown dismissViewControllerAnimated:YES completion:after];
  else after();
}
- (void)cancel { [self end:NO]; }
- (void)print { [self end:YES]; }
- (void)viewDidDisappear:(BOOL)animated {  // swiped away
  [super viewDidDisappear:animated];
  if (self.navigationController.beingDismissed || !self.navigationController.presentingViewController) [self end:NO];
}
@end

static UIViewController *top(void) {
  UIViewController *vc;
  for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
    if ([s isKindOfClass:[UIWindowScene class]])
      for (UIWindow *w in ((UIWindowScene *)s).windows)
        if (w.isKeyWindow || !vc) vc = w.rootViewController ?: vc;
  if (!vc) vc = UIApplication.sharedApplication.keyWindow.rootViewController;
  while (vc.presentedViewController && !vc.presentedViewController.beingDismissed) vc = vc.presentedViewController;
  return vc;
}

@implementation UIPrintInteractionController {
  UIPrintPaper *_paper;
  __weak ApxPrintSheet *_sheet;
}
@synthesize delegate = _delegate, printingItem = _printingItem, printingItems = _printingItems, printPageRenderer = _printPageRenderer,
            printFormatter = _printFormatter, printInfo = _printInfo, showsNumberOfCopies = _showsNumberOfCopies,
            showsPaperSelectionForLoadedPapers = _showsPaperSelectionForLoadedPapers, showsPaperOrientation = _showsPaperOrientation,
            showsPageRange = _showsPageRange;
+ (UIPrintInteractionController *)sharedPrintController {
  static UIPrintInteractionController *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [self new]; });
  return one;
}
- (instancetype)init {
  if ((self = [super init])) _showsNumberOfCopies = _showsPaperOrientation = YES;
  return self;
}
+ (BOOL)isPrintingAvailable { return YES; }
+ (NSSet<NSString *> *)printableUTIs {
  return [NSSet setWithArray:@[ UTTypePDF.identifier, UTTypeJPEG.identifier, UTTypePNG.identifier, UTTypeGIF.identifier, UTTypeTIFF.identifier, UTTypeHEIC.identifier, UTTypeBMP.identifier ]];
}
+ (BOOL)canPrintData:(NSData *)data { return prints(data); }
+ (BOOL)canPrintURL:(NSURL *)url { return prints(url); }
// One of the four at a time.
- (void)_apxForget {
  _printingItem = nil;
  _printingItems = nil;
  _printPageRenderer = nil;
  _printFormatter = nil;
}
- (void)setPrintingItem:(id)item {
  if (item) [self _apxForget];
  _printingItem = item;
}
- (void)setPrintingItems:(NSArray *)items {
  if (items) [self _apxForget];
  _printingItems = [items copy];
}
- (void)setPrintPageRenderer:(UIPrintPageRenderer *)renderer {
  if (renderer) [self _apxForget];
  _printPageRenderer = renderer;
}
- (void)setPrintFormatter:(UIPrintFormatter *)formatter {
  if (formatter) [self _apxForget];
  _printFormatter = formatter;
}
- (UIPrintPaper *)printPaper { return _paper; }

// What is to be printed, read: a renderer, pictures or documents.
- (id)_apxContent:(NSError **)error {
  if (_printPageRenderer) return _printPageRenderer;
  if (_printFormatter) {
    UIPrintPageRenderer *r = [UIPrintPageRenderer new];
    [r addPrintFormatter:_printFormatter startingAtPageAtIndex:0];
    return r;
  }
  NSArray *items = _printingItem ? @[ _printingItem ] : _printingItems;
  NSMutableArray *found = [NSMutableArray array];
  for (id one in items) {
    id r = contentOf(one);
    if (!r) {
      *error = errorOf(UIPrintUnknownImageFormatError, @"An item is neither a picture nor a PDF document");
      return nil;
    }
    [found addObject:r];
  }
  if (!found.count) *error = errorOf(UIPrintNoContentError, @"There is nothing to print");
  return found.count ? found : nil;
}
// Library/.apksim/printed/<the job's name>.pdf, not over one that is there.
static NSString *place(NSString *job) {
  NSString *folder = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/.apksim/printed"];
  [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  job = [[job componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\n"]] componentsJoinedByString:@"-"];
  if (job.length > 80) job = [job substringToIndex:80];
  if (!job.length || [job hasPrefix:@"."]) job = [@"Document" stringByAppendingString:job];
  NSString *path = [folder stringByAppendingPathComponent:[job stringByAppendingString:@".pdf"]];
  for (int i = 2; [NSFileManager.defaultManager fileExistsAtPath:path]; i++)
    path = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %d.pdf", job, i]];
  return path;
}
// Piece by piece, without those that are empty: a mapped file is not in memory as a whole, and one with holes takes no more room here.
static BOOL writeDocument(NSData *data, NSString *path) {
  int f = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
  if (f < 0) return NO;
  const char *from = data.bytes;
  size_t n = data.length, piece = 1 << 20;
  BOOL ok = YES;
  for (size_t at = 0; ok && at < n; at += piece) {
    size_t k = MIN(piece, n - at);
    if (!from[at] && !memcmp(from + at, from + at + 1, k - 1)) continue;
    for (size_t done = 0; ok && done < k;) {
      ssize_t w = pwrite(f, from + at + done, k - done, (off_t)(at + done));
      if (w > 0) done += (size_t)w;
      else ok = w < 0 && errno == EINTR;
    }
  }
  ok = ok && !ftruncate(f, (off_t)n);
  if (close(f)) ok = NO;
  if (!ok) unlink(path.fileSystemRepresentation);
  return ok;
}
- (void)_apxPrint:(id)content paper:(UIPrintPaper *)paper completion:(UIPrintInteractionCompletionHandler)completion {
  apx_gap("UIKit printing: there is no printer, what is printed becomes a PDF in the app's container");
  _paper = paper;
  id<UIPrintInteractionControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(printInteractionControllerWillStartJob:)]) [d printInteractionControllerWillStartJob:self];
  NSString *job = _printInfo.jobName ?: ApxAppName();
  NSMutableArray<NSData *> *files = [NSMutableArray array];
  NSMutableArray<NSNumber *> *counts = [NSMutableArray array];  // pages; 0: a document of the app's
  if ([content isKindOfClass:[UIPrintPageRenderer class]]) {
    NSInteger pages = 0;
    NSData *made = ApxPrintedPages(content, paper, job, &pages);
    if (made) [files addObject:made], [counts addObject:@(pages)];
  } else {
    // In their order: pictures that follow each other in one file, and each document as it is.
    NSMutableArray<UIImage *> *images = [NSMutableArray array];
    void (^pictures)(void) = ^{
      if (!images.count) return;
      [files addObject:printedPictures(images, paper, job)];
      [counts addObject:@(images.count)];
      [images removeAllObjects];
    };
    for (id one in content) {
      if ([one isKindOfClass:[UIImage class]]) {
        [images addObject:one];
        continue;
      }
      pictures();
      [files addObject:one];
      [counts addObject:@0];
    }
    pictures();
  }
  NSError *error = files.count ? nil : errorOf(UIPrintNoContentError, @"There are no pages to print");
  for (NSUInteger i = 0; i < files.count; i++) {
    NSString *path = place(job);
    if (!writeDocument(files[i], path)) {
      error = errorOf(UIPrintJobFailedError, @"The PDF could not be written");
      break;
    }
    NSMutableArray *what = [NSMutableArray array];
    NSInteger pages = counts[i].integerValue;
    if (pages) [what addObject:[NSString stringWithFormat:@"%ld %@", pages, pages == 1 ? @"page" : @"pages"]];
    if (files.count > 1) [what addObject:[NSString stringWithFormat:@"file %lu of %lu", i + 1, files.count]];
    apx_log([NSString stringWithFormat:@"printed \"%@\"%@ to %@", job, what.count ? [NSString stringWithFormat:@" (%@)", [what componentsJoinedByString:@", "]] : @"", path].UTF8String);
  }
  if ([d respondsToSelector:@selector(printInteractionControllerDidFinishJob:)]) [d printInteractionControllerDidFinishJob:self];
  if (completion) completion(self, !error, error);
  [self _apxForget];  // released when it has ended
  _printInfo = nil;
}
// The papers to choose from, the one that is asked for first.
- (UIPrintPaper *)_apxPaperOf:(NSArray<UIPrintPaper *> *)all {
  if ([_delegate respondsToSelector:@selector(printInteractionController:choosePaper:)]) {
    UIPrintPaper *p = [_delegate printInteractionController:self choosePaper:all];
    if (p) return p;
  }
  return all.firstObject;
}
- (BOOL)presentAnimated:(BOOL)animated completionHandler:(UIPrintInteractionCompletionHandler)completion {
  if (_sheet) return NO;
  NSError *error;
  id content = [self _apxContent:&error];
  if (!content) {
    if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(self, NO, error); });
    return NO;
  }
  ApxPrintSheet *sheet = [[ApxPrintSheet alloc] initWithStyle:UITableViewStyleInsetGrouped];
  BOOL laid = [content isKindOfClass:[UIPrintPageRenderer class]] || [content indexOfObjectPassingTest:^BOOL(id o, NSUInteger i, BOOL *s) { return [o isKindOfClass:[UIImage class]]; }] != NSNotFound;
  NSArray *all = papers(_printInfo.outputType);
  sheet.printing = self;
  sheet.papers = laid ? all : @[];
  sheet.paper = [self _apxPaperOf:all];
  sheet.landscape = _printInfo.orientation == UIPrintInfoOrientationLandscape;
  if (laid && ![all containsObject:sheet.paper]) sheet.papers = [@[ sheet.paper ] arrayByAddingObjectsFromArray:all];
  __weak ApxPrintSheet *weak = sheet;
  sheet.done = ^(BOOL print) {
    if (!print) {
      if (completion) completion(self, NO, nil);
      return;
    }
    [self _apxPrint:content paper:weak.landscape ? [weak.paper _apxTurned] : weak.paper completion:completion];
  };
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:sheet];
  id<UIPrintInteractionControllerDelegate> d = _delegate;
  UIViewController *parent = [d respondsToSelector:@selector(printInteractionControllerParentViewController:)] ? [d printInteractionControllerParentViewController:self] : nil;
  if ([d respondsToSelector:@selector(printInteractionControllerWillPresentPrinterOptions:)]) [d printInteractionControllerWillPresentPrinterOptions:self];
  _sheet = sheet;
  [parent ?: top() presentViewController:nav animated:animated completion:^{
    if ([d respondsToSelector:@selector(printInteractionControllerDidPresentPrinterOptions:)]) [d printInteractionControllerDidPresentPrinterOptions:self];
  }];
  return YES;
}
- (BOOL)presentFromBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated completionHandler:(UIPrintInteractionCompletionHandler)completion {
  return [self presentAnimated:animated completionHandler:completion];
}
- (BOOL)presentFromRect:(CGRect)rect inView:(UIView *)view animated:(BOOL)animated completionHandler:(UIPrintInteractionCompletionHandler)completion {
  return [self presentAnimated:animated completionHandler:completion];
}
- (void)dismissAnimated:(BOOL)animated { [_sheet cancel]; }
- (BOOL)printToPrinter:(UIPrinter *)printer completionHandler:(UIPrintInteractionCompletionHandler)completion {
  NSError *error;
  id content = [self _apxContent:&error];
  if (content && ![printer _apxIsOurs]) error = errorOf(UIPrintJobFailedError, @"The printer could not be reached");
  if (error) {
    if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(self, NO, error); });
    return NO;
  }
  UIPrintPaper *paper = [self _apxPaperOf:papers(_printInfo.outputType)];
  if (_printInfo.orientation == UIPrintInfoOrientationLandscape) paper = [paper _apxTurned];
  dispatch_async(dispatch_get_main_queue(), ^{ [self _apxPrint:content paper:paper completion:completion]; });
  return YES;
}
@end

// ---- Choosing a printer ----
@implementation UIPrinterPickerController {
  UIPrinter *_selected;
  BOOL _shown;
}
@synthesize delegate = _delegate;
+ (UIPrinterPickerController *)printerPickerControllerWithInitiallySelectedPrinter:(UIPrinter *)printer {
  UIPrinterPickerController *p = [self new];
  p->_selected = printer;
  return p;
}
- (UIPrinter *)selectedPrinter { return _selected; }
- (BOOL)presentAnimated:(BOOL)animated completionHandler:(UIPrinterPickerCompletionHandler)completion {
  if (_shown) return NO;
  _shown = YES;
  UIPrinter *ours = [UIPrinter printerWithURL:[NSURL URLWithString:kPrinter]];
  id<UIPrinterPickerControllerDelegate> d = _delegate;
  NSMutableArray<UIPrinter *> *offered = [NSMutableArray arrayWithObject:ours];
  UIPrintServiceExtension *service = ApxExtensionPrincipal(@"printers", ^(Class c) { return [c isSubclassOfClass:UIPrintServiceExtension.class]; });
  for (UIPrinterDestination *t in [service printerDestinationsForPrintInfo:UIPrintInteractionController.sharedPrintController.printInfo ?: UIPrintInfo.printInfo])
    if ([t isKindOfClass:UIPrinterDestination.class] && t.URL) [offered addObject:[UIPrinter _apxPrinterOf:t]];
  if ([d respondsToSelector:@selector(printerPickerController:shouldShowPrinter:)])
    for (UIPrinter *p in [offered copy]) if (![d printerPickerController:self shouldShowPrinter:p]) [offered removeObjectIdenticalTo:p];
  UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Printer" message:offered.count ? nil : @"No printers found." preferredStyle:UIAlertControllerStyleActionSheet];
  void (^end)(UIPrinter *) = ^(UIPrinter *chosen) {
    self->_shown = NO;
    if (chosen) {
      self->_selected = chosen;
      if ([d respondsToSelector:@selector(printerPickerControllerDidSelectPrinter:)]) [d printerPickerControllerDidSelectPrinter:self];
    }
    if ([d respondsToSelector:@selector(printerPickerControllerDidDismiss:)]) [d printerPickerControllerDidDismiss:self];
    if (completion) completion(self, chosen != nil, nil);
  };
  for (UIPrinter *p in offered) [sheet addAction:[UIAlertAction actionWithTitle:p.displayName style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { end(p); }]];
  [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) { end(nil); }]];
  UIViewController *parent = [d respondsToSelector:@selector(printerPickerControllerParentViewController:)] ? [d printerPickerControllerParentViewController:self] : nil;
  if ([d respondsToSelector:@selector(printerPickerControllerWillPresent:)]) [d printerPickerControllerWillPresent:self];
  [parent ?: top() presentViewController:sheet animated:animated completion:^{
    if ([d respondsToSelector:@selector(printerPickerControllerDidPresent:)]) [d printerPickerControllerDidPresent:self];
  }];
  return YES;
}
- (BOOL)presentFromBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated completionHandler:(UIPrinterPickerCompletionHandler)completion {
  return [self presentAnimated:animated completionHandler:completion];
}
- (BOOL)presentFromRect:(CGRect)rect inView:(UIView *)view animated:(BOOL)animated completionHandler:(UIPrinterPickerCompletionHandler)completion {
  return [self presentAnimated:animated completionHandler:completion];
}
- (void)dismissAnimated:(BOOL)animated {
  UIViewController *t = top();
  if (_shown && [t isKindOfClass:[UIAlertController class]]) [t dismissViewControllerAnimated:animated completion:nil];
  _shown = NO;
}
@end
