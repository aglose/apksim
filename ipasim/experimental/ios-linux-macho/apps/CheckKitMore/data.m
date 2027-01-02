// Update links, groups of images, and the reader.
#import "more.h"

@interface UpdatesPage : Page
@end
@implementation UpdatesPage {
  UIUpdateLink *_link, *_other;
  UIView *_box;
  int _seen;
  NSMutableArray *_order;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  _box = [[UIView alloc] initWithFrame:CGRectMake(40, 120, 60, 60)];
  _box.backgroundColor = hue(0.1);
  [self.view addSubview:_box];
  _order = [NSMutableArray array];
  __weak UpdatesPage *weak = self;
  CHECK([UIUpdateInfo currentUpdateInfoForView:self.view] == nil, "no update now");
  UIView *away = [UIView new];
  _other = [UIUpdateLink updateLinkForView:away actionHandler:^(UIUpdateLink *l, UIUpdateInfo *i) { say(@"FAIL a view that is not shown"); }];
  _link = [UIUpdateLink updateLinkForView:self.view];
  CHECK(_link.enabled && !_link.requiresContinuousUpdates, "as documented at first");
  void (^at)(UIUpdateActionPhase *, NSString *) = ^(UIUpdateActionPhase *phase, NSString *name) {
    [self->_link addActionToPhase:phase handler:^(UIUpdateLink *l, UIUpdateInfo *i) { [weak hear:name info:i]; }];
  };
  at(UIUpdateActionPhase.afterUpdateComplete, @"complete");
  at(UIUpdateActionPhase.beforeCATransactionCommit, @"commit");
  at(UIUpdateActionPhase.afterCATransactionCommit, @"committed");
  at(UIUpdateActionPhase.afterUpdateScheduled, @"scheduled");
  [_link addActionWithTarget:self selector:@selector(moved:info:)];
  after(0.3, ^{ [self quiet]; });
}
- (void)hear:(NSString *)name info:(UIUpdateInfo *)info {
  [_order addObject:name];
  if (!info || fabs(info.modelTime - CACurrentMediaTime()) > 0.5 || info.estimatedPresentationTime <= info.modelTime) say(@"FAIL the times of an update");
}
- (void)moved:(UIUpdateLink *)link info:(UIUpdateInfo *)info {
  [_order addObject:@"links"];
  _seen++;
}
- (void)quiet {
  int was = _seen;
  after(0.3, ^{
    CHECK(self->_seen <= was + 1, "quiet without a change (%d)", self->_seen - was);
    [self->_order removeAllObjects];
    self->_box.center = CGPointMake(100, 200);
    after(0.1, ^{ [self changed]; });
  });
}
- (void)changed {
  NSString *order = [_order componentsJoinedByString:@" "];
  CHECK([order hasPrefix:@"scheduled links commit committed complete"], "the phases of a change (%@)", order);
  _link.requiresContinuousUpdates = YES;
  int was = _seen;
  after(0.5, ^{
    CHECK(self->_seen > was + 10, "goes on (%d)", self->_seen - was);
    self->_link.enabled = NO;
    int then = self->_seen;
    after(0.2, ^{
      CHECK(self->_seen <= then + 1, "off");
      say(@"done Updates");
    });
  });
}
@end

static UIImage *square(double h, double side) {
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
  f.scale = 1;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [[UIColor colorWithHue:h saturation:1 brightness:1 alpha:1] setFill];
    [c fillRect:CGRectMake(0, 0, side, side)];
  }];
}
@interface AssetPage : Page
@end
@implementation AssetPage
- (void)viewDidLoad {
  [super viewDidLoad];
  UIImage *red = square(0, 40), *blue = square(2 / 3.0, 40);
  CHECK(red.imageAsset == nil, "an image alone has no group");
  UIImageAsset *asset = [UIImageAsset new];
  UITraitCollection *light = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight];
  UITraitCollection *dark = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
  [asset registerImage:red withTraitCollection:light];
  [asset registerImage:blue withTraitCollection:dark];
  CHECK([[asset imageWithTraitCollection:light] isEqual:red] && [[asset imageWithTraitCollection:dark] isEqual:blue], "each for its own");
  CHECK(red.imageAsset == asset, "it knows its group");
  UIImageView *view = [[UIImageView alloc] initWithImage:red];
  view.frame = CGRectMake(40, 100, 40, 40);
  UIImageView *night = [[UIImageView alloc] initWithImage:[asset imageWithTraitCollection:light]];
  night.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  night.frame = CGRectMake(100, 100, 40, 40);
  [self.view addSubview:view];
  [self.view addSubview:night];
  [asset unregisterImageWithTraitCollection:light];
  CHECK([[asset imageWithTraitCollection:light] isEqual:blue], "the best that is left");
  [asset registerImage:red withTraitCollection:light];
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:asset requiringSecureCoding:NO error:nil];
  UIImageAsset *copy = [NSKeyedUnarchiver unarchivedObjectOfClass:UIImageAsset.class fromData:data error:nil];
  CHECK([copy imageWithTraitCollection:dark].size.width == 40, "archived");

  UIImageReaderConfiguration *how = [UIImageReaderConfiguration new];
  how.preferredThumbnailSize = CGSizeMake(20, 30);
  how.pixelsPerInch = 144;
  UIImageReader *reader = [UIImageReader readerWithConfiguration:how];
  how.pixelsPerInch = 0;
  NSData *png = UIImagePNGRepresentation(red);
  UIImage *small = [reader imageWithData:png];
  CHECK(small.scale == 2 && small.size.width == 10 && small.size.height == 10, "a small one (%g %g)", small.scale, small.size.width);
  CHECK([UIImageReader.defaultReader imageWithData:png].size.width == 40, "as it is");
  CHECK([UIImageReader.defaultReader imageWithData:[NSData dataWithBytes:"no" length:2]] == nil, "not an image");
  NSURL *file = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"red.png"];
  [png writeToURL:file atomically:YES];
  [UIImageReader.defaultReader imageWithContentsOfFileURL:file completion:^(UIImage *i) {
    CHECK(i.size.width == 40, "from a file");
    say(@"done Asset");
  }];
}
@end
