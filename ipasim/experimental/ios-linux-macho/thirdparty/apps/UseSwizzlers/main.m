// Four libraries that swizzle UIKit or ask its objects for private things, in one app: IQKeyboardManager, DZNEmptyDataSet,
// FDFullscreenPopGesture and FDTemplateLayoutCell. Each screen uses one as its README shows.
#import <DZNEmptyDataSet/UIScrollView+EmptyDataSet.h>
#import <FDFullscreenPopGesture/UINavigationController+FDFullscreenPopGesture.h>
#import <IQKeyboardManager/IQKeyboardManager.h>
#import <IQKeyboardManager/IQKeyboardReturnKeyHandler.h>
#import <IQKeyboardManager/IQTextView.h>
#import <UIKit/UIKit.h>
#import <UITableView+FDTemplateLayoutCell/UITableView+FDTemplateLayoutCell.h>

// ---- IQKeyboardManager: a long form, whose lower fields the keyboard would cover ----
@interface FormViewController : UIViewController <UITextFieldDelegate>
@end
@implementation FormViewController {
  IQKeyboardReturnKeyHandler *_returns;
  UILabel *_state;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Form";
  self.view.backgroundColor = UIColor.whiteColor;
  CGFloat w = self.view.bounds.size.width, y = 100;
  _state = [[UILabel alloc] initWithFrame:CGRectMake(16, y, w - 32, 24)];
  _state.text = @"nothing sent";
  [self.view addSubview:_state];
  for (NSString *name in @[ @"First name", @"Last name", @"Street", @"City", @"Phone", @"Email" ]) {
    y += 44;
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(16, y, w - 32, 34)];
    f.borderStyle = UITextBorderStyleRoundedRect;
    f.placeholder = name;
    f.delegate = self;
    if ([name isEqual:@"Phone"]) f.keyboardType = UIKeyboardTypePhonePad;
    [self.view addSubview:f];
  }
  IQTextView *notes = [[IQTextView alloc] initWithFrame:CGRectMake(16, y + 180, w - 32, 90)];
  notes.placeholder = @"Notes for the driver";
  notes.font = [UIFont systemFontOfSize:17];
  notes.layer.borderWidth = 1;
  notes.layer.borderColor = UIColor.lightGrayColor.CGColor;
  [self.view addSubview:notes];
  _returns = [[IQKeyboardReturnKeyHandler alloc] initWithViewController:self];
  _returns.lastTextFieldReturnKeyType = UIReturnKeyDone;
  _returns.delegate = (id)self;
}
// The return key handler, which is the fields' delegate, hands on only this one: iOS prefers it to the one without a reason.
- (void)textFieldDidEndEditing:(UITextField *)f reason:(UITextFieldDidEndEditingReason)reason {
  if (f.text.length) _state.text = [@"kept " stringByAppendingString:f.text];
}
@end

// ---- DZNEmptyDataSet: a table without rows says so ----
@interface EmptyViewController : UITableViewController <DZNEmptyDataSetSource, DZNEmptyDataSetDelegate>
@end
@implementation EmptyViewController {
  NSMutableArray *_photos;
  BOOL _loading;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Photos";
  _photos = [NSMutableArray array];
  self.tableView.emptyDataSetSource = self;
  self.tableView.emptyDataSetDelegate = self;
  self.tableView.tableFooterView = [UIView new];
  [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"photo"];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Clear" style:UIBarButtonItemStylePlain
                                                                           target:self action:@selector(clear)];
}
- (void)clear {
  [_photos removeAllObjects];
  [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _photos.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"photo" forIndexPath:p];
  cell.textLabel.text = _photos[p.row];
  return cell;
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)p { return YES; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)p {
  [_photos removeObjectAtIndex:p.row];
  [t beginUpdates];
  [t deleteRowsAtIndexPaths:@[ p ] withRowAnimation:UITableViewRowAnimationAutomatic];
  [t endUpdates];
}
- (UIImage *)imageForEmptyDataSet:(UIScrollView *)s {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(80, 60), NO, 0);
  [UIColor.blackColor setFill];
  [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 80, 60) cornerRadius:12] fill];
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return i;
}
- (UIColor *)imageTintColorForEmptyDataSet:(UIScrollView *)s { return UIColor.orangeColor; }
- (NSAttributedString *)titleForEmptyDataSet:(UIScrollView *)s {
  return [[NSAttributedString alloc] initWithString:_loading ? @"Loading" : @"Please Allow Photo Access"
                                         attributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:18],
                                                      NSForegroundColorAttributeName : UIColor.darkGrayColor}];
}
- (NSAttributedString *)descriptionForEmptyDataSet:(UIScrollView *)s {
  NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
  p.lineBreakMode = NSLineBreakByWordWrapping;
  p.alignment = NSTextAlignmentCenter;
  return [[NSAttributedString alloc]
      initWithString:@"This allows you to share photos from your library and save photos to your camera roll."
          attributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:14], NSForegroundColorAttributeName : UIColor.lightGrayColor,
                       NSParagraphStyleAttributeName : p}];
}
- (NSAttributedString *)buttonTitleForEmptyDataSet:(UIScrollView *)s forState:(UIControlState)state {
  return [[NSAttributedString alloc] initWithString:@"Continue" attributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:17]}];
}
- (UIColor *)backgroundColorForEmptyDataSet:(UIScrollView *)s { return [UIColor colorWithRed:0.9 green:0.95 blue:1 alpha:1]; }
- (CGFloat)verticalOffsetForEmptyDataSet:(UIScrollView *)s { return -40; }
- (CGFloat)spaceHeightForEmptyDataSet:(UIScrollView *)s { return 20; }
- (void)emptyDataSet:(UIScrollView *)s didTapView:(UIView *)v { NSLog(@"tapped the empty view"); }
- (void)emptyDataSet:(UIScrollView *)s didTapButton:(UIButton *)b {
  _loading = YES;
  [s reloadEmptyDataSet];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
    self->_loading = NO;
    [self->_photos addObjectsFromArray:@[ @"Beach", @"Harbour" ]];
    [self.tableView reloadData];
  });
}
- (void)emptyDataSetDidDisappear:(UIScrollView *)s { NSLog(@"empty view gone, scrolls: %d", s.scrollEnabled); }
@end

