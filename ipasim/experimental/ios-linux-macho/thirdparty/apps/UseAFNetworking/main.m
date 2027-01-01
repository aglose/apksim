// A client of a small web service, on AFNetworking: every row sends one kind of request and shows what came back.
@import UIKit;
#import <AFNetworking/AFNetworking.h>
#import <AFNetworking/AFNetworkActivityIndicatorManager.h>
#import <AFNetworking/UIButton+AFNetworking.h>
#import <AFNetworking/UIImageView+AFNetworking.h>
#import <AFNetworking/UIActivityIndicatorView+AFNetworking.h>
#import <AFNetworking/UIProgressView+AFNetworking.h>
#import <AFNetworking/UIRefreshControl+AFNetworking.h>

@interface PeopleViewController : UIViewController
@property (nonatomic, strong) NSURL *server;
@end

@implementation PeopleViewController {
  UIImageView *_photo, *_missing;
  UIButton *_badge;
  UILabel *_state;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"People";
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _photo = [[UIImageView alloc] initWithFrame:CGRectMake(20, 120, 100, 100)];
  _missing = [[UIImageView alloc] initWithFrame:CGRectMake(140, 120, 100, 100)];
  _badge = [UIButton buttonWithType:UIButtonTypeCustom];
  _badge.frame = CGRectMake(260, 120, 100, 100);
  _state = [[UILabel alloc] initWithFrame:CGRectMake(20, 240, 350, 60)];
  _state.numberOfLines = 0;
  for (UIView *v in @[ _photo, _missing, _badge, _state ]) [self.view addSubview:v];
  UIImage *placeholder = [self squareOfColor:UIColor.grayColor];
  __block int loaded = 0;
  void (^count)(NSString *) = ^(NSString *what) {
    loaded++;
    self->_state.text = [NSString stringWithFormat:@"%@%@%@", self->_state.text ?: @"", loaded > 1 ? @", " : @"", what];
  };
  NSURLRequest *photo = [NSURLRequest requestWithURL:[NSURL URLWithString:@"photo.png" relativeToURL:self.server]];
  __weak UIImageView *view = _photo;
  [_photo setImageWithURLRequest:photo placeholderImage:placeholder success:^(NSURLRequest *r, NSHTTPURLResponse *response, UIImage *image) {
    view.image = image;
    count([NSString stringWithFormat:@"photo %.0fx%.0f", image.size.width * image.scale, image.size.height * image.scale]);
    dispatch_async(dispatch_get_main_queue(), ^{  // again: now from the image cache, at once and without a response
      [view setImageWithURLRequest:photo placeholderImage:nil success:^(NSURLRequest *again, NSHTTPURLResponse *none, UIImage *same) {
        view.image = same;
        count(!none && same == image ? @"cached" : @"loaded twice");
      } failure:nil];
    });
  } failure:^(NSURLRequest *r, NSHTTPURLResponse *response, NSError *error) { count(@"photo failed"); }];
  [_missing setImageWithURLRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"nobody.png" relativeToURL:self.server]] placeholderImage:placeholder
                           success:nil failure:^(NSURLRequest *r, NSHTTPURLResponse *response, NSError *error) {
    count([NSString stringWithFormat:@"status %ld", (long)response.statusCode]);
  }];
  [_badge setImageForState:UIControlStateNormal withURL:[NSURL URLWithString:@"badge.png" relativeToURL:self.server] placeholderImage:placeholder];
  [_badge setBackgroundImageForState:UIControlStateNormal withURL:[NSURL URLWithString:@"photo.png?background" relativeToURL:self.server]];
}
- (UIImage *)squareOfColor:(UIColor *)color {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(10, 10), YES, 0);
  [color setFill];
  UIRectFill(CGRectMake(0, 0, 10, 10));
  UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return image;
}
@end

@interface ClientViewController : UITableViewController <UITextFieldDelegate>
@end

