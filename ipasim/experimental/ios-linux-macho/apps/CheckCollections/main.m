#import "Check.h"
#import <objc/runtime.h>

int checks, failures;
static UIWindow *window;
void report(BOOL ok, const char *file, int line, const char *what, NSString *detail) {
  checks++;
  if (ok) return;
  failures++;
  const char *name = strrchr(file, '/');
  printf("FAIL %s:%d %s: %s\n", name ? name + 1 : file, line, what, detail.UTF8String);
}
BOOL same(id a, id b) { return a == b || [a isEqual:b]; }

@implementation Cell
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _label = [[UILabel alloc] initWithFrame:self.bounds];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.contentView addSubview:_label];
  }
  return self;
}
- (void)prepareForReuse {
  [super prepareForReuse];
  _reused++;
}
@end
@implementation SizedCell {
  NSLayoutConstraint *_width, *_height;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    UIView *v = [[UIView alloc] init];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:v];
    _width = [v.widthAnchor constraintEqualToConstant:10];
    _height = [v.heightAnchor constraintEqualToConstant:10];
    _height.priority = UILayoutPriorityRequired - 1;  // the layout may give more
    [NSLayoutConstraint activateConstraints:@[
      _width, _height, [v.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor],
      [v.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor],
      [v.topAnchor constraintEqualToAnchor:self.contentView.topAnchor],
      [v.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor]
    ]];
  }
  return self;
}
- (void)wantWidth:(double)width height:(double)height {
  _width.active = width > 0;
  _width.constant = width;
  _height.constant = height;
}
@end
@implementation Header
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _label = [[UILabel alloc] initWithFrame:self.bounds];
    _label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_label];
  }
  return self;
}
@end

NSString *path(NSIndexPath *p) { return p ? F(@"%ld.%ld", (long)p.section, (long)p.item) : @"none"; }
NSString *paths(NSArray<NSIndexPath *> *all) {
  NSMutableArray *s = [NSMutableArray array];
  for (NSIndexPath *p in [all sortedArrayUsingSelector:@selector(compare:)]) [s addObject:path(p)];
  return [s componentsJoinedByString:@" "];
}

@implementation Source
+ (instancetype)counts:(NSArray<NSNumber *> *)counts {
  Source *s = [[self alloc] init];
  s.cellIdentifier = @"cell";
  s.sections = [NSMutableArray array];
  for (NSUInteger i = 0; i < counts.count; i++) {
    NSMutableArray *items = [NSMutableArray array];
    for (int n = 0; n < counts[i].intValue; n++) [items addObject:F(@"%c%d", (char)('a' + i), n)];
    [s.sections addObject:items];
  }
  return s;
}
- (NSArray<NSString *> *)take {
  NSArray *all = [_log copy];
  [_log removeAllObjects];
  return all;
}
- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)v { return _sections.count; }
- (NSInteger)collectionView:(UICollectionView *)v numberOfItemsInSection:(NSInteger)s { return _sections[s].count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)v cellForItemAtIndexPath:(NSIndexPath *)p {
  UICollectionViewCell *c = [v dequeueReusableCellWithReuseIdentifier:_cellIdentifier forIndexPath:p];
  NSString *text = _sections[p.section][p.item];
  if ([c isKindOfClass:[Cell class]]) ((Cell *)c).label.text = text;
  c.accessibilityIdentifier = text;
  if (_dress) _dress(c, p);
  [_log addObject:F(@"cell %@", text)];
  return c;
}
- (UICollectionReusableView *)collectionView:(UICollectionView *)v viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)p {
  Header *h = [v dequeueReusableSupplementaryViewOfKind:kind withReuseIdentifier:@"header" forIndexPath:p];
  h.label.text = F(@"%@ %ld", kind, (long)p.section);
  [_log addObject:F(@"view %ld", (long)p.section)];
  return h;
}
- (BOOL)collectionView:(UICollectionView *)v canMoveItemAtIndexPath:(NSIndexPath *)p { return _movable; }
- (void)collectionView:(UICollectionView *)v moveItemAtIndexPath:(NSIndexPath *)a toIndexPath:(NSIndexPath *)b {
  NSString *text = _sections[a.section][a.item];
  [_sections[a.section] removeObjectAtIndex:a.item];
  [_sections[b.section] insertObject:text atIndex:b.item];
  [_log addObject:F(@"moved %@ to %@", path(a), path(b))];
}
#define TOLD(name, text) - (void)collectionView:(UICollectionView *)v name:(NSIndexPath *)p { \
    [_log addObject:F(@text " %@", path(p))]; }
