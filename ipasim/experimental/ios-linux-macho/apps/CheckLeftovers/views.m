// Parts of a view to lay things out in, places to drag from and to, a search inside a page, an image among letters, and a screenshot of everything.
#import <objc/runtime.h>
#import "more.h"

@interface RegionsPage : Page <UIDragInteractionDelegate, UIDropInteractionDelegate>
@end
@implementation RegionsPage {
  UIView *_bar;
  UILabel *_said;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.additionalSafeAreaInsets = UIEdgeInsetsMake(10, 5, 20, 15);
  _bar = [UIView new];
  _bar.translatesAutoresizingMaskIntoConstraints = NO;
  _bar.backgroundColor = UIColor.systemBlueColor;
  [self.view addSubview:_bar];
  UILayoutGuide *g = [self.view layoutGuideForLayoutRegion:[UIViewLayoutRegion layoutRegionForBarOnEdge:UIRectEdgeBottom extent:60]];
  [NSLayoutConstraint activateConstraints:@[
    [_bar.topAnchor constraintEqualToAnchor:g.topAnchor], [_bar.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
    [_bar.leftAnchor constraintEqualToAnchor:g.leftAnchor], [_bar.rightAnchor constraintEqualToAnchor:g.rightAnchor],
  ]];
  _said = [self label:@"nothing dropped" at:CGRectMake(20, 100, 300, 30)];
  UIView *box = [[UIView alloc] initWithFrame:CGRectMake(40, 160, 300, 120)], *bin = [[UIView alloc] initWithFrame:CGRectMake(40, 340, 300, 120)];
  box.backgroundColor = UIColor.lightGrayColor, bin.backgroundColor = UIColor.darkGrayColor;
  box.isAccessibilityElement = bin.isAccessibilityElement = YES;
  box.accessibilityLabel = @"box", bin.accessibilityLabel = @"bin";
  [self.view addSubview:box];
  [self.view addSubview:bin];
  UIDragInteraction *drag = [[UIDragInteraction alloc] initWithDelegate:self];
  drag.enabled = YES;
  [box addInteraction:drag];
  [bin addInteraction:[[UIDropInteraction alloc] initWithDelegate:self]];
  box.accessibilityDragSourceDescriptors = @[
    [[UIAccessibilityLocationDescriptor alloc] initWithName:@"left half" point:CGPointMake(50, 60) inView:box],
    [[UIAccessibilityLocationDescriptor alloc] initWithName:@"right half" point:CGPointMake(250, 60) inView:box],
  ];
  bin.accessibilityDropPointDescriptors = @[ [[UIAccessibilityLocationDescriptor alloc] initWithAttributedName:[[NSAttributedString alloc] initWithString:@"far end"] point:CGPointMake(280, 60) inView:bin] ];
  UIAccessibilityLocationDescriptor *middle = [[UIAccessibilityLocationDescriptor alloc] initWithName:@"middle" view:bin];
  CHECK(middle.point.x == 150 && middle.point.y == 60 && middle.view == bin && [middle.attributedName.string isEqual:@"middle"], "the middle of a view");
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  UIView *v = self.view;
  UIEdgeInsets safe = v.safeAreaInsets;
  double w = v.bounds.size.width, h = v.bounds.size.height;
  CHECK(CGRectEqualToRect(_bar.frame, CGRectMake(safe.left, h - safe.bottom - 60, w - safe.left - safe.right, 60)), "bar %@", NSStringFromCGRect(_bar.frame));
  UIEdgeInsets b = [v edgeInsetsForLayoutRegion:[UIViewLayoutRegion layoutRegionForBarOnEdge:UIRectEdgeBottom extent:60]];
  CHECK(UIEdgeInsetsEqualToEdgeInsets(b, UIEdgeInsetsMake(h - safe.bottom - 60, safe.left, safe.bottom, safe.right)), "insets of a bar %@", NSStringFromUIEdgeInsets(b));
  CHECK(UIEdgeInsetsEqualToEdgeInsets([v edgeInsetsForLayoutRegion:[UIViewLayoutRegion safeAreaLayoutRegionWithCornerAdaptation:UIViewLayoutRegionAdaptivityAxisNone]], safe), "safe area");
  v.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  UIViewLayoutRegion *lead = [UIViewLayoutRegion layoutRegionForBarOnDirectionalEdge:NSDirectionalRectEdgeLeading extent:30];
  CHECK(fabs([v edgeInsetsForLayoutRegion:lead].left - (w - safe.right - 30)) < 0.01, "a leading bar from right to left");
  CHECK([lead isEqual:[UIViewLayoutRegion layoutRegionForBarOnDirectionalEdge:NSDirectionalRectEdgeLeading extent:30]], "equal regions");
  v.semanticContentAttribute = UISemanticContentAttributeUnspecified;
  BOOL raised = NO;
  @try { [UIViewLayoutRegion layoutRegionForBarOnEdge:UIRectEdgeAll]; } @catch (NSException *e) { raised = YES; }
  CHECK(raised, "a bar on all edges");
  NSLog(@"done Regions");
}
- (NSArray<UIDragItem *> *)dragInteraction:(UIDragInteraction *)i itemsForBeginningSession:(id<UIDragSession>)s {
  return @[ [[UIDragItem alloc] initWithItemProvider:[[NSItemProvider alloc] initWithObject:[s locationInView:i.view].x < 150 ? @"left" : @"right"]] ];
}
- (BOOL)dropInteraction:(UIDropInteraction *)i canHandleSession:(id<UIDropSession>)s { return [s canLoadObjectsOfClass:[NSString class]]; }
- (UIDropProposal *)dropInteraction:(UIDropInteraction *)i sessionDidUpdate:(id<UIDropSession>)s { return [[UIDropProposal alloc] initWithDropOperation:UIDropOperationCopy]; }
- (void)dropInteraction:(UIDropInteraction *)i performDrop:(id<UIDropSession>)s {
  int x = (int)lround([s locationInView:i.view].x);
  [s loadObjectsOfClass:[NSString class] completion:^(NSArray *all) { self->_said.text = [NSString stringWithFormat:@"%@ dropped at %d", all.firstObject, x]; }];
}
@end

@interface Found : UITableViewController <UISearchResultsUpdating>
@end
@implementation Found {
  NSArray *_all, *_shown;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _shown = _all = @[ @"apple", @"pear", @"plum" ];
  [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"row"];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)_shown.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"row" forIndexPath:p];
  c.textLabel.text = _shown[(NSUInteger)p.row];
  return c;
}
- (void)updateSearchResultsForSearchController:(UISearchController *)s {
  [self loadViewIfNeeded];
  NSString *text = s.searchBar.text;
  _shown = text.length ? [_all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF CONTAINS %@", text]] : _all;
  [self.tableView reloadData];
}
@end
@interface SearchPage : Page
@end
@implementation SearchPage
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (self.childViewControllers.count) return;
  Found *found = [Found new];
  UISearchController *s = [[UISearchController alloc] initWithSearchResultsController:found];
  s.searchResultsUpdater = found, s.showsSearchResultsController = YES;
  UISearchContainerViewController *c = [[UISearchContainerViewController alloc] initWithSearchController:s];
  CHECK(c.searchController == s, "the container's search");
  [self addChildViewController:c];
  c.view.frame = CGRectMake(0, 100, self.view.bounds.size.width, 400);
  [self.view addSubview:c.view];
  [c didMoveToParentViewController:self];
  [self label:@"below the search" at:CGRectMake(20, 520, 300, 30)];
  NSLog(@"done Search");
}
@end