@implementation ClientViewController {
  UITextField *_address;
  UILabel *_result;
  UIProgressView *_progress;
  UIActivityIndicatorView *_spinner;
  AFHTTPSessionManager *_manager;
  NSURLSessionTask *_slow;
  NSArray<NSArray<NSString *> *> *_rows;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Client";
  _rows = @[ @[ @"Search", @"search" ], @[ @"Sign In", @"signIn" ], @[ @"Save Note", @"saveNote" ], @[ @"Upload Photo", @"uploadPhoto" ],
             @[ @"Download Report", @"downloadReport" ], @[ @"Slow Request", @"slowRequest" ], @[ @"Stop It", @"stopIt" ],
             @[ @"Missing Page", @"missingPage" ], @[ @"Broken JSON", @"brokenJSON" ], @[ @"Wrong Type", @"wrongType" ],
             @[ @"Methods", @"methods" ], @[ @"XML", @"xml" ], @[ @"People", @"people" ] ];
  UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 190)];
  _address = [[UITextField alloc] initWithFrame:CGRectMake(16, 8, 288, 34)];
  _address.placeholder = @"Server address";
  _address.borderStyle = UITextBorderStyleRoundedRect;
  _address.keyboardType = UIKeyboardTypeURL;
  _address.delegate = self;
  _result = [[UILabel alloc] initWithFrame:CGRectMake(16, 50, 288, 110)];
  _result.numberOfLines = 0;
  _result.font = [UIFont systemFontOfSize:13];
  _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
  _progress.frame = CGRectMake(16, 170, 250, 4);
  _progress.accessibilityLabel = @"Progress";
  _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
  _spinner.center = CGPointMake(290, 170);
  _result.autoresizingMask = _address.autoresizingMask = _progress.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  _spinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  for (UIView *v in @[ _address, _result, _progress, _spinner ]) [header addSubview:v];
  self.tableView.tableHeaderView = header;
  self.refreshControl = [UIRefreshControl new];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(finished:) name:AFNetworkingTaskDidCompleteNotification object:nil];
}
- (void)finished:(NSNotification *)note {
  NSData *data = note.userInfo[AFNetworkingTaskDidCompleteResponseDataKey];
  NSLog(@"finished %@, %lu bytes", [(NSURLSessionTask *)note.object originalRequest].URL.path, (unsigned long)data.length);
}
- (void)show:(NSString *)format, ... {
  va_list args;
  va_start(args, format);
  _result.text = [[NSString alloc] initWithFormat:format arguments:args];
  va_end(args);
}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
  [field resignFirstResponder];
  NSURLSessionConfiguration *c = NSURLSessionConfiguration.defaultSessionConfiguration;
  c.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
  _manager = [[AFHTTPSessionManager alloc] initWithBaseURL:[NSURL URLWithString:field.text] sessionConfiguration:c];
  [_manager.requestSerializer setValue:@"UseAFNetworking/1.0" forHTTPHeaderField:@"X-Client"];
  __weak typeof(self) weak = self;
  [_manager.reachabilityManager setReachabilityStatusChangeBlock:^(AFNetworkReachabilityStatus status) {
    weak.navigationItem.prompt = AFStringFromNetworkReachabilityStatus(status);
  }];
  [_manager.reachabilityManager startMonitoring];
  return YES;
}

