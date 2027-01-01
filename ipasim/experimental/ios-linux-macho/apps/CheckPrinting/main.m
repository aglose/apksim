// Ledger: a small app that prints as apps do: a text, a page in HTML, its own page renderer with a header and a footer, a picture and
// what is on its screen. check.py reads the PDF.
#import <UIKit/UIKit.h>
#include <dlfcn.h>

@interface InvoiceRenderer : UIPrintPageRenderer
@property(nonatomic, copy) NSString *number;
@end

@implementation InvoiceRenderer
- (void)drawHeaderForPageAtIndex:(NSInteger)page inRect:(CGRect)rect {
  [[UIColor colorWithRed:0.1 green:0.35 blue:0.6 alpha:1] setFill];
  UIRectFill(CGRectInset(rect, 0, 8));
  [[NSString stringWithFormat:@"Invoice %@", _number] drawAtPoint:CGPointMake(rect.origin.x + 12, rect.origin.y + 16)
                                                   withAttributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:20], NSForegroundColorAttributeName : UIColor.whiteColor}];
}

- (void)drawFooterForPageAtIndex:(NSInteger)page inRect:(CGRect)rect {
  NSString *text = [NSString stringWithFormat:@"Page %ld of %ld", (long)page + 1, (long)self.numberOfPages];
  NSDictionary *look = @{NSFontAttributeName : [UIFont systemFontOfSize:11]};
  CGSize size = [text sizeWithAttributes:look];
  [text drawAtPoint:CGPointMake(CGRectGetMaxX(rect) - size.width, CGRectGetMidY(rect)) withAttributes:look];
}
@end

@interface Ledger : UIViewController <UIPrintInteractionControllerDelegate>
@end

@implementation Ledger {
  UIStackView *_stack;
  UILabel *_result;
  NSMutableArray<NSString *> *_calls;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Ledger";
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _calls = [NSMutableArray new];
  _stack = [UIStackView new];
  _stack.axis = UILayoutConstraintAxisVertical;
  _stack.spacing = 0;
  _stack.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:_stack];
  NSDictionary *rows = @{@"Text" : @"text", @"Letter" : @"letter", @"Invoice" : @"invoice", @"Picture" : @"picture", @"Screen" : @"screen", @"PDF file" : @"file", @"Nothing" : @"nothing", @"Choose printer" : @"choose", @"Share" : @"share", @"Share file" : @"shareFile", @"Album" : @"album", @"Open" : @"openLater", @"Make a PDF" : @"make"};
  for (NSString *title in @[ @"Text", @"Letter", @"Invoice", @"Picture", @"Screen", @"PDF file", @"Nothing", @"Choose printer", @"Share", @"Share file", @"Album", @"Open", @"Make a PDF" ]) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button addTarget:self action:NSSelectorFromString(rows[title]) forControlEvents:UIControlEventTouchUpInside];
    [_stack addArrangedSubview:button];
  }
  _result = [UILabel new];
  _result.numberOfLines = 0;
  _result.textAlignment = NSTextAlignmentCenter;
  _result.text = UIPrintInteractionController.isPrintingAvailable ? @"Ready" : @"No printing";
  [_stack addArrangedSubview:_result];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [_stack.topAnchor constraintEqualToAnchor:safe.topAnchor], [_stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
    [_stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16]
  ]];
}

static NSString *lines(int count) {
  NSMutableArray *all = [NSMutableArray new];
  for (int i = 1; i <= count; i++) [all addObject:[NSString stringWithFormat:@"%d. Received with thanks for goods of the harbour store", i]];
  return [all componentsJoinedByString:@"\n"];
}

- (UIPrintInteractionController *)job:(NSString *)name {
  UIPrintInteractionController *print = UIPrintInteractionController.sharedPrintController;
  UIPrintInfo *info = [UIPrintInfo printInfo];
  info.jobName = name;
  info.outputType = UIPrintInfoOutputGeneral;
  print.printInfo = info;
  print.delegate = self;
  print.printFormatter = nil;
  print.printPageRenderer = nil;
  print.printingItem = nil;
  return print;
}

