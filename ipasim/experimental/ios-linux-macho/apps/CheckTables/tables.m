// Tables and lists in text, the document menu, the main menu's keys, a cell's menu, and what a configuration shares.
#import "more.h"
#import <Contacts/Contacts.h>

@interface TablePage : Page
@end
@implementation TablePage
static NSTextTableBlock *cell(NSTextTable *t, NSInteger row, NSInteger rows, NSInteger column, NSInteger columns, UIColor *color) {
  NSTextTableBlock *b = [[NSTextTableBlock alloc] initWithTable:t startingRow:row rowSpan:rows startingColumn:column columnSpan:columns];
  b.backgroundColor = color;
  [b setWidth:4 type:NSTextBlockValueTypeAbsolute forLayer:NSTextBlockLayerPadding];
  [b setWidth:2 type:NSTextBlockValueTypeAbsolute forLayer:NSTextBlockLayerBorder];
  [b setBorderColor:UIColor.blackColor];
  return b;
}
static NSAttributedString *in(NSString *text, NSTextBlock *block, NSTextList *list) {
  NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
  if (block) p.textBlocks = @[ block ];
  if (list) p.textLists = @[ list ];
  return [[NSAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName : [UIFont systemFontOfSize:16], NSParagraphStyleAttributeName : p}];
}
static NSAttributedString *table(void) {
  NSTextTable *t = [NSTextTable new];
  t.numberOfColumns = 3;
  t.hidesEmptyCells = YES;
  NSMutableAttributedString *s = [NSMutableAttributedString new];
  [s appendAttributedString:in(@"before\n", nil, nil)];
  NSTextTableBlock *red = cell(t, 0, 1, 0, 1, UIColor.redColor);
  [red setContentWidth:38 type:NSTextBlockValueTypeAbsolute];  // with its edges 50
  [s appendAttributedString:in(@"a\n", red, nil)];
  [s appendAttributedString:in(@"wide text that needs more than one line\nand two paragraphs\n", cell(t, 0, 1, 1, 2, UIColor.greenColor), nil)];
  NSTextTableBlock *tall = cell(t, 1, 2, 0, 1, UIColor.blueColor);
  tall.verticalAlignment = NSTextBlockVerticalAlignmentBottom;
  [s appendAttributedString:in(@"t\n", tall, nil)];
  [s appendAttributedString:in(@"b\n", cell(t, 1, 1, 1, 1, UIColor.yellowColor), nil)];
  [s appendAttributedString:in(@"\n", cell(t, 1, 1, 2, 1, UIColor.yellowColor), nil)];
  [s appendAttributedString:in(@"c\n", cell(t, 2, 1, 1, 2, UIColor.cyanColor), nil)];
  [s appendAttributedString:in(@"after", nil, nil)];
  return s;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(0, 60, 260, 330)];
  v.textContainerInset = UIEdgeInsetsZero;
  v.textContainer.lineFragmentPadding = 0;
  v.scrollEnabled = NO;
  v.attributedText = table();
  [self.view addSubview:v];
  NSString *text = v.text;
  CGRect (^at)(NSString *) = ^(NSString *what) {
    return [v caretRectForPosition:[v positionFromPosition:v.beginningOfDocument offset:(NSInteger)[text rangeOfString:what].location]];
  };
  CGRect a = at(@"a\n"), wide = at(@"wide"), two = at(@"and two"), t = at(@"t\nb"), b = at(@"b\n\n"), c = at(@"c\n"), after = at(@"after");
  CHECK(fabs(CGRectGetMidX(a) - 6) < 2 && fabs(CGRectGetMidX(wide) - 56) < 2, "columns: %g %g", CGRectGetMidX(a), CGRectGetMidX(wide));
  CHECK(fabs(a.origin.y - wide.origin.y) < 1, "cells of a row stand side by side");
  CHECK(two.origin.y > wide.origin.y + 1.9 * wide.size.height && fabs(CGRectGetMidX(two) - 56) < 2, "a cell has lines and paragraphs: %g", two.origin.y - wide.origin.y);
  CHECK(b.origin.y > two.origin.y && c.origin.y > b.origin.y && fabs(t.origin.y - c.origin.y) < 1, "over two rows, at the bottom: %g %g %g", t.origin.y, b.origin.y, c.origin.y);
  CHECK(after.origin.y > c.origin.y + c.size.height && CGRectGetMidX(after) < 2, "the text goes on after it");
  UITextPosition *hit = [v closestPositionToPoint:CGPointMake(200, wide.origin.y + 8)];
  CHECK([v offsetFromPosition:v.beginningOfDocument toPosition:hit] > (NSInteger)[text rangeOfString:@"wide"].location, "a point in a cell");
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:cell([NSTextTable new], 3, 1, 2, 4, UIColor.redColor) requiringSecureCoding:YES error:NULL];
  NSTextTableBlock *back = [NSKeyedUnarchiver unarchivedObjectOfClass:NSTextTableBlock.class fromData:kept error:NULL];
  CHECK(back.startingRow == 3 && back.columnSpan == 4 && [back widthForLayer:NSTextBlockLayerBorder rectEdge:CGRectMaxYEdge] == 2, "a cell in an archive");
  // Tables with numbers that nobody means end as plain text.
  NSTextTable *huge = [NSTextTable new];
  huge.numberOfColumns = NSIntegerMax;
  CGSize s = [in(@"x\ny", cell(huge, NSIntegerMax, NSIntegerMax, NSIntegerMax, NSIntegerMax, nil), nil) boundingRectWithSize:CGSizeMake(100, 1000) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size;
  CHECK(s.height > 20 && s.height < 60, "a table without end: %g", s.height);
  NSTextTableBlock *odd = cell([NSTextTable new], NSIntegerMax, NSIntegerMax, 0, 1, nil);
  [odd setWidth:-1e300 type:NSTextBlockValueTypeAbsolute forLayer:NSTextBlockLayerMargin];
  [odd setValue:1e300 type:NSTextBlockValueTypePercentage forDimension:NSTextBlockDimensionWidth];
  s = [in(@"x\ny", odd, nil) boundingRectWithSize:CGSizeMake(100, 1000) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size;
  CHECK(isfinite(s.width) && isfinite(s.height), "a cell with odd widths: %g %g", s.width, s.height);
  CHECK([CNContactFormatter stringFromContact:(CNContact *_Nonnull)nil style:CNContactFormatterStyleFullName] == nil, "no contact has no name");

  NSTextList *roman = [[NSTextList alloc] initWithMarkerFormat:[NSTextListMarkerDecimal stringByAppendingString:@"."] options:0 startingItemNumber:8];
  UITextView *l = [[UITextView alloc] initWithFrame:CGRectMake(0, 420, 260, 120)];
  l.textContainerInset = UIEdgeInsetsZero;
  l.textContainer.lineFragmentPadding = 0;
  l.attributedText = in(@"one\ntwo that goes on for more than one line of it\nthree", nil, roman);
  [self.view addSubview:l];
  CGRect first = [l caretRectForPosition:l.beginningOfDocument];
  CHECK(fabs(CGRectGetMidX(first) - 36) < 2, "an item begins after its marker: %g", CGRectGetMidX(first));
  CGRect down = [l caretRectForPosition:[l positionFromPosition:l.beginningOfDocument offset:40]];
  CHECK(down.origin.y > first.origin.y + 30 && down.origin.x > 35, "and so do its other lines");
}
@end

// What is drawn of a part of a text, and what a finger finds.
@interface PartsPage : Page
@end
@implementation PartsPage
// The part `seen` of the text, as a scrolled text view draws it.
static UIImage *part(NSAttributedString *s, CGRect seen) {
  NSTextStorage *storage = [[NSTextStorage alloc] initWithAttributedString:s];
  NSLayoutManager *m = [NSLayoutManager new];
  NSTextContainer *c = [[NSTextContainer alloc] initWithSize:CGSizeMake(200, 1e6)];
  c.lineFragmentPadding = 0;
  [m addTextContainer:c];
  [storage addLayoutManager:m];
  UIGraphicsBeginImageContextWithOptions(seen.size, YES, 1);
  [UIColor.whiteColor setFill];
  UIRectFill((CGRect){CGPointZero, seen.size});
  [m drawGlyphsForGlyphRange:[m glyphRangeForBoundingRect:seen inTextContainer:c] atPoint:CGPointMake(-seen.origin.x, -seen.origin.y)];
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return i;
}
static NSData *pixels(UIImage *i, CGRect r) {  // red, green, blue and something
  size_t w = (size_t)r.size.width, h = (size_t)r.size.height;
  NSMutableData *d = [NSMutableData dataWithLength:w * h * 4];
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(d.mutableBytes, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGContextDrawImage(c, CGRectMake(-r.origin.x, r.origin.y + r.size.height - i.size.height, i.size.width, i.size.height), i.CGImage);
  CGContextRelease(c);
  CGColorSpaceRelease(rgb);
  return d;
}
static int count(UIImage *i, CGRect r, int red, int green, int blue) {
  NSData *d = pixels(i, r);
  const uint8_t *p = d.bytes;
  int n = 0;
  for (NSUInteger k = 0; k < d.length; k += 4) n += abs(p[k] - red) < 40 && abs(p[k + 1] - green) < 40 && abs(p[k + 2] - blue) < 40;
  return n;
}
static UITextView *view(NSAttributedString *s) {
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(0, 60, 260, 330)];
  v.textContainerInset = UIEdgeInsetsZero;
  v.textContainer.lineFragmentPadding = 0;
  v.attributedText = s;
  return v;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  // A block whose first line is above what shows
  NSTextBlock *red = [NSTextBlock new];
  red.backgroundColor = UIColor.redColor;
  UIImage *i = part(in(@"1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n", red, nil), CGRectMake(0, 80, 200, 40));
  CHECK(count(i, CGRectMake(100, 0, 50, 40), 255, 0, 0) == 2000, "a block that begins above: %d", count(i, CGRectMake(100, 0, 50, 40), 255, 0, 0));
  // Of a cell with one line the line is above, too, and its neighbour's lines are not
  NSTextTable *t = [NSTextTable new];
  t.numberOfColumns = 2;
  [t setWidth:10 type:NSTextBlockValueTypeAbsolute forLayer:NSTextBlockLayerBorder];
  [t setBorderColor:UIColor.greenColor];
  NSMutableAttributedString *s = [NSMutableAttributedString new];
  [s appendAttributedString:in(@"a\n", cell(t, 0, 1, 0, 1, UIColor.blueColor), nil)];
  [s appendAttributedString:in(@"many words that need more than a few lines in a cell which is not wide\n", cell(t, 0, 1, 1, 1, UIColor.yellowColor), nil)];
  i = part(s, CGRectMake(0, 70, 200, 30));
  CHECK(count(i, CGRectMake(20, 0, 60, 30), 0, 0, 255) == 1800, "a cell whose text is above: %d", count(i, CGRectMake(20, 0, 60, 30), 0, 0, 255));
  CHECK(count(i, CGRectMake(0, 0, 10, 30), 0, 255, 0) == 300, "and the table's border");
  // The size has the table's own edges
  CGSize with = [s boundingRectWithSize:CGSizeMake(200, 1000) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size;
  i = part(s, CGRectMake(0, 0, 200, with.height + 5));
  CHECK(with.width == 200 && count(i, CGRectMake(50, floor(with.height) - 9, 50, 9), 0, 255, 0) == 450 &&
            !count(i, CGRectMake(50, ceil(with.height), 50, 5), 0, 255, 0),
        "the size of a table with a border: %g %g", with.width, with.height);

  // A cell over two rows has its text beside the second one
  UITextView *v = view(table());
  NSUInteger tall = [v.text rangeOfString:@"t\nb"].location, last = [v.text rangeOfString:@"c\n"].location;
  CGRect at = [v caretRectForPosition:[v positionFromPosition:v.beginningOfDocument offset:(NSInteger)tall]];
  CGRect low = [v caretRectForPosition:[v positionFromPosition:v.beginningOfDocument offset:(NSInteger)last]];
  NSInteger hit = [v offsetFromPosition:v.beginningOfDocument toPosition:[v closestPositionToPoint:CGPointMake(CGRectGetMidX(at) + 1, CGRectGetMidY(at))]];
  CHECK(hit == (NSInteger)tall, "a finger on it: %d, not %d", (int)hit, (int)tall);
  hit = [v offsetFromPosition:v.beginningOfDocument toPosition:[v closestPositionToPoint:CGPointMake(CGRectGetMidX(low) + 1, CGRectGetMidY(low))]];
  CHECK(hit == (NSInteger)last, "and beside it: %d, not %d", (int)hit, (int)last);
  NSMutableAttributedString *high = [NSMutableAttributedString new];  // only the last row shows, which is below the first by far
  NSTextTable *two = [NSTextTable new];
  two.numberOfColumns = 2;
  NSTextTableBlock *bottom = cell(two, 0, 2, 0, 1, UIColor.blueColor), *beside = cell(two, 1, 1, 1, 1, UIColor.yellowColor);
  bottom.verticalAlignment = NSTextBlockVerticalAlignmentBottom;
  [beside setValue:150 type:NSTextBlockValueTypeAbsolute forDimension:NSTextBlockDimensionMinimumHeight];
  [high appendAttributedString:in(@"WWW\n", bottom, nil)];
  [high appendAttributedString:in(@"b\n", cell(two, 0, 1, 1, 1, UIColor.yellowColor), nil)];
  [high appendAttributedString:in(@"c\n", beside, nil)];
  CGFloat all = floor([high boundingRectWithSize:CGSizeMake(200, 1000) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height);
  UIImage *whole = part(high, CGRectMake(0, 0, 200, all)), *only = part(high, CGRectMake(0, all - 40, 200, 40));
  int ink = count(whole, CGRectMake(8, all - 40, 80, 30), 0, 0, 0);
  CHECK(ink > 20 && count(only, CGRectMake(8, 0, 80, 30), 0, 0, 0) == ink, "its text without the first row: %d", ink);

  // A line break within an item makes no new one
  NSTextList *numbers = [[NSTextList alloc] initWithMarkerFormat:[NSTextListMarkerDecimal stringByAppendingString:@"."] options:0 startingItemNumber:1];
  UIImage *images[2];
  CGRect lines[2];
  for (int k = 0; k < 2; k++) {
    UITextView *l = view(in(k ? @"one\ntwo\n" : @"one\u2028still one\ntwo\n", nil, numbers));
    [self.view addSubview:l];
    [l layoutIfNeeded];
    lines[k] = [l caretRectForPosition:[l positionFromPosition:l.beginningOfDocument offset:(NSInteger)[l.text rangeOfString:@"two"].location]];
    if (!k) {
      CGRect still = [l caretRectForPosition:[l positionFromPosition:l.beginningOfDocument offset:4]];
      CHECK(fabs(CGRectGetMidX(still) - 36) < 2, "an item's second line: %g", CGRectGetMidX(still));
    }
    UIGraphicsBeginImageContextWithOptions(l.bounds.size, YES, 1);
    [UIColor.whiteColor setFill];
    UIRectFill(l.bounds);
    [l.layer renderInContext:UIGraphicsGetCurrentContext()];
    images[k] = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    [l removeFromSuperview];
  }
  CGFloat step = lines[1].origin.y;
  CHECK(count(images[0], CGRectMake(0, round(step) + 1, 34, 16), 255, 255, 255) == 34 * 16, "no marker beside it");
  NSData *is = pixels(images[0], CGRectMake(0, round(lines[0].origin.y), 34, 16)), *should = pixels(images[1], CGRectMake(0, round(lines[1].origin.y), 34, 16));
  CHECK(count(images[1], CGRectMake(0, round(lines[1].origin.y), 34, 16), 255, 255, 255) < 34 * 16 && [is isEqual:should], "the next one is the second");
}
@end

@interface MenuPage : Page <UIDocumentMenuDelegate, UICollectionViewDataSource>
@property (strong) UIDocumentMenuViewController *documents;  // shown again and again
@end
@implementation MenuPage
- (UICollectionView *)list {
  UICollectionLayoutListConfiguration *c = [[UICollectionLayoutListConfiguration alloc] initWithAppearance:UICollectionLayoutListAppearancePlain];
  UICollectionView *v = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 200, 390, 60) collectionViewLayout:[UICollectionViewCompositionalLayout layoutWithListConfiguration:c]];
  [v registerClass:UICollectionViewListCell.class forCellWithReuseIdentifier:@"c"];
  v.dataSource = self;
  return v;
}
- (NSInteger)collectionView:(UICollectionView *)v numberOfItemsInSection:(NSInteger)s { return 1; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)v cellForItemAtIndexPath:(NSIndexPath *)p {
  UICollectionViewListCell *c = [v dequeueReusableCellWithReuseIdentifier:@"c" forIndexPath:p];
  UIListContentConfiguration *t = c.defaultContentConfiguration;
  t.text = @"Size";
  c.contentConfiguration = t;
  UIMenu *menu = [UIMenu menuWithTitle:@"" children:@[ [UIAction actionWithTitle:@"Small" image:nil identifier:nil handler:^(UIAction *a) {}], [UIAction actionWithTitle:@"Large" image:nil identifier:nil handler:^(UIAction *a) {}] ]];
  UICellAccessoryPopUpMenu *a = [[UICellAccessoryPopUpMenu alloc] initWithMenu:menu];
  a.selectedElementDidChangeHandler = ^(UIMenu *m) { say(@"size %@", m.selectedElements.firstObject.title); };
  c.accessories = @[ a ];
  return c;
}
// A cell that comes into being while its list is edited: the mark for its removal is not under the menu's.
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  UICollectionViewListCell *c = [[UICollectionViewListCell alloc] initWithFrame:CGRectMake(0, 0, 390, 44)];
  UICellAccessoryDelete *gone = [UICellAccessoryDelete new];
  gone.displayedState = UICellAccessoryDisplayedAlways;
  c.accessories = @[ gone, [[UICellAccessoryPopUpMenu alloc] initWithMenu:[UIMenu menuWithTitle:@"Size" children:@[]]] ];
  [self.view addSubview:c];
  [c layoutIfNeeded];
  UIView *mark = nil, *menu = nil;
  for (UIView *v in c.subviews) {
    if ([v.accessibilityLabel isEqual:@"Size"]) menu = v;
    else if (v != c.contentView && v.isAccessibilityElement) mark = v;
  }
  UIView *hit = [c hitTest:mark.center withEvent:nil];
  CHECK(mark && menu && [hit isDescendantOfView:mark], "a finger on the mark: %@", hit.class);
  CHECK([[c hitTest:CGPointMake(200, 22) withEvent:nil] isDescendantOfView:menu], "a finger beside it opens the menu");
  [c removeFromSuperview];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  [self.view addSubview:self.list];
  [self button:@"busy" at:CGRectMake(180, 300, 80, 40) does:^{ gBusy = !gBusy; say(@"busy %d", gBusy); }];
  [self button:@"documents" at:CGRectMake(20, 300, 120, 40) does:^{
    UIDocumentMenuViewController *m = self.documents;
    if (m) return [self presentViewController:m animated:YES completion:nil];
    m = self.documents = [[UIDocumentMenuViewController alloc] initWithDocumentTypes:@[ @"public.text" ] inMode:UIDocumentPickerModeImport];
    [m addOptionWithTitle:@"Take a photo" image:nil order:UIDocumentMenuOrderFirst handler:^{ say(@"own option"); }];
    m.delegate = self;
    [self presentViewController:m animated:YES completion:nil];
  }];
  UIActivityItemsConfiguration *c = [UIActivityItemsConfiguration activityItemsConfigurationWithObjects:@[ @"shared words" ]];
  c.metadataProvider = ^id(UIActivityItemsConfigurationMetadataKey key) { return key == UIActivityItemsConfigurationMetadataKeyTitle ? @"A title" : nil; };
  self.activityItemsConfiguration = c;
  CHECK([c activityItemsConfigurationSupportsInteraction:UIActivityItemsConfigurationInteractionShare] && c.itemProvidersForActivityItemsConfiguration.count == 1, "a configuration");
  [self button:@"share" at:CGRectMake(20, 360, 120, 40) does:^{
    UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItemsConfiguration:self.activityItemsConfiguration];
    a.completionWithItemsHandler = ^(UIActivityType type, BOOL done, NSArray *items, NSError *error) { say(@"shared %d %@", done, UIPasteboard.generalPasteboard.string); };
    [self presentViewController:a animated:YES completion:nil];
  }];
}
- (void)documentMenu:(UIDocumentMenuViewController *)menu didPickDocumentPicker:(UIDocumentPickerViewController *)picker { say(@"a picker %d %d", picker != nil, self.presentedViewController == nil); }
- (void)documentMenuWasCancelled:(UIDocumentMenuViewController *)menu { say(@"no documents"); }
@end
