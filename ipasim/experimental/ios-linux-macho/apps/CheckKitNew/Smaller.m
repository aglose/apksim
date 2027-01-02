#import "Check.h"

@interface CheckPrinters : UIPrintServiceExtension
@end
@implementation CheckPrinters
static NSData *record(NSArray<NSString *> *strings) {
  NSMutableData *d = [NSMutableData new];
  for (NSString *s in strings) {
    NSData *t = [s dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t n = (uint8_t)t.length;
    [d appendBytes:&n length:1], [d appendData:t];
  }
  return d;
}
- (NSArray<UIPrinterDestination *> *)printerDestinationsForPrintInfo:(UIPrintInfo *)info {
  UIPrinterDestination *a = [[UIPrinterDestination alloc] initWithURL:[NSURL URLWithString:@"ipps://one.example/ipp"]], *b = [[UIPrinterDestination alloc] initWithURL:[NSURL URLWithString:@"ipps://two.example/ipp"]];
  a.displayName = @"Upstairs", b.txtRecord = record(@[@"txtvers=1", @"ty=Mill 200", @"note=Hall", @"Color=T", @"Duplex=F"]);
  NSMutableData *cut = [b.txtRecord mutableCopy];
  [cut appendBytes:"\x40x=" length:3];  // says more than there is
  b.txtRecord = cut;
  UIPrinterDestination *again = [NSKeyedUnarchiver unarchivedObjectOfClass:UIPrinterDestination.class fromData:[NSKeyedArchiver archivedDataWithRootObject:b requiringSecureCoding:YES error:nil] error:nil];
  return @[a, again];
}
@end

@interface Panel : NSObject <UITextFormattingCoordinatorDelegate> {
 @public
  NSDictionary *_now;
}
@end
@implementation Panel
- (void)updateTextAttributesWithConversionHandler:(NSDictionary<NSAttributedStringKey, id> *(NS_NOESCAPE ^)(NSDictionary<NSAttributedStringKey, id> *))handler {
  _now = handler(@{NSFontAttributeName: [UIFont systemFontOfSize:31], NSForegroundColorAttributeName: UIColor.redColor});
}
@end

static uint32_t dot(UIImage *image, CGPoint p) {
  uint8_t c[4] = {0};
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef g = CGBitmapContextCreate(c, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGContextDrawImage(g, CGRectMake(-p.x, p.y - image.size.height + 1, image.size.width, image.size.height), image.CGImage);
  CGContextRelease(g), CGColorSpaceRelease(space);
  return (uint32_t)(c[0] << 16 | c[1] << 8 | c[2]);
}

void smaller(void) {
  // Printers of the app's extension, in the list.
  UIViewController *page = show([UIViewController new]);
  UIPrinterPickerController *picker = [UIPrinterPickerController printerPickerControllerWithInitiallySelectedPrinter:nil];
  __block BOOL chose = NO;
  CHECK([picker presentAnimated:NO completionHandler:^(UIPrinterPickerController *p, BOOL selected, NSError *e) { chose = selected; }]);
  CHECK(waits(^BOOL { return sees(@"PDF") && sees(@"Upstairs") && sees(@"Mill 200"); }));
  PLEASE(@"tap-text Mill 200");
  CHECK(waits(^BOOL { return chose; }));
  UIPrinter *p = picker.selectedPrinter;
  SAME(p.URL.host, @"two.example");
  SAME(p.displayName, @"Mill 200");
  SAME(p.displayLocation, @"Hall");
  CHECK(p.supportsColor && !p.supportsDuplex && waits(^BOOL { return !page.presentedViewController; }));

  // The font panel.
  UIWindowScene *scene = window().windowScene;
  UITextFormattingCoordinator *c = [UITextFormattingCoordinator textFormattingCoordinatorForWindowScene:scene];
  Panel *panel = [Panel new];
  c.delegate = panel;
  CHECK([UITextFormattingCoordinator textFormattingCoordinatorForWindowScene:scene] == c && !UITextFormattingCoordinator.fontPanelVisible);
  NSString *family = [UIFont.familyNames sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)].firstObject;
  [c setSelectedAttributes:@{NSFontAttributeName: [UIFont fontWithName:[UIFont fontNamesForFamilyName:family].firstObject size:12]} isMultiple:NO];
  [UITextFormattingCoordinator toggleFontPanel:c];
  CHECK(waits(^BOOL { return UITextFormattingCoordinator.fontPanelVisible; }));
  UIFontPickerViewController *shown = (UIFontPickerViewController *)page.presentedViewController;
  NEED([shown isKindOfClass:UIFontPickerViewController.class]);
  SAME([UIFont fontWithDescriptor:shown.selectedFontDescriptor size:10].familyName, family);
  PLEASE(@"tap-text %@", family);
  CHECK(waits(^BOOL { return panel->_now != nil; }));
  UIFont *font = panel->_now[NSFontAttributeName];
  CHECK(font.pointSize == 31 && [font.familyName isEqualToString:family] && [panel->_now[NSForegroundColorAttributeName] isEqual:UIColor.redColor]);
  CHECK(waits(^BOOL { return !UITextFormattingCoordinator.fontPanelVisible && !page.presentedViewController; }));
  [UITextFormattingCoordinator toggleFontPanel:nil];
  CHECK(waits(^BOOL { return UITextFormattingCoordinator.fontPanelVisible && !page.presentedViewController.beingPresented; }));
  [UITextFormattingCoordinator toggleFontPanel:nil];
  CHECK(waits(^BOOL { return !UITextFormattingCoordinator.fontPanelVisible; }));

  // The shadow of a background.
  UIBackgroundConfiguration *b = UIBackgroundConfiguration.clearConfiguration;
  UIShadowProperties *shadow = b.shadowProperties;
  CHECK([shadow.color isEqual:UIColor.blackColor] && !shadow.opacity && !shadow.radius && !shadow.path && CGSizeEqualToSize(shadow.offset, CGSizeZero));
  b.backgroundColor = UIColor.whiteColor, b.backgroundInsets = NSDirectionalEdgeInsetsMake(20, 20, 20, 20);
  shadow.color = UIColor.redColor, shadow.opacity = 1, shadow.offset = CGSizeMake(10, 0);
  UIBackgroundConfiguration *copy = [b copy];
  shadow.opacity = 0;
  CHECK(copy.shadowProperties.opacity == 1 && ![copy.shadowProperties isEqual:shadow]);
  CHECK([[NSKeyedUnarchiver unarchivedObjectOfClass:UIShadowProperties.class fromData:[NSKeyedArchiver archivedDataWithRootObject:copy.shadowProperties requiringSecureCoding:YES error:nil] error:nil] isEqual:copy.shadowProperties]);
  page.view.backgroundColor = UIColor.blueColor;
  UICollectionViewCell *cell = [[UICollectionViewCell alloc] initWithFrame:CGRectMake(50, 100, 200, 100)];
  cell.backgroundConfiguration = copy;
  [page.view addSubview:cell], [page.view layoutIfNeeded];
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  UIImage *seen = [[[UIGraphicsImageRenderer alloc] initWithSize:page.view.bounds.size format:f] imageWithActions:^(UIGraphicsImageRendererContext *g) { [page.view drawViewHierarchyInRect:page.view.bounds afterScreenUpdates:YES]; }];
  uint32_t inside = dot(seen, CGPointMake(150, 150)), beside = dot(seen, CGPointMake(235, 150)), left = dot(seen, CGPointMake(65, 150));
  if (inside != 0xffffff || beside != 0xff0000 || left != 0x0000ff) NSLog(@"%06x %06x %06x", inside, beside, left);
  CHECK(inside == 0xffffff && beside == 0xff0000 && left == 0x0000ff);
}

@interface Speech : UITextView {
 @public
  NSMutableArray *_heard;
}
@end
@implementation Speech
- (void)insertDictationResult:(NSArray<UIDictationPhrase *> *)result {
  for (UIDictationPhrase *p in result) [_heard addObject:[NSString stringWithFormat:@"%@/%@", p.text, [p.alternativeInterpretations componentsJoinedByString:@","]]];
}
- (id)insertDictationResultPlaceholder { return @"here"; }
- (CGRect)frameForDictationResultPlaceholder:(id)p { return CGRectMake(0, 0, 10, 10); }
- (void)removeDictationResultPlaceholder:(id)p willInsertResult:(BOOL)will { [_heard addObject:[NSString stringWithFormat:@"%@ %d", p, will]]; }
- (void)dictationRecordingDidEnd { [_heard addObject:@"end"]; }
- (void)dictationRecognitionFailed { [_heard addObject:@"failed"]; }
@end
@interface Taker : NSObject <UITextFieldDelegate, UITextViewDelegate> {
 @public
  UIInputSuggestion *_given;
}
@end
@implementation Taker
- (void)textField:(UITextField *)f insertInputSuggestion:(UIInputSuggestion *)s { _given = s; }
- (void)textView:(UITextView *)v insertInputSuggestion:(UIInputSuggestion *)s { _given = s; }
@end

void texts(void) {
  UIViewController *page = show([UIViewController new]);
  UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(20, 100, 200, 40)];
  Speech *view = [[Speech alloc] initWithFrame:CGRectMake(20, 160, 200, 100)];
  view->_heard = [NSMutableArray new];
  [page.view addSubview:field], [page.view addSubview:view];
  [field becomeFirstResponder];
  PLEASE(@"dictate two mills|to mills");
  CHECK(waits(^BOOL { return [field.text isEqualToString:@"two mills"]; }));
  PLEASE(@"suggest reply  and more");  // nobody takes it
  CHECK(waits(^BOOL { return field.text.length > 9; }));
  Taker *t = [Taker new];
  field.delegate = t, view.delegate = t;
  PLEASE(@"suggest photos who=Ada,Ben where=Paris");
  CHECK(waits(^BOOL { return t->_given != nil; }));
  UIPhotoSearchSuggestion *photos = (UIPhotoSearchSuggestion *)t->_given;
  NEED([photos isKindOfClass:UIPhotoSearchSuggestion.class]);
  SAME(photos.whoValues, (@[@"Ada", @"Ben"]));
  SAME(photos.whereValues, @[@"Paris"]);
  CHECK(photos.whatValues && !photos.whatValues.count && !photos.whenValues.count);

  [view becomeFirstResponder];
  t->_given = nil;
  PLEASE(@"suggest reply See you there");
  CHECK(waits(^BOOL { return t->_given != nil; }));
  SAME(((UISmartReplySuggestion *)t->_given).smartReply, @"See you there");
  PLEASE(@"dictate fair|fare|fayre");
  CHECK(waits(^BOOL { return view->_heard.count == 3; }));
  SAME(view->_heard, (@[@"end", @"here 1", @"fair/fare,fayre"]));
  [view->_heard removeAllObjects];
  PLEASE(@"dictate fail");
  CHECK(waits(^BOOL { return view->_heard.count == 3; }));
  SAME(view->_heard, (@[@"end", @"here 0", @"failed"]));
  CHECK(!view.text.length);
  [view resignFirstResponder];
}