- (void)present:(UIPrintInteractionController *)print {
  [_calls removeAllObjects];
  [print presentAnimated:YES
       completionHandler:^(UIPrintInteractionController *controller, BOOL completed, NSError *error) {
         if (error) self->_result.text = [NSString stringWithFormat:@"%@ %ld", error.domain, (long)error.code];
         else if (!completed) self->_result.text = @"Cancelled";
         else [self show:controller.printInfo.jobName];
       }];
}

- (void)show:(NSString *)job {
  _result.text = [NSString stringWithFormat:@"%@ printed: %@", job, [_calls componentsJoinedByString:@" "]];
}

// ---- What is printed ----

- (void)text {
  UIPrintInteractionController *print = [self job:@"Receipts"];
  UISimpleTextPrintFormatter *formatter = [[UISimpleTextPrintFormatter alloc] initWithText:lines(120)];
  formatter.font = [UIFont systemFontOfSize:14];
  formatter.perPageContentInsets = UIEdgeInsetsMake(72, 72, 72, 72);
  print.printFormatter = formatter;
  [self present:print];
}

- (void)letter {
  UIPrintInteractionController *print = [self job:@"Letter"];
  UIMarkupTextPrintFormatter *formatter = [[UIMarkupTextPrintFormatter alloc]
      initWithMarkupText:@"<h1>Harbour store</h1><p>Dear Mira,</p><p>the <b>red lantern</b> is <i>here</i>.</p>"];
  formatter.perPageContentInsets = UIEdgeInsetsMake(72, 72, 72, 72);
  print.printFormatter = formatter;
  [self present:print];
}

- (InvoiceRenderer *)renderer {
  InvoiceRenderer *renderer = [InvoiceRenderer new];
  renderer.number = @"2041";
  renderer.headerHeight = 56;
  renderer.footerHeight = 40;
  UISimpleTextPrintFormatter *formatter = [[UISimpleTextPrintFormatter alloc] initWithText:lines(60)];
  formatter.font = [UIFont systemFontOfSize:14];
  [renderer addPrintFormatter:formatter startingAtPageAtIndex:0];
  return renderer;
}

- (void)invoice {
  UIPrintInteractionController *print = [self job:@"Invoice"];
  print.printPageRenderer = [self renderer];
  [self present:print];
}

static UIImage *lighthouse(void) {
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(300, 200)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
    [UIColor.systemIndigoColor setFill];
    UIRectFill(CGRectMake(0, 0, 300, 200));
    [UIColor.systemYellowColor setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(100, 50, 100, 100)] fill];
  }];
}

- (void)picture {
  UIPrintInteractionController *print = [self job:@"Picture"];
  print.printingItem = lighthouse();
  [self present:print];
}

- (void)screen {
  UIPrintInteractionController *print = [self job:@"Screen"];
  print.printFormatter = _stack.viewPrintFormatter;
  [self present:print];
}

- (void)file {
  UIPrintInteractionController *print = [self job:@"File"];
  print.printingItem = [self pdf];
  [self present:print];
}

- (void)nothing {
  [self present:[self job:@"Nothing"]];
}

- (void)choose {
  UIPrinterPickerController *picker = [UIPrinterPickerController printerPickerControllerWithInitiallySelectedPrinter:nil];
  [picker presentAnimated:YES
        completionHandler:^(UIPrinterPickerController *controller, BOOL chosen, NSError *error) {
          if (!chosen) {
            self->_result.text = @"No printer chosen";
            return;
          }
          UIPrintInteractionController *print = [self job:@"Direct"];
          print.printingItem = lighthouse();
          [self->_calls removeAllObjects];
          [print printToPrinter:controller.selectedPrinter
              completionHandler:^(UIPrintInteractionController *done, BOOL completed, NSError *failure) {
                if (completed) [self show:@"Direct"];
              }];
        }];
}

