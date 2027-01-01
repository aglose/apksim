// A small shop, with FLEX to look into it: https://github.com/FLEXTool/FLEX
@import UIKit;
#import <FLEX/FLEX.h>
#include <os/log.h>

typedef struct { int column, row; } Seat;
typedef union { int whole; char parts[4]; } Mixed;

@protocol Priced <NSObject>
@property(nonatomic, readonly) double price;
@optional
- (void)discountBy:(double)part;
@end

// An object with a bit of everything that a class can hold.
@interface Account : NSObject <Priced, NSCopying> {
  Seat _seat;
  Mixed _mixed;
  unsigned _flags : 3;
  const char *_cName;
  int _scores[4];
  id<Priced> _other;
}
@property(nonatomic, copy) NSString *owner;
@property(nonatomic) double price;
@property(nonatomic) NSInteger points;
@property(nonatomic, getter=isActive) BOOL active;
@property(nonatomic) CGRect badge;
@property(nonatomic) Seat seat;
@property(nonatomic) SEL action;
@property(nonatomic) Class kind;
@property(nonatomic, strong) UIColor *color;
@property(nonatomic, strong) NSArray<NSString *> *tags;
@property(nonatomic, strong) NSDictionary<NSString *, id> *settings;
@property(nonatomic, copy) NSInteger (^bonus)(NSInteger points);
@property(nonatomic, weak) UIView *shownIn;
@property(class, nonatomic, readonly) Account *current;
- (NSString *)greet:(NSString *)name times:(NSInteger)times;
@end
@implementation Account
+ (Account *)current {
  static Account *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [self new]; });
  return one;
}
- (instancetype)init {
  if ((self = [super init])) {
    _owner = @"Ann";
    _price = 12.5;
    _points = 42;
    _active = YES;
    _badge = CGRectMake(1, 2, 30, 40);
    _seat = (Seat){3, 7};
    _mixed.whole = 0x41424344;
    _flags = 5;
    _cName = "c string";
    _scores[2] = 9;
    _action = @selector(discountBy:);
    _kind = UILabel.class;
    _color = UIColor.systemTealColor;
    _tags = @[ @"new", @"regular" ];
    _settings = @{@"news" : @YES, @"language" : @"de"};
    _bonus = ^NSInteger(NSInteger points) { return points * 2; };
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return [Account new]; }
- (void)discountBy:(double)part { self.price *= 1 - part; }
- (NSString *)greet:(NSString *)name times:(NSInteger)times {
  return [@"" stringByPaddingToLength:(name.length + 1) * (NSUInteger)times withString:[name stringByAppendingString:@"!"] startingAtIndex:0];
}
@end

@interface ShopViewController : UITableViewController
@end
@implementation ShopViewController {
  NSArray<NSString *> *_things;
  UILabel *_said;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Shop";
  _things = @[ @"Apples", @"Bread", @"Cheese", @"Dates" ];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Load" style:UIBarButtonItemStylePlain target:self action:@selector(load)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Explore" style:UIBarButtonItemStyleDone target:self action:@selector(explore)];
  _said = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 60)];
  _said.textAlignment = NSTextAlignmentCenter;
  _said.accessibilityIdentifier = @"said";
  self.tableView.tableHeaderView = _said;
  [Account.current addObserver:self forKeyPath:@"points" options:NSKeyValueObservingOptionInitial context:NULL];
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context { [self tell]; }
- (void)tell { _said.text = [NSString stringWithFormat:@"%@ has %ld points", Account.current.owner, (long)Account.current.points]; }
- (void)explore { [FLEXManager.sharedManager showExplorer]; }
- (NSURL *)at:(NSString *)path { return [NSURL URLWithString:path relativeToURL:[NSURL URLWithString:@(getenv("SHOP_URL") ?: "http://127.0.0.1:1")]]; }
// A request of each kind that FLEX watches.
- (void)load {
  __block int left = 4;
  void (^done)(void) = ^{
    dispatch_async(dispatch_get_main_queue(), ^{ if (!--left) self->_said.text = @"loaded"; });
  };
  NSURLSession *s = NSURLSession.sharedSession;
  [[s dataTaskWithURL:[self at:@"/prices.json"] completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
    NSLog(@"prices: %lu bytes", (unsigned long)data.length);
    done();
  }] resume];
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[self at:@"/order?id=7"]];
  r.HTTPMethod = @"POST";
  r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"thing" : @"Apples"} options:0 error:NULL];
  [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
  [[s dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) { done(); }] resume];
  [[s downloadTaskWithURL:[self at:@"/apple.png"] completionHandler:^(NSURL *file, NSURLResponse *response, NSError *error) { done(); }] resume];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  [NSURLConnection sendAsynchronousRequest:[NSURLRequest requestWithURL:[self at:@"/missing"]] queue:NSOperationQueue.mainQueue
                         completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) { done(); }];
#pragma clang diagnostic pop
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)_things.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"thing"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"thing"];
  cell.textLabel.text = _things[(NSUInteger)path.row];
  cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld.00", (long)path.row + 1];
  return cell;
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
  [defaults setObject:@"de" forKey:@"language"];
  [defaults setBool:YES forKey:@"newsletter"];
  [defaults setObject:@[ @"Apples", @"Dates" ] forKey:@"basket"];
  NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  [@"remember the milk\n" writeToFile:[documents stringByAppendingPathComponent:@"notes.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  [@{@"a" : @1} writeToFile:[documents stringByAppendingPathComponent:@"list.plist"] atomically:YES];
  NSLog(@"the shop is open");
  FLEXManager.sharedManager.networkDebuggingEnabled = YES;
  [FLEXManager.sharedManager registerGlobalEntryWithName:@"Account" objectFutureBlock:^id { return Account.current; }];
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[[ShopViewController alloc] initWithStyle:UITableViewStylePlain]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