// ---- Requests ----
- (void)search {
  NSDictionary *parameters = @{@"q" : @"café & crème", @"page" : @2, @"tags" : @[ @"a b", @"c+d" ], @"range" : @{@"from" : @1, @"to" : @9}};
  [_manager GET:@"search" parameters:parameters headers:@{@"X-Trace" : @"17"} progress:nil success:^(NSURLSessionDataTask *task, NSDictionary *found) {
    NSArray *titles = [found[@"results"] valueForKey:@"title"];
    [self show:@"%@ of %@: %@", @(titles.count), found[@"total"], [titles componentsJoinedByString:@", "]];
  } failure:^(NSURLSessionDataTask *task, NSError *error) { [self show:@"search: %@", error.localizedDescription]; }];
}
- (void)signIn {
  [_manager.requestSerializer setAuthorizationHeaderFieldWithUsername:@"ann" password:@"pässword"];
  [_manager POST:@"login" parameters:@{@"name" : @"ann", @"remember" : @YES} headers:nil progress:nil success:^(NSURLSessionDataTask *task, id reply) {
    [self->_manager.requestSerializer clearAuthorizationHeader];
    [self show:@"Welcome, %@ (%ld)", reply[@"name"], (long)[(NSHTTPURLResponse *)task.response statusCode]];
  } failure:^(NSURLSessionDataTask *task, NSError *error) { [self show:@"login: %@", error.localizedDescription]; }];
}
- (void)saveNote {
  AFHTTPSessionManager *json = [[AFHTTPSessionManager alloc] initWithBaseURL:_manager.baseURL];
  json.requestSerializer = [AFJSONRequestSerializer serializerWithWritingOptions:NSJSONWritingSortedKeys];
  AFJSONResponseSerializer *reply = [AFJSONResponseSerializer serializer];
  reply.removesKeysWithNullValues = YES;
  json.responseSerializer = reply;
  NSDictionary *note = @{@"title" : @"Zoë's list", @"done" : @NO, @"price" : @12.5, @"lines" : @[ @"milk", NSNull.null ]};
  [json POST:@"notes" parameters:note headers:nil progress:nil success:^(NSURLSessionDataTask *task, NSDictionary *saved) {
    [self show:@"saved as %@ with %@", saved[@"id"], [[saved.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]];
  } failure:^(NSURLSessionDataTask *task, NSError *error) { [self show:@"notes: %@", error.localizedDescription]; }];
}
- (void)uploadPhoto {
  NSMutableData *photo = [NSMutableData dataWithLength:600000];
  for (NSUInteger i = 0; i < photo.length; i++) ((uint8_t *)photo.mutableBytes)[i] = (uint8_t)(i * 31 >> 3);
  NSURL *file = [[NSFileManager.defaultManager temporaryDirectory] URLByAppendingPathComponent:@"caption.txt"];
  [@"Übersicht\n" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  __block int steps = 0;
  __block BOOL ordered = YES;
  __block double last = 0;
  NSURLSessionDataTask *task = [_manager POST:@"photos" parameters:@{@"album" : @"Lörrach"} headers:nil constructingBodyWithBlock:^(id<AFMultipartFormData> form) {
    [form appendPartWithFileData:photo name:@"photo" fileName:@"photo.bin" mimeType:@"application/octet-stream"];
    NSError *error = nil;
    if (![form appendPartWithFileURL:file name:@"caption" error:&error]) NSLog(@"caption: %@", error);
    [form appendPartWithFormData:[@"42" dataUsingEncoding:NSUTF8StringEncoding] name:@"size"];
  } progress:^(NSProgress *p) {
    steps++;
    ordered &= p.fractionCompleted >= last;
    last = p.fractionCompleted;
  } success:^(NSURLSessionDataTask *t, id reply) {
    dispatch_async(dispatch_get_main_queue(), ^{
      [self show:@"stored %@ bytes, %@, %@", reply[@"bytes"], steps && ordered && last == 1 ? @"with progress" : @"progress is wrong",
                 self->_progress.progress == 1 ? @"bar full" : @"bar not full"];
    });
  } failure:^(NSURLSessionDataTask *t, NSError *error) { [self show:@"photos: %@", error.localizedDescription]; }];
  [_progress setProgressWithUploadProgressOfTask:(NSURLSessionUploadTask *)task animated:NO];
  [_spinner setAnimatingWithStateOfTask:task];
  [self.refreshControl setRefreshingWithStateOfTask:task];
}
- (void)downloadReport {
  NSURLRequest *request = [_manager.requestSerializer requestWithMethod:@"GET" URLString:[NSURL URLWithString:@"report" relativeToURL:_manager.baseURL].absoluteString
                                                             parameters:nil error:NULL];
  __block NSProgress *seen;
  NSURLSessionDownloadTask *task = [_manager downloadTaskWithRequest:request progress:^(NSProgress *p) { seen = p; }
      destination:^NSURL *(NSURL *temporary, NSURLResponse *response) {
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        return [documents URLByAppendingPathComponent:response.suggestedFilename];
      }
      completionHandler:^(NSURLResponse *response, NSURL *path, NSError *error) {
        NSDictionary *a = path ? [NSFileManager.defaultManager attributesOfItemAtPath:path.path error:NULL] : nil;  // none after an error
        [self show:@"%@: %llu bytes%@, %lld of %lld", path.lastPathComponent, a.fileSize, error ? error.localizedDescription : @"",
                   seen.completedUnitCount, seen.totalUnitCount];
      }];
  [_progress setProgressWithDownloadProgressOfTask:task animated:NO];
  [task resume];
}
- (void)slowRequest {
  [self show:@"waiting"];
  _slow = [_manager GET:@"slow" parameters:nil headers:nil progress:nil success:^(NSURLSessionDataTask *task, id reply) { [self show:@"slow came"]; }
                failure:^(NSURLSessionDataTask *task, NSError *error) {
    [self show:@"%@ %ld, %lu tasks left", error.domain, (long)error.code, (unsigned long)self->_manager.tasks.count];
  }];
  [_spinner setAnimatingWithStateOfTask:_slow];
}
- (void)stopIt { [_slow cancel]; }
- (void)missingPage {
  [_manager GET:@"nothing" parameters:nil headers:nil progress:nil success:^(NSURLSessionDataTask *task, id reply) { [self show:@"found?"]; }
        failure:^(NSURLSessionDataTask *task, NSError *error) {
    NSHTTPURLResponse *response = error.userInfo[AFNetworkingOperationFailingURLResponseErrorKey];
    NSString *body = [[NSString alloc] initWithData:error.userInfo[AFNetworkingOperationFailingURLResponseDataErrorKey] encoding:NSUTF8StringEncoding];
    [self show:@"%@ (%ld) %ld %@", error.localizedDescription, (long)error.code, (long)response.statusCode, body];
  }];
}
- (void)brokenJSON {
  [_manager GET:@"broken" parameters:nil headers:nil progress:nil success:^(NSURLSessionDataTask *task, id reply) { [self show:@"parsed %@?", reply]; }
        failure:^(NSURLSessionDataTask *task, NSError *error) {
    [self show:@"%@ %ld", [error.domain isEqual:NSCocoaErrorDomain] ? @"Cocoa error" : error.domain, (long)error.code];
  }];
}
- (void)wrongType {
  [_manager GET:@"page" parameters:nil headers:nil progress:nil success:^(NSURLSessionDataTask *task, id reply) { [self show:@"parsed %@?", reply]; }
        failure:^(NSURLSessionDataTask *task, NSError *error) {
    [self show:@"%@ %@", [error.domain isEqual:AFURLResponseSerializationErrorDomain] ? @"serialization:" : error.domain, error.localizedDescription];
  }];
}
- (void)methods {
  NSMutableArray *said = [NSMutableArray array];
  dispatch_group_t all = dispatch_group_create();
  void (^failed)(NSURLSessionDataTask *, NSError *) = ^(NSURLSessionDataTask *t, NSError *e) { [said addObject:e.localizedDescription]; dispatch_group_leave(all); };
  void (^ok)(NSURLSessionDataTask *, id) = ^(NSURLSessionDataTask *t, id reply) { [said addObject:reply[@"method"]]; dispatch_group_leave(all); };
  for (int i = 0; i < 4; i++) dispatch_group_enter(all);
  [_manager PUT:@"echo" parameters:@{@"a" : @1} headers:nil success:ok failure:failed];
  [_manager PATCH:@"echo" parameters:@{@"a" : @1} headers:nil success:ok failure:failed];
  [_manager DELETE:@"echo" parameters:@{@"a" : @1} headers:nil success:ok failure:failed];
  [_manager HEAD:@"echo" parameters:nil headers:nil success:^(NSURLSessionDataTask *t) {
    [said addObject:[(NSHTTPURLResponse *)t.response valueForHTTPHeaderField:@"X-Method"]];
    dispatch_group_leave(all);
  } failure:failed];
  dispatch_group_notify(all, dispatch_get_main_queue(), ^{
    [self show:@"%@", [[said sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]];
  });
}
- (void)xml {
  AFHTTPSessionManager *manager = [[AFHTTPSessionManager alloc] initWithBaseURL:_manager.baseURL];
  manager.responseSerializer = [AFCompoundResponseSerializer compoundSerializerWithResponseSerializers:@[ [AFJSONResponseSerializer serializer],
                                                                                                          [AFXMLParserResponseSerializer serializer] ]];
  [manager GET:@"feed.xml" parameters:nil headers:nil progress:nil success:^(NSURLSessionDataTask *task, NSXMLParser *parser) {
    [self show:@"%@ %@", NSStringFromClass(parser.class), [parser parse] ? @"parses" : parser.parserError.localizedDescription];
  } failure:^(NSURLSessionDataTask *task, NSError *error) { [self show:@"xml: %@", error.localizedDescription]; }];
}
- (void)people {
  PeopleViewController *next = [PeopleViewController new];
  next.server = _manager.baseURL;
  [self.navigationController pushViewController:next animated:YES];
}

// ---- Table ----
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return (NSInteger)_rows.count; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)path { return 36; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"row"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
  cell.textLabel.text = _rows[(NSUInteger)path.row][0];
  return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)path {
  [t deselectRowAtIndexPath:path animated:YES];
  if (!_manager) { [self show:@"No server yet"]; return; }
  _progress.progress = 0;
  SEL action = NSSelectorFromString(_rows[(NSUInteger)path.row][1]);
  ((void (*)(id, SEL))[self methodForSelector:action])(self, action);
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  AFNetworkActivityIndicatorManager *indicator = AFNetworkActivityIndicatorManager.sharedManager;
  indicator.enabled = YES;
  indicator.activationDelay = 0;
  indicator.completionDelay = 0;
  [indicator setNetworkingActivityActionWithBlock:^(BOOL visible) { NSLog(@"network activity %@", visible ? @"on" : @"off"); }];
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[ClientViewController new]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