void sharing(void) {
  UIViewController *page = show([UIViewController new]);
  UIActivityItemsConfiguration *c = [UIActivityItemsConfiguration activityItemsConfigurationWithObjects:@[@"text"]];
  UIActivityCollaborationModeRestriction *copies = [[UIActivityCollaborationModeRestriction alloc] initWithDisabledMode:UIActivityCollaborationModeSendCopy alertTitle:@"Only together" alertMessage:@"The owner wants no copies"
      alertDismissButtonTitle:@"Well" alertRecoverySuggestionButtonTitle:@"Ask" alertRecoverySuggestionButtonLaunchURL:[NSURL URLWithString:@"checkkitnew://ask"]];
  copies = [NSKeyedUnarchiver unarchivedObjectOfClass:UIActivityCollaborationModeRestriction.class fromData:[NSKeyedArchiver archivedDataWithRootObject:copies requiringSecureCoding:YES error:nil] error:nil];
  __block NSArray *rules = @[[[UIActivityCollaborationModeRestriction alloc] initWithDisabledMode:UIActivityCollaborationModeCollaborate]];
  c.metadataProvider = ^id(UIActivityItemsConfigurationMetadataKey key) { return [key isEqualToString:UIActivityItemsConfigurationMetadataKeyCollaborationModeRestrictions] ? rules : nil; };
  UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItemsConfiguration:c];
  [page presentViewController:sheet animated:NO completion:nil];
  CHECK(waits(^BOOL { return sees(@"Copy"); }) && !sees(@"Send Copy"));
  [page dismissViewControllerAnimated:NO completion:nil];
  CHECK(waits(^BOOL { return !page.presentedViewController; }));
  rules = @[copies];
  sheet = [[UIActivityViewController alloc] initWithActivityItemsConfiguration:c];
  [page presentViewController:sheet animated:NO completion:nil];
  CHECK(waits(^BOOL { return sees(@"Send Copy"); }) && !sees(@"Copy"));
  PLEASE(@"tap-text Send Copy");
  CHECK(waits(^BOOL { return sees(@"Only together") && sees(@"The owner wants no copies") && sees(@"Well"); }));
  PLEASE(@"tap-text Ask");
  CHECK(waits(^BOOL { return opened != nil; }) && waits(^BOOL { return !page.presentedViewController; }));
  SAME(opened.absoluteString, @"checkkitnew://ask");
}