- (void)share {
  UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[ lighthouse(), [self infoFor:@"Shared"] ] applicationActivities:nil];
  sheet.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *error) {
    if (completed) [self show:@"Shared"];
    self->_result.text = [self->_result.text stringByAppendingFormat:@" via %@", type.pathExtension];
  };
  [self presentViewController:sheet animated:YES completion:nil];
}

// A document of two gigabytes, most of them a hole. The sheet need not read it.
- (void)shareFile {
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"Atlas.pdf"];
  [[@"%PDF-1.4\n" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:NO];
  NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:path];
  [file truncateFileAtOffset:2ull << 30];
  [file closeFile];
  NSString *note = [NSTemporaryDirectory() stringByAppendingPathComponent:@"note.txt"];
  [@"%PD is no document" writeToFile:note atomically:NO encoding:NSUTF8StringEncoding error:NULL];
  UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[ [NSURL fileURLWithPath:path] ] applicationActivities:nil];
  sheet.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *error) {
    [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
    self->_result.text = [NSString stringWithFormat:@"Atlas shared, a note is %@", [UIPrintInteractionController canPrintURL:[NSURL fileURLWithPath:note]] ? @"printable" : @"not printable"];
  };
  [self presentViewController:sheet animated:YES completion:nil];
}

// A framework that the app is not linked with comes when it is opened.
- (void)openLater {
  Class before = NSClassFromString(@"HMHome");
  void *home = dlopen("/System/Library/Frameworks/HomeKit.framework/HomeKit", RTLD_NOW);
  Class after = NSClassFromString(@"HMHome");
  void **domain = dlsym(home, "HMErrorDomain");
  _result.text = [NSString stringWithFormat:@"%@, %@ of %@, %@", before ? @"There" : @"Not there", after, [NSBundle bundleForClass:after].bundlePath.lastPathComponent, domain ? (__bridge NSString *)*domain : nil];
}

- (void)album {
  UIPrintInteractionController *print = [self job:@"Album"];
  print.printingItems = @[ lighthouse(), [self pdf], lighthouse(), UIImagePNGRepresentation(lighthouse()) ];
  [self present:print];
}

- (UIPrintInfo *)infoFor:(NSString *)name {
  UIPrintInfo *info = [UIPrintInfo printInfo];
  info.jobName = name;
  return info;
}

// The way of many apps to make a PDF of HTML or text without printing it: the renderer's rectangles set by their keys.
- (NSData *)pdf {
  InvoiceRenderer *renderer = [self renderer];
  CGRect paper = CGRectMake(0, 0, 420, 595);
  [renderer setValue:[NSValue valueWithCGRect:paper] forKey:@"paperRect"];
  [renderer setValue:[NSValue valueWithCGRect:CGRectInset(paper, 36, 36)] forKey:@"printableRect"];
  NSMutableData *data = [NSMutableData new];
  UIGraphicsBeginPDFContextToData(data, paper, nil);
  [renderer prepareForDrawingPages:NSMakeRange(0, (NSUInteger)renderer.numberOfPages)];
  for (NSInteger i = 0; i < renderer.numberOfPages; i++) {
    UIGraphicsBeginPDFPage();
    [renderer drawPageAtIndex:i inRect:UIGraphicsGetPDFContextBounds()];
  }
  UIGraphicsEndPDFContext();
  return data;
}

- (void)make {
  NSURL *url = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/Made.pdf"]];
  _result.text = [[self pdf] writeToURL:url atomically:YES] ? @"Made" : @"Not made";
}

// ---- Delegate ----

- (UIPrintPaper *)printInteractionController:(UIPrintInteractionController *)controller choosePaper:(NSArray<UIPrintPaper *> *)papers {
  [_calls addObject:@"paper"];
  return [UIPrintPaper bestPaperForPageSize:CGSizeMake(595, 842) withPapersFromArray:papers];
}

- (void)printInteractionControllerWillStartJob:(UIPrintInteractionController *)controller {
  [_calls addObject:@"start"];
}

- (void)printInteractionControllerDidFinishJob:(UIPrintInteractionController *)controller {
  [_calls addObject:@"finish"];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  _window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  _window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[Ledger new]];
  [_window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
  }
}
