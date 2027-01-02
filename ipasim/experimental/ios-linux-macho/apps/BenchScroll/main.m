// 5,000-row UITableView benchmark with high-res thumbnails, SF Symbols, System Material bar, and Liquid Glass pill.
// URL scheme: benchscroll://mode/plain | benchscroll://mode/material | benchscroll://mode/glass
#import <UIKit/UIKit.h>

static const NSInteger kRowCount = 5000;

@interface BenchCell : UITableViewCell
@property(nonatomic, strong) UIImageView *thumb;
@property(nonatomic, strong) UILabel *titleLbl;
@property(nonatomic, strong) UILabel *subLbl;
@property(nonatomic, strong) UIImageView *icon;
@end

@implementation BenchCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
  if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
    _thumb = [[UIImageView alloc] initWithFrame:CGRectMake(16, 10, 44, 44)];
    _thumb.layer.cornerRadius = 8;
    _thumb.clipsToBounds = YES;
    _thumb.contentMode = UIViewContentModeScaleAspectFill;
    [self.contentView addSubview:_thumb];

    _titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(72, 11, 260, 21)];
    _titleLbl.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [self.contentView addSubview:_titleLbl];

    _subLbl = [[UILabel alloc] initWithFrame:CGRectMake(72, 34, 260, 18)];
    _subLbl.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
    _subLbl.textColor = [UIColor secondaryLabelColor];
    [self.contentView addSubview:_subLbl];

    _icon = [[UIImageView alloc] initWithFrame:CGRectMake(346, 20, 24, 24)];
    _icon.contentMode = UIViewContentModeCenter;
    [self.contentView addSubview:_icon];
  }
  return self;
}
@end

@interface BenchViewController : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, strong) UITableView *table;
@property(nonatomic, strong) UIVisualEffectView *headerBar;
@property(nonatomic, strong) UIVisualEffectView *glassPill;
@property(nonatomic, strong) NSArray<UIImage *> *thumbs;
@property(nonatomic, strong) NSArray<UIImage *> *icons;
- (void)setMode:(NSString *)mode;
@end

@implementation BenchViewController
static UIImage *makeHiResThumb(UIColor *a, UIColor *b) {
  // 320x320 bitmap drawn into 44x44 cells -> exercises scaled-image cache during scroll.
  UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
  fmt.scale = 1.0;
  UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(320, 320) format:fmt];
  return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
    [a setFill];
    [ctx fillRect:CGRectMake(0, 0, 320, 160)];
    [b setFill];
    [ctx fillRect:CGRectMake(0, 160, 320, 160)];
    [[UIColor colorWithWhite:1 alpha:0.35] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(60, 60, 200, 200)] fill];
  }];
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor systemBackgroundColor];

  _thumbs = @[
    makeHiResThumb(UIColor.systemRedColor, UIColor.systemOrangeColor),
    makeHiResThumb(UIColor.systemBlueColor, UIColor.systemTealColor),
    makeHiResThumb(UIColor.systemGreenColor, UIColor.systemMintColor),
    makeHiResThumb(UIColor.systemPurpleColor, UIColor.systemPinkColor),
  ];
  UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightMedium];
  _icons = @[
    [UIImage systemImageNamed:@"star.fill" withConfiguration:cfg],
    [UIImage systemImageNamed:@"heart.fill" withConfiguration:cfg],
    [UIImage systemImageNamed:@"bell.badge" withConfiguration:cfg],
    [UIImage systemImageNamed:@"chevron.right" withConfiguration:cfg],
  ];

  _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
  _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _table.rowHeight = 64;
  _table.dataSource = self;
  _table.delegate = self;
  [_table registerClass:[BenchCell class] forCellReuseIdentifier:@"cell"];
  [self.view addSubview:_table];

  CGFloat w = self.view.bounds.size.width;
  _headerBar = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
  _headerBar.frame = CGRectMake(0, 0, w, 100);
  UILabel *hdr = [[UILabel alloc] initWithFrame:CGRectMake(16, 56, w - 32, 32)];
  hdr.text = @"5,000 Rows Benchmark";
  hdr.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
  [_headerBar.contentView addSubview:hdr];
  [self.view addSubview:_headerBar];

  _glassPill = [[UIVisualEffectView alloc] initWithEffect:[UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular]];
  _glassPill.frame = CGRectMake((w - 220) / 2, self.view.bounds.size.height - 94, 220, 48);
  _glassPill.layer.cornerRadius = 24;
  _glassPill.clipsToBounds = YES;
  UILabel *pillLbl = [[UILabel alloc] initWithFrame:_glassPill.bounds];
  pillLbl.text = @"Liquid Glass Bar";
  pillLbl.textAlignment = NSTextAlignmentCenter;
  pillLbl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
  [_glassPill.contentView addSubview:pillLbl];
  [self.view addSubview:_glassPill];
}

- (void)setMode:(NSString *)mode {
  if ([mode isEqualToString:@"plain"]) {
    _headerBar.hidden = YES;
    _glassPill.hidden = YES;
  } else if ([mode isEqualToString:@"material"]) {
    _headerBar.hidden = NO;
    _glassPill.hidden = YES;
  } else {
    _headerBar.hidden = NO;
    _glassPill.hidden = NO;
    _glassPill.effect = [UIGlassEffect effectWithStyle:[mode isEqualToString:@"clear"] ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
  }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  (void)tableView; (void)section;
  return kRowCount;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  BenchCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell" forIndexPath:indexPath];
  NSInteger row = indexPath.row;
  cell.thumb.image = _thumbs[row % _thumbs.count];
  cell.titleLbl.text = [NSString stringWithFormat:@"Item #%ld", (long)row];
  cell.subLbl.text = [NSString stringWithFormat:@"Row %04ld · %.2f pt", (long)row, (double)row * 64.0];
  cell.icon.image = _icons[row % _icons.count];
  return cell;
}
@end

@interface BenchAppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@property(nonatomic, strong) BenchViewController *root;
@end

@implementation BenchAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  (void)application; (void)launchOptions;
  _window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  _root = [BenchViewController new];
  _window.rootViewController = _root;
  [_window makeKeyAndVisible];
  return YES;
}
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
  (void)app; (void)options;
  if ([url.host isEqualToString:@"mode"] && url.path.length > 1) {
    [_root setMode:[url.path substringFromIndex:1]];
    return YES;
  }
  return NO;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([BenchAppDelegate class]));
  }
}
