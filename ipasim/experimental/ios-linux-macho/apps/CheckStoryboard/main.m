#import "Trips.h"

// ---- Controls ----
@interface BadgeView : UIView
@property (nonatomic, copy) NSString *caption;
@property (nonatomic) BOOL caps;
@end
@implementation BadgeView {
  UILabel *_label;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) {
    _label = [[UILabel alloc] initWithFrame:self.bounds];
    _label.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_label];
  }
  return self;
}
- (void)awakeFromNib {
  [super awakeFromNib];
  _label.text = self.caps ? self.caption.uppercaseString : self.caption;  // runtime attributes are set by now
}
- (void)layoutSubviews {
  [super layoutSubviews];
  _label.frame = self.bounds;
}
@end

@interface ControlsViewController : UIViewController
@property (nonatomic, weak) IBOutlet UILabel *state;
@property (nonatomic, weak) IBOutlet BadgeView *badge;
@property (nonatomic, strong) IBOutletCollection(UILabel) NSArray<UILabel *> *stars;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *high;
@end
@implementation ControlsViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  NSArray *tags = [self.stars valueForKey:@"tag"];
  self.state.text = [NSString stringWithFormat:@"stars %@, corner %g, high %g", [tags componentsJoinedByString:@" "],
                                               self.badge.layer.cornerRadius, self.high.constant];
}
- (IBAction)changed:(UIControl *)sender {
  if ([sender isKindOfClass:[UISwitch class]]) self.state.text = ((UISwitch *)sender).on ? @"switch on" : @"switch off";
  else if ([sender isKindOfClass:[UISlider class]])
    self.state.text = [NSString stringWithFormat:@"slider %.0f", ((UISlider *)sender).value];
  else
    self.state.text =
        [NSString stringWithFormat:@"segment %ld", (long)((UISegmentedControl *)sender).selectedSegmentIndex];
}
- (IBAction)badgeTapped:(UITapGestureRecognizer *)tap {
  self.state.text = [NSString stringWithFormat:@"%lu taps", tap.numberOfTapsRequired];
}
@end

// ---- Photos: a collection view, its cells and headers are the storyboard's ----
@interface PhotoCell : UICollectionViewCell
@property (nonatomic, weak) IBOutlet UILabel *letter;
@end
@implementation PhotoCell
@end
@interface PhotoHeader : UICollectionReusableView
@property (nonatomic, weak) IBOutlet UILabel *heading;
@end
@implementation PhotoHeader
@end

@interface NoteViewController : UIViewController <UIPickerViewDataSource, UIPickerViewDelegate>
@property (nonatomic, copy) NSString *photo;
@property (nonatomic, weak) IBOutlet UITextView *words;
@property (nonatomic, weak) IBOutlet UIPickerView *size;
@end
@implementation NoteViewController {
  int _asked;
}
- (BOOL)mayGoBack {
  self.title = @"Asked first";
  return _asked++ > 0;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = [@"Photo " stringByAppendingString:self.photo];
  self.words.text =
      [NSString stringWithFormat:@"%@, %@, capitals %ld", self.words.text, self.words.editable ? @"editable" : @"fixed",
                                 (long)self.words.autocapitalizationType];
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)pickerView { return 1; }
- (NSInteger)pickerView:(UIPickerView *)pickerView numberOfRowsInComponent:(NSInteger)component { return 3; }
- (NSString *)pickerView:(UIPickerView *)pickerView titleForRow:(NSInteger)row forComponent:(NSInteger)component {
  return @[ @"Small", @"Medium", @"Large" ][row];
}
@end

// The usual way to keep a page from being left with the back button: the navigation controller is its bar's delegate.
@implementation UINavigationController (Asking)
- (BOOL)navigationBar:(UINavigationBar *)bar shouldPopItem:(UINavigationItem *)item {
  if (self.viewControllers.count < bar.items.count) return YES;  // popped by code
  NoteViewController *note = (NoteViewController *)self.topViewController;
  if (![note isKindOfClass:[NoteViewController class]] || [note mayGoBack])
    dispatch_async(dispatch_get_main_queue(), ^{ [self popViewControllerAnimated:YES]; });
  return NO;
}
@end

@interface PhotosViewController : UICollectionViewController
@end
@implementation PhotosViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  // The storyboard has the collection as the scene's view; what is tied to the view's edges stands still over it anyway.
  UIButton *count = [UIButton buttonWithType:UIButtonTypeCustom];
  [count setTitle:@"7 photos" forState:UIControlStateNormal];
  [count setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
  [count addTarget:self action:@selector(countAgain) forControlEvents:UIControlEventTouchUpInside];
  count.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:count];
  [NSLayoutConstraint activateConstraints:@[
    [count.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20],
    [count.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-200],
  ]];
  self.collectionView.contentInset = UIEdgeInsetsMake(0, 0, 700, 0);
}
- (void)countAgain {
  if (getenv("CHECK_STORYBOARD_HANG")) [NSThread sleepForTimeInterval:36];  // on the main thread, as an app that hangs
}
- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)view { return 2; }
- (NSInteger)collectionView:(UICollectionView *)view numberOfItemsInSection:(NSInteger)section {
  return section ? 2 : 5;
}
static NSString *letter(NSIndexPath *path) {
  return [NSString stringWithFormat:@"%c", (char)('A' + path.section * 5 + path.item)];
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)path {
  PhotoCell *cell = [view dequeueReusableCellWithReuseIdentifier:@"photo" forIndexPath:path];
  cell.letter.text = letter(path);
  return cell;
}
- (UICollectionReusableView *)collectionView:(UICollectionView *)view
           viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)path {
  PhotoHeader *header = [view dequeueReusableSupplementaryViewOfKind:kind
                                                 withReuseIdentifier:@"heading"
                                                        forIndexPath:path];
  header.heading.text = path.section ? @"Older" : @"This week";
  return header;
}
- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
  NoteViewController *note = segue.destinationViewController;
  note.photo = letter([self.collectionView indexPathForCell:sender]);
}
@end

