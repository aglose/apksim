// A catalogue: JSON becomes objects with JSONModel and with MJExtension, is archived, zipped and unzipped with
// SSZipArchive, and shown in a page that talks to the app through WebViewJavascriptBridge.
// https://github.com/jsonmodel/jsonmodel, https://github.com/CoderMJLee/MJExtension, https://github.com/ZipArchive/ZipArchive,
// https://github.com/marcuswestin/WebViewJavascriptBridge
@import UIKit;
@import WebKit;
@import JSONModel;
@import MJExtension;
#import "SSZipArchive.h"
#import "WKWebViewJavascriptBridge.h"

// ---- With JSONModel ----

@protocol Product
@end
@interface Product : JSONModel
@property(nonatomic, copy) NSString *name;
@property(nonatomic) float price;
@property(nonatomic) NSInteger inStock;
@property(nonatomic) BOOL fresh;
@property(nonatomic, strong) NSURL<Optional> *page;
@property(nonatomic, strong) NSDate<Optional> *since;
@property(nonatomic, strong) UIColor<Optional> *color;
@property(nonatomic, copy) NSString<Ignore> *note;
@end
@implementation Product
+ (JSONKeyMapper *)keyMapper { return [[JSONKeyMapper alloc] initWithModelToJSONDictionary:@{@"inStock" : @"stock.count", @"fresh" : @"is_fresh"}]; }
@end
@interface Order : JSONModel
@property(nonatomic) int number;
@property(nonatomic, strong) NSArray<Product> *products;
@property(nonatomic, strong) NSDictionary<Optional> *extra;
@end
@implementation Order
@end
// A type of the app's own, through JSONModel's category for value transformers.
@implementation JSONValueTransformer (Color)
- (UIColor *)UIColorFromNSString:(NSString *)hex {
  unsigned v = 0;
  [[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&v];
  return [UIColor colorWithRed:(v >> 16) / 255.0 green:(v >> 8 & 255) / 255.0 blue:(v & 255) / 255.0 alpha:1];
}
- (NSString *)JSONObjectFromUIColor:(UIColor *)color {
  CGFloat r, g, b, a;
  [color getRed:&r green:&g blue:&b alpha:&a];
  return [NSString stringWithFormat:@"#%02x%02x%02x", (int)(r * 255), (int)(g * 255), (int)(b * 255)];
}
@end

// ---- With MJExtension ----

typedef NS_ENUM(NSInteger, Size) { SizeSmall, SizeBig };
@interface Person : NSObject
@property(nonatomic, copy) NSString *identifier, *name;
@property(nonatomic, strong) NSDecimalNumber *balance;
@property(nonatomic) Size size;
@property(nonatomic) CGRect frame;
@property(nonatomic, weak) Person *boss;
@property(nonatomic, strong) NSMutableArray<Person *> *team;
@property(nonatomic, strong) NSDate *born;
@end
@implementation Person
MJCodingImplementation
+ (NSDictionary *)mj_replacedKeyFromPropertyName { return @{@"identifier" : @"id", @"name" : @"names[0].full"}; }
+ (NSDictionary *)mj_objectClassInArray { return @{@"team" : @"Person"}; }
+ (NSArray *)mj_ignoredPropertyNames { return @[ @"frame", @"boss" ]; }
- (id)mj_newValueFromOldValue:(id)old property:(MJProperty *)property {
  if (property.type.typeClass != NSDate.class || ![old isKindOfClass:NSString.class]) return old;
  NSDateFormatter *f = [[NSDateFormatter alloc] init];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  f.dateFormat = @"yyyy-MM-dd";
  return [f dateFromString:old];
}
- (void)mj_didConvertToObjectWithKeyValues:(NSDictionary *)values {
  for (Person *p in self.team) p.boss = self;
}
@end

static NSString *const JSON =
    @"{\"number\": 7, \"products\": ["
     "{\"name\": \"Äpfel\", \"price\": 1.5, \"stock\": {\"count\": 12}, \"is_fresh\": true, \"page\": \"http://example.com/a b?q=ä\", \"since\": \"2020-02-29T12:30:00+0000\", \"color\": \"#c81e1e\"},"
     "{\"name\": \"Bread\", \"price\": \"2.25\", \"stock\": {\"count\": \"3\"}, \"is_fresh\": \"false\", \"page\": null}]}";
static NSString *const PEOPLE =
    @"{\"id\": 5, \"names\": [{\"full\": \"Ann\"}], \"balance\": \"12345678901234567890.12\", \"size\": 1, \"born\": \"1990-05-17\","
     "\"team\": [{\"id\": \"6\", \"names\": [{\"full\": \"Bob\"}]}, {\"id\": \"7\", \"names\": [{\"full\": \"Eve\"}]}]}";

@interface CatalogueViewController : UITableViewController <SSZipArchiveDelegate>
@end
@implementation CatalogueViewController {
  NSMutableArray<NSString *> *_lines;
  Order *_order;
}
- (void)say:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2) {
  va_list args;
  va_start(args, format);
  [_lines addObject:[[NSString alloc] initWithFormat:format arguments:args]];
  va_end(args);
  [self.tableView reloadData];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Catalogue";
  _lines = [NSMutableArray array];
  self.toolbarItems = @[
    [[UIBarButtonItem alloc] initWithTitle:@"Order" style:UIBarButtonItemStylePlain target:self action:@selector(order)],
    [[UIBarButtonItem alloc] initWithTitle:@"People" style:UIBarButtonItemStylePlain target:self action:@selector(people)],
    [[UIBarButtonItem alloc] initWithTitle:@"Zip" style:UIBarButtonItemStylePlain target:self action:@selector(zip)],
    [[UIBarButtonItem alloc] initWithTitle:@"Page" style:UIBarButtonItemStylePlain target:self action:@selector(page)],
    [[UIBarButtonItem alloc] initWithTitle:@"Clear" style:UIBarButtonItemStylePlain target:self action:@selector(clear)],
  ];
}
- (void)clear {
  [_lines removeAllObjects];
  [self.tableView reloadData];
}
- (void)order {
  NSError *error;
  _order = [[Order alloc] initWithString:JSON error:&error];
  if (!_order) return [self say:@"%@", error.localizedDescription];
  for (Product *p in _order.products) {
    NSString *color = p.color ? [NSString stringWithFormat:@" %@", [[JSONValueTransformer new] JSONObjectFromUIColor:p.color]] : @"";
    [self say:@"%@: %.2f, %ld left%@%@", p.name, p.price, (long)p.inStock, p.fresh ? @", fresh" : @"", color];
  }
  Product *first = _order.products.firstObject;
  [self say:@"%@ since %@", first.page, first.since];
  Order *again = [[Order alloc] initWithDictionary:_order.toDictionary error:NULL];
  [self say:@"the same again: %d", [again.toJSONString isEqual:_order.toJSONString]];
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:_order requiringSecureCoding:NO error:NULL];
  NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:kept error:NULL];
  u.requiresSecureCoding = NO;
  [self say:@"out of the archive: %d", [[[u decodeObjectForKey:NSKeyedArchiveRootObjectKey] toJSONString] isEqual:_order.toJSONString]];
  [[Order alloc] initWithString:@"{\"number\": 7}" error:&error];
  [self say:@"%ld %@", (long)error.code, error.userInfo[kJSONModelMissingKeys]];
}
- (void)people {
  Person *ann = [Person mj_objectWithKeyValues:PEOPLE];
  [self say:@"%@ is number %@, has %@, %@", ann.name, ann.identifier, ann.balance, ann.size == SizeBig ? @"big" : @"small"];
  [self say:@"born %.0f", ann.born.timeIntervalSince1970];
  [self say:@"%@ and %@ work for %@", ann.team[0].name, ann.team[1].name, ann.team[1].boss.name];
  NSDictionary *back = [ann.team[0] mj_keyValues];
  [self say:@"%@", back.mj_JSONString];
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:ann requiringSecureCoding:NO error:NULL];
  NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:kept error:NULL];
  u.requiresSecureCoding = NO;
  Person *copy = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey];
  [self say:@"archived: %@, %@, %lu", copy.name, copy.balance, (unsigned long)copy.team.count];
}
- (void)zip {
  NSFileManager *files = NSFileManager.defaultManager;
  NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject,
           *folder = [documents stringByAppendingPathComponent:@"catalogue"], *zip = [documents stringByAppendingPathComponent:@"catalogue.zip"],
           *out = [documents stringByAppendingPathComponent:@"out"];
  [files createDirectoryAtPath:[folder stringByAppendingPathComponent:@"sub"] withIntermediateDirectories:YES attributes:nil error:NULL];
  [JSON writeToFile:[folder stringByAppendingPathComponent:@"order.json"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  [PEOPLE writeToFile:[folder stringByAppendingPathComponent:@"sub/Größe.json"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  BOOL ok = [SSZipArchive createZipFileAtPath:zip withContentsOfDirectory:folder keepParentDirectory:NO withPassword:@"secret"];
  [self say:@"zipped: %d, wants a password: %d", ok, [SSZipArchive isFilePasswordProtectedAtPath:zip]];
  NSError *error;
  ok = [SSZipArchive unzipFileAtPath:zip toDestination:out overwrite:YES password:@"wrong" error:&error];
  [self say:@"with a wrong one: %d, %@", ok, error.localizedDescription];
  ok = [SSZipArchive unzipFileAtPath:zip toDestination:out overwrite:YES password:@"secret" error:&error delegate:self];
  NSArray *all = [[files subpathsOfDirectoryAtPath:out error:NULL] sortedArrayUsingSelector:@selector(compare:)];
  [self say:@"unzipped: %d, %@", ok, [all componentsJoinedByString:@" "]];
}
- (void)zipArchiveDidUnzipFileAtIndex:(NSInteger)index totalFiles:(NSInteger)total archivePath:(NSString *)path fileInfo:(unz_file_info)info {
  [self say:@"file %ld of %ld", (long)index + 1, (long)total];
}
- (void)page { [self.navigationController pushViewController:[[NSClassFromString(@"PageViewController") alloc] init] animated:YES]; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)_lines.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"line"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"line"];
  cell.textLabel.text = _lines[(NSUInteger)path.row];
  cell.textLabel.font = [UIFont systemFontOfSize:13];
  cell.textLabel.numberOfLines = 0;
  return cell;
}
@end

// The bridge's example: the page calls the app, and the app the page.
@interface PageViewController : UIViewController <WKNavigationDelegate>
@end
@implementation PageViewController {
  WKWebView *_web;
  WKWebViewJavascriptBridge *_bridge;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Page";
  _web = [[WKWebView alloc] initWithFrame:self.view.bounds];
  _web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_web];
  _bridge = [WKWebViewJavascriptBridge bridgeForWebView:_web];
  [_bridge setWebViewDelegate:self];
  [_bridge registerHandler:@"price" handler:^(id data, WVJBResponseCallback answer) { answer(@"1.50"); }];
  [_web loadHTMLString:@"<h1>Catalogue</h1><p id=price>no price yet</p><script>window.WVJBCallbacks=[function(b){b.callHandler('price',{},"
                        "function(p){document.getElementById('price').innerText=p})}];var f=document.createElement('iframe');"
                        "f.src='https://__bridge_loaded__';document.documentElement.appendChild(f)</script>" baseURL:nil];
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
  NSLog(@"page loaded");
  [_bridge callHandler:@"show" data:@{@"thing" : @"Apples"} responseCallback:^(id answer) { NSLog(@"the page answered %@", answer); }];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[CatalogueViewController alloc] initWithStyle:UITableViewStylePlain]];
  nav.toolbarHidden = NO;
  self.window.rootViewController = nav;
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