// ---- FDTemplateLayoutCell: heights measured with a cell that is never shown ----
@interface FeedCell : UITableViewCell
@property(nonatomic, strong) UILabel *name, *body;
@end
@implementation FeedCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
  if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
  _name = [UILabel new];
  _name.font = [UIFont boldSystemFontOfSize:15];
  _body = [UILabel new];
  _body.numberOfLines = 0;
  _body.font = [UIFont systemFontOfSize:14];
  NSDictionary *v = @{@"name" : _name, @"body" : _body};
  for (UIView *each in v.allValues) {
    each.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:each];
    [self.contentView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-12-[each]-12-|" options:0 metrics:nil
                                                                               views:@{@"each" : each}]];
  }
  [self.contentView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-10-[name]-6-[body]-10-|" options:0 metrics:nil
                                                                             views:v]];
  return self;
}
@end
@interface FeedViewController : UITableViewController
@end
@implementation FeedViewController {
  NSMutableArray<NSString *> *_posts;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Feed";
  _posts = [NSMutableArray array];
  for (int i = 0; i < 30; i++) {
    NSMutableString *s = [NSMutableString string];
    for (int k = 0; k <= i % 5; k++) [s appendString:@"Swallows fly low before the rain, and the harbour smells of tar. "];
    [_posts addObject:s];
  }
  self.tableView.fd_debugLogEnabled = NO;
  [self.tableView registerClass:[FeedCell class] forCellReuseIdentifier:@"feed"];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self
                                                                                         action:@selector(add)];
}
- (void)add {
  [_posts insertObject:@"New" atIndex:0];
  [self.tableView insertRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:0 inSection:0] ]
                        withRowAnimation:UITableViewRowAnimationAutomatic];
}
- (void)fill:(FeedCell *)cell at:(NSIndexPath *)p {
  cell.name.text = [NSString stringWithFormat:@"Post %d", (int)(_posts.count - p.row)];
  cell.body.text = _posts[p.row];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _posts.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  FeedCell *cell = [t dequeueReusableCellWithIdentifier:@"feed" forIndexPath:p];
  [self fill:cell at:p];
  return cell;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p {
  return [t fd_heightForCellWithIdentifier:@"feed" cacheByIndexPath:p configuration:^(FeedCell *cell) { [self fill:cell at:p]; }];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
  [t deselectRowAtIndexPath:p animated:YES];
  UITableViewCell *cell = [t cellForRowAtIndexPath:p];
  self.navigationItem.prompt = [NSString stringWithFormat:@"%.1f, cached %d", cell.frame.size.height,
                                                          [t.fd_indexPathHeightCache existsHeightAtIndexPath:p]];
}
@end

// ---- FDFullscreenPopGesture: no bar here, and a swipe from the middle goes back ----
@interface CoverViewController : UIViewController
@end
@implementation CoverViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemTealColor;
  self.fd_prefersNavigationBarHidden = YES;
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 200, 300, 40)];
  l.text = @"Swipe from anywhere";
  [self.view addSubview:l];
  UISwitch *locked = [[UISwitch alloc] initWithFrame:CGRectMake(20, 260, 60, 32)];
  locked.accessibilityLabel = @"Locked";
  [locked addTarget:self action:@selector(lock:) forControlEvents:UIControlEventValueChanged];
  [self.view addSubview:locked];
}
- (void)lock:(UISwitch *)s { self.fd_interactivePopDisabled = s.on; }
@end

// ---- The list ----
@interface MenuViewController : UITableViewController
@end
@implementation MenuViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Swizzlers";
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 4; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"row"]
                              ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
  cell.textLabel.text = @[ @"Order Form", @"Empty Photos", @"Long Feed", @"Cover" ][p.row];
  return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
  Class c = @[ FormViewController.class, EmptyViewController.class, FeedViewController.class, CoverViewController.class ][p.row];
  [self.navigationController pushViewController:[c new] animated:YES];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  IQKeyboardManager *keyboard = [IQKeyboardManager sharedManager];
  keyboard.shouldResignOnTouchOutside = YES;
  keyboard.toolbarManageBehaviour = IQAutoToolbarByPosition;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[MenuViewController new]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end
int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