// ---- Settings: the rows are the storyboard's ----
@interface SettingsViewController : UITableViewController
@property (nonatomic, strong) IBOutlet UIView *banner;
@property (nonatomic, weak) IBOutlet UILabel *bannerLabel;
@end
@implementation SettingsViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  NSArray *top = [[NSBundle mainBundle] loadNibNamed:@"Banner" owner:self options:nil];
  self.bannerLabel.text =
      [NSString stringWithFormat:@"%lu object, %@", top.count, top.firstObject == self.banner ? @"the banner" : @"?"];
  self.tableView.tableHeaderView = self.banner;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  if (indexPath.section == 1)
    [self presentViewController:[[HelpViewController alloc] init] animated:YES completion:nil];
  else self.bannerLabel.text = [NSString stringWithFormat:@"row %ld", (long)indexPath.row];
}
@end

@interface OwnWindow : UIWindow
@end
@implementation OwnWindow
@end
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
// What a nib of tab items decodes to. Each thing that is wrong is said; "ok" only when nothing was.
static void check_tab_items(UITabBarController *tabs) {
  // A nib comes out of an archive as it went in.
  NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
  [archiver encodeObject:[UINib nibWithNibName:@"TabItems" bundle:nil] forKey:@"nib"];
  NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:NULL];
  unarchiver.requiresSecureCoding = NO;
  NSArray *items = [[unarchiver decodeObjectForKey:@"nib"] instantiateWithOwner:nil options:nil];
  if (items.count != 3) {
    NSLog(@"FAIL: %lu tab items in the nib", (unsigned long)items.count);
    return;
  }
  __block BOOL good = YES;
  void (^expect)(BOOL, NSString *) = ^(BOOL holds, NSString *what) {
    if (!holds) good = NO, NSLog(@"FAIL: tab items: %@", what);
  };
  UITabBarItem *named = items[0], *symbol = items[1], *system = items[2];
  expect(named.tag == 1 && [named.title isEqualToString:@"Named"], @"title and tag");
  expect(named.image.size.width == 25 && named.image.renderingMode == UIImageRenderingModeAlwaysTemplate, @"named image");
  expect(named.selectedImage.size.width == 30, @"named selected image");
  expect(named.landscapeImagePhone.size.width == 20 && named.largeContentSizeImage.size.width == 20, @"other images");
  expect(UIEdgeInsetsEqualToEdgeInsets(named.imageInsets, UIEdgeInsetsMake(6, 0, -6, 0)), @"image insets");
  expect(UIEdgeInsetsEqualToEdgeInsets(named.landscapeImagePhoneInsets, UIEdgeInsetsMake(1, 2, 3, 4)), @"landscape insets");
  expect(named.titlePositionAdjustment.horizontal == 2 && named.titlePositionAdjustment.vertical == -3, @"title offset");
  expect([named.badgeValue isEqualToString:@"7"] && [named.badgeColor isEqual:UIColor.systemGreenColor], @"badge");
  expect(symbol.image.isSymbolImage && symbol.selectedImage.isSymbolImage && ![symbol.image isEqual:symbol.selectedImage],
         @"symbol images");
  expect(system.tag == 3 && [system.title isEqualToString:@"Search"] && system.image != nil, @"system item");
  UITabBarItem *settings = tabs.viewControllers.lastObject.tabBarItem;
  expect(settings.image && settings.selectedImage && ![settings.image isEqual:settings.selectedImage],
         @"the storyboard's selected image");
  if (good) NSLog(@"tab items: ok");
}

@implementation AppDelegate
- (UIWindow *)window { return _window = _window ?: [OwnWindow new]; }  // how an app gets a window of a class of its own
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  if (![self.window isKindOfClass:[OwnWindow class]]) NSLog(@"FAIL: not the delegate's own window");
  UITabBarController *tabs = (UITabBarController *)self.window.rootViewController;  // made from the storyboard already
  if (![tabs isKindOfClass:[UITabBarController class]] || tabs.viewControllers.count != 4)
    NSLog(@"FAIL: no storyboard");
  else check_tab_items(tabs);
  // The kit's own words, as many apps take them
  NSLog(@"the kit says %@, %@", [[NSBundle bundleForClass:UIButton.class] localizedStringForKey:@"Done" value:@"" table:nil],
        [[NSBundle bundleWithIdentifier:@"com.apple.UIKit"] localizedStringForKey:@"Cancel" value:nil table:nil]);
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