#define ASKED(name, text) - (BOOL)collectionView:(UICollectionView *)v name:(NSIndexPath *)p { \
    [_log addObject:F(@text " %@", path(p))]; \
    return YES; }
ASKED(shouldHighlightItemAtIndexPath, "may light")
TOLD(didHighlightItemAtIndexPath, "lit")
TOLD(didUnhighlightItemAtIndexPath, "unlit")
ASKED(shouldSelectItemAtIndexPath, "may select")
ASKED(shouldDeselectItemAtIndexPath, "may deselect")
TOLD(didSelectItemAtIndexPath, "selected")
TOLD(didDeselectItemAtIndexPath, "deselected")
- (void)collectionView:(UICollectionView *)v
       willDisplayCell:(UICollectionViewCell *)c
    forItemAtIndexPath:(NSIndexPath *)p {
  [_log addObject:F(@"will show %@", path(p))];
}
- (void)collectionView:(UICollectionView *)v didEndDisplayingCell:(UICollectionViewCell *)c
    forItemAtIndexPath:(NSIndexPath *)p {
  [_log addObject:F(@"gone %@", path(p))];
}
- (CGSize)collectionView:(UICollectionView *)v
                    layout:(UICollectionViewLayout *)l
    sizeForItemAtIndexPath:(NSIndexPath *)p {
  return _size ? _size(p) : ((UICollectionViewFlowLayout *)l).itemSize;
}
@end

UICollectionView *grid(UICollectionViewLayout *layout, CGRect frame, Source *source) {
  UICollectionView *v = [[UICollectionView alloc] initWithFrame:frame collectionViewLayout:layout];
  v.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  [v registerClass:[Cell class] forCellWithReuseIdentifier:@"cell"];
  [v registerClass:[SizedCell class] forCellWithReuseIdentifier:@"sized"];
  for (NSString *kind in @[ UICollectionElementKindSectionHeader, UICollectionElementKindSectionFooter ])
    [v registerClass:[Header class] forSupplementaryViewOfKind:kind withReuseIdentifier:@"header"];
  v.dataSource = source;
  v.delegate = source;
  objc_setAssociatedObject(v, "source", source, OBJC_ASSOCIATION_RETAIN);  // the view does not keep it
  [window.rootViewController.view addSubview:v];
  [v layoutIfNeeded];
  return v;
}
void done(UICollectionView *view) { [view removeFromSuperview]; }
CGRect at(UICollectionView *v, NSInteger s, NSInteger i) {
  return [v layoutAttributesForItemAtIndexPath:P(s, i)].frame;
}
NSArray<NSString *> *shown(UICollectionView *v) {
  NSMutableArray *all = [NSMutableArray array];
  for (NSIndexPath *p in [v.indexPathsForVisibleItems sortedArrayUsingSelector:@selector(compare:)])
    [all addObject:((Cell *)[v cellForItemAtIndexPath:p]).label.text ?: @"?"];
  return all;
}

static void area(const char *name, void (*run)(void)) {
  int before = checks, bad = failures;
  @try {
    run();
  } @catch (NSException *e) {
    report(NO, name, 0, "threw", F(@"%@: %@", e.name, e.reason));
  }
  printf("%s %s (%d checks)\n", failures == bad ? "PASS" : "FAILED", name, checks - before);
  fflush(stdout);
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  window = self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  window.rootViewController = [[UIViewController alloc] init];
  [window makeKeyAndVisible];
  dispatch_async(dispatch_get_main_queue(), ^{
    [UIView setAnimationsEnabled:NO];
    area("snapshot", check_snapshot);
    area("flow", check_flow);
    area("view", check_view);
    area("updates", check_updates);
    area("layouts", check_layouts);
    area("compositional", check_compositional);
    area("diffable", check_diffable);
    area("lists", check_lists);
    [UIView setAnimationsEnabled:YES];
    printf("%d checks, %d failed\n", checks, failures);
    fflush(stdout);
    window.rootViewController = [[Demos alloc] init];
  });
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