@interface GlyphPage : Page
@end
@implementation GlyphPage
- (void)viewDidLoad {
  [super viewDidLoad];
  UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(40, 40)];
  NSData *png = [r PNGDataWithActions:^(UIGraphicsImageRendererContext *c) {
    [UIColor.redColor setFill];
    [c fillRect:CGRectMake(0, 0, 40, 40)];
  }];
  NSAdaptiveImageGlyph *g = [[NSAdaptiveImageGlyph alloc] initWithImageContent:png];
  NSAdaptiveImageGlyph *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSAdaptiveImageGlyph class] fromData:[NSKeyedArchiver archivedDataWithRootObject:g requiringSecureCoding:YES error:NULL] error:NULL];
  CHECK([kept isEqual:g] && [kept.contentIdentifier isEqual:g.contentIdentifier] && g.contentIdentifier.length, "a glyph that was kept");
  UITextView *t = [[UITextView alloc] initWithFrame:CGRectMake(20, 100, 350, 100)];
  t.font = [UIFont systemFontOfSize:40], t.text = @"ab", t.accessibilityIdentifier = @"text";
  t.textContainerInset = UIEdgeInsetsZero, t.textContainer.lineFragmentPadding = 0;
  [self.view addSubview:t];
  UITextRange *start = [t textRangeFromPosition:t.beginningOfDocument toPosition:t.beginningOfDocument];
  [t insertAdaptiveImageGlyph:g replacementRange:start];
  CHECK([t.text isEqual:@"ab"], "a view that takes none");
  t.supportsAdaptiveImageGlyph = YES;
  [t insertAdaptiveImageGlyph:g replacementRange:start];
  CHECK([t.text isEqual:@"\uFFFCab"] && [[t.attributedText attribute:NSAdaptiveImageGlyphAttributeName atIndex:0 effectiveRange:NULL] isEqual:g], "inserted");
  CGRect a = [t caretRectForPosition:[t positionFromPosition:t.beginningOfDocument offset:1]];
  UIFont *f = t.font;
  CHECK(fabs(a.origin.x - (f.ascender - f.descender)) < 3, "as wide as the letters are high: %g", a.origin.x);
  UILabel *l = [self label:@"" at:CGRectMake(20, 220, 350, 60)];
  l.attributedText = [NSAttributedString attributedStringWithAdaptiveImageGlyph:g attributes:@{NSFontAttributeName : f}];
  NSLog(@"done Glyph");
}
@end

// Gives a PDF of two pages, of which the second shows.
@interface PaperPage : Page <UIScreenshotServiceDelegate>
@end
@implementation PaperPage {
  UILabel *_said;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  _said = [self label:@"no screenshot" at:CGRectMake(20, 100, 300, 30)];
  UIScreenshotService *s = self.view.window.windowScene.screenshotService;
  CHECK(s && s.windowScene == self.view.window.windowScene, "the scene's service");
  s.delegate = self;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(taken) name:UIApplicationUserDidTakeScreenshotNotification object:nil];
  NSLog(@"done Paper");
}
- (void)taken { _said.text = @"screenshot taken"; }
- (void)screenshotService:(UIScreenshotService *)s generatePDFRepresentationWithCompletion:(void (^)(NSData *, NSInteger, CGRect))completion {
  CGRect page = CGRectMake(0, 0, 200, 300);
  NSData *pdf = [[[UIGraphicsPDFRenderer alloc] initWithBounds:page] PDFDataWithActions:^(UIGraphicsPDFRendererContext *c) {
    for (int i = 0; i < 2; i++) {
      [c beginPage];
      [@"All of it" drawAtPoint:CGPointMake(20, 20) withAttributes:nil];
    }
  }];
  after(0.1, ^{ completion(pdf, 1, page); });
}
@end
