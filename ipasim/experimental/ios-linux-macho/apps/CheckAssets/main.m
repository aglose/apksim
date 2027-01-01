#import <UIKit/UIKit.h>

// A shelf of stickers: rows of pictures from the asset catalog, and notes on what the catalog says about them.
@interface ShelfViewController : UIViewController
@property (nonatomic, weak) IBOutlet UIImageView *mood, *heart;
@property (nonatomic, weak) IBOutlet UILabel *caption;
@end

@implementation ShelfViewController {
  UILabel *_notes;
  UIView *_swatch;
  CALayer *_edge;
}

- (UIImageView *)place:(NSString *)name at:(CGPoint)at {
  UIImageView *v = [[UIImageView alloc] initWithImage:[UIImage imageNamed:name]];
  v.frame = CGRectMake(at.x, at.y, 40, 40);
  v.isAccessibilityElement = YES;
  v.accessibilityLabel = name;
  [self.view addSubview:v];
  return v;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  // Every way of compression in two rows.
  NSArray *methods = @[ @"raw", @"rle", @"zip", @"lzvn", @"lzfse", @"palette", @"deepmap2", @"deepmap2-palette" ];
  [methods enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
    [self place:[@"Methods/" stringByAppendingString:name] at:CGPointMake(20 + (i % 4) * 60, 130 + (i / 4) * 60)];
  }];
  [self place:@"plain gray" at:CGPointMake(260, 130)];
  // The other kinds of pictures.
  NSArray *others = @[ @"flag", @"gray", @"photo", @"device", @"loose", @"shadow" ];
  [others enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
    [self place:name at:CGPointMake(20 + i * 60, 250)];
  }];
  // A picture with caps stretches in its middle.
  UIImageView *bubble = [self place:@"bubble" at:CGPointMake(20, 310)];
  bubble.frame = CGRectMake(20, 310, 200, 60);

  _swatch = [[UIView alloc] initWithFrame:CGRectMake(240, 310, 60, 60)];
  _swatch.backgroundColor = [UIColor colorNamed:@"Accent"];
  _swatch.isAccessibilityElement = YES;
  _swatch.accessibilityLabel = @"accent";
  [self.view addSubview:_swatch];

  // Drawn by the app rather than by an image view.
  UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(60, 60)];
  UIImage *drawn = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
    [[UIColor whiteColor] setFill];
    [context fillRect:CGRectMake(0, 0, 60, 60)];
    [[UIImage imageNamed:@"Methods/lzfse"] drawInRect:CGRectMake(10, 10, 40, 40)];
  }];
  UIImageView *copy = [[UIImageView alloc] initWithImage:drawn];
  copy.frame = CGRectMake(320, 310, 60, 60);
  copy.isAccessibilityElement = YES;
  copy.accessibilityLabel = @"drawn";
  [self.view addSubview:copy];

  _notes = [[UILabel alloc] initWithFrame:CGRectMake(20, 390, 353, 400)];
  _notes.numberOfLines = 0;
  _notes.font = [UIFont systemFontOfSize:15];
  [self.view addSubview:_notes];
  [self write];
}

static NSString *rgba(UIColor *color) {
  CGFloat r = 0, g = 0, b = 0, a = 0;
  [color getRed:&r green:&g blue:&b alpha:&a];
  return [NSString stringWithFormat:@"%.1f %.1f %.1f %.1f", r, g, b, a];
}

- (void)write {
  NSMutableArray *lines = [NSMutableArray array];
  void (^note)(NSString *, NSString *) = ^(NSString *what, NSString *value) {
    [lines addObject:[NSString stringWithFormat:@"%@: %@", what, value]];
  };
  UIImage *flag = [UIImage imageNamed:@"flag"];
  note(@"flag", [NSString stringWithFormat:@"%@ @%g", NSStringFromCGSize(flag.size), flag.scale]);
  note(@"flag.png", [UIImage imageNamed:@"flag.png"] ? @"found" : @"missing");
  UITraitCollection *once = [UITraitCollection traitCollectionWithDisplayScale:1];
  UIImage *small = [UIImage imageNamed:@"flag" inBundle:nil compatibleWithTraitCollection:once];
  note(@"flag at 1x", [NSString stringWithFormat:@"%@ @%g", NSStringFromCGSize(small.size), small.scale]);

  UIImage *bubble = [UIImage imageNamed:@"bubble"];
  note(@"bubble", [NSString stringWithFormat:@"%@ %@", NSStringFromUIEdgeInsets(bubble.capInsets),
                                             bubble.resizingMode == UIImageResizingModeStretch ? @"stretch" : @"tile"]);
  UIImage *shadow = [UIImage imageNamed:@"shadow"];
  note(@"shadow", NSStringFromUIEdgeInsets(shadow.alignmentRectInsets));
  note(@"modes", [NSString stringWithFormat:@"heart %ld, flag %ld", (long)[UIImage imageNamed:@"heart"].renderingMode,
                                            (long)flag.renderingMode]);

  UIColor *accent = [UIColor colorNamed:@"Accent"];
  UITraitCollection *light = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight];
  UITraitCollection *dark = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
  note(@"accent", [NSString stringWithFormat:@"%@ or %@", rgba([accent resolvedColorWithTraitCollection:light]),
                                             rgba([accent resolvedColorWithTraitCollection:dark])]);
  note(@"paper", rgba([UIColor colorNamed:@"Paper"]));

  NSDataAsset *data = [[NSDataAsset alloc] initWithName:@"stickers"];
  NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data.data options:0 error:NULL] : nil;
  note(@"data",
       [NSString stringWithFormat:@"%@ %@", data.typeIdentifier, [json[@"names"] componentsJoinedByString:@"+"]]);
  NSData *motto = [[NSDataAsset alloc] initWithName:@"motto"].data;
  note(@"motto", [[NSString alloc] initWithData:motto ?: [NSData data] encoding:NSUTF8StringEncoding]);

  BOOL none = ![UIImage imageNamed:@"nothing"] && ![UIColor colorNamed:@"nothing"] &&
              ![[NSDataAsset alloc] initWithName:@"nothing"] && ![UIImage imageNamed:@"Accent"] &&
              ![UIColor colorNamed:@"flag"];
  note(@"unknown names", none ? @"nil" : @"found?");
  note(@"nib", [NSString stringWithFormat:@"mood %@, heart %@", self.mood.image ? @"yes" : @"no",
                                          self.heart.image ? @"yes" : @"no"]);
  _notes.text = [lines componentsJoinedByString:@"\n"];
}

- (IBAction)lights:(UIButton *)sender {
  UIWindow *window = self.view.window;
  BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
  // The catalog forgets the pictures it has decoded, and has to find them again.
  [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidReceiveMemoryWarningNotification
                                                      object:UIApplication.sharedApplication];
  window.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
  self.caption.text = dark ? @"Day" : @"Night";
}
@end

@interface ShelfWindow : UIWindow
@end
@implementation ShelfWindow
@end
@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation SceneDelegate
- (UIWindow *)window {  // how a scene gets a window of a class of its own
  return _window = _window ?: [ShelfWindow new];
}
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)options {
  // The storyboard of the manifest has made the window.
  if (![self.window.rootViewController isKindOfClass:[ShelfViewController class]])
    NSLog(@"FAIL: no window from the storyboard");
  if (![self.window isKindOfClass:[ShelfWindow class]] || !self.window.windowScene) NSLog(@"FAIL: not the delegate's own window");
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation AppDelegate
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
