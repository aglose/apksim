// A phone as a server: files taken from a browser with GCDWebUploader, pages of its own, and a chat over GCDAsyncSocket.
// https://github.com/swisspol/GCDWebServer, https://github.com/robbiehanson/CocoaAsyncSocket
@import UIKit;
@import CocoaAsyncSocket;
#import "GCDWebServer.h"
#import "GCDWebServerDataResponse.h"
#import "GCDWebServerErrorResponse.h"
#import "GCDWebServerFileResponse.h"
#import "GCDWebServerStreamedResponse.h"
#import "GCDWebServerURLEncodedFormRequest.h"
#import "GCDWebUploader.h"

static const long LINE = 1;

@interface ServerViewController : UITableViewController <GCDWebUploaderDelegate, GCDAsyncSocketDelegate, GCDAsyncUdpSocketDelegate>
@end
@implementation ServerViewController {
  GCDWebUploader *_uploader;
  GCDWebServer *_pages;
  GCDAsyncSocket *_chat, *_me;
  GCDAsyncUdpSocket *_shouts;
  NSMutableArray<GCDAsyncSocket *> *_guests;
  NSMutableArray<NSString *> *_lines;
}
- (void)say:(NSString *)line {
  dispatch_async(dispatch_get_main_queue(), ^{
    [self->_lines addObject:line];
    [self.tableView insertRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:(NSInteger)self->_lines.count - 1 inSection:0] ]
                          withRowAnimation:UITableViewRowAnimationFade];
  });
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Server";
  _lines = [NSMutableArray array];
  _guests = [NSMutableArray array];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Ask" style:UIBarButtonItemStylePlain target:self action:@selector(ask)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Chat" style:UIBarButtonItemStylePlain target:self action:@selector(chat)];
  [GCDWebServer setLogLevel:3];

  NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  [@"hello from the phone\n" writeToFile:[documents stringByAppendingPathComponent:@"hello.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  _uploader = [[GCDWebUploader alloc] initWithUploadDirectory:documents];
  _uploader.delegate = self;
  _uploader.allowHiddenItems = NO;
  _uploader.title = @"Phone";
  [_uploader startWithOptions:@{GCDWebServerOption_Port : @0} error:NULL];

  _pages = [[GCDWebServer alloc] init];
  [_pages addDefaultHandlerForMethod:@"GET" requestClass:GCDWebServerRequest.class processBlock:^GCDWebServerResponse *(GCDWebServerRequest *request) {
    return [GCDWebServerErrorResponse responseWithClientError:kGCDWebServerHTTPStatusCode_NotFound message:@"no page %@", request.path];
  }];
  [_pages addHandlerForMethod:@"GET" path:@"/hello" requestClass:GCDWebServerRequest.class processBlock:^GCDWebServerResponse *(GCDWebServerRequest *request) {
    GCDWebServerResponse *r = [GCDWebServerDataResponse responseWithHTML:[NSString stringWithFormat:@"<html><body><p>Hello %@</p></body></html>", request.query[@"name"]]];
    r.gzipContentEncodingEnabled = request.acceptsGzipContentEncoding;
    return r;
  }];
  [_pages addHandlerForMethod:@"POST" path:@"/form" requestClass:GCDWebServerURLEncodedFormRequest.class
            asyncProcessBlock:^(GCDWebServerRequest *request, GCDWebServerCompletionBlock done) {
    NSDictionary *form = ((GCDWebServerURLEncodedFormRequest *)request).arguments;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0), ^{
      done([GCDWebServerDataResponse responseWithJSONObject:@{@"got" : form}]);
    });
  }];
  [_pages addHandlerForMethod:@"GET" path:@"/count" requestClass:GCDWebServerRequest.class processBlock:^GCDWebServerResponse *(GCDWebServerRequest *request) {
    __block int n = 0;
    return [GCDWebServerStreamedResponse responseWithContentType:@"text/plain" streamBlock:^NSData *(NSError **error) {
      return n < 5 ? [[NSString stringWithFormat:@"%d,", ++n] dataUsingEncoding:NSUTF8StringEncoding] : NSData.data;
    }];
  }];
  [_pages addGETHandlerForBasePath:@"/files/" directoryPath:documents indexFilename:nil cacheAge:60 allowRangeRequests:YES];
  [_pages startWithOptions:@{GCDWebServerOption_Port : @0, GCDWebServerOption_AuthenticationMethod : GCDWebServerAuthenticationMethod_DigestAccess,
                             GCDWebServerOption_AuthenticationAccounts : @{@"ann" : @"secret"}} error:NULL];

  _chat = [[GCDAsyncSocket alloc] initWithDelegate:self delegateQueue:dispatch_get_main_queue()];
  [_chat acceptOnPort:0 error:NULL];
  _shouts = [[GCDAsyncUdpSocket alloc] initWithDelegate:self delegateQueue:dispatch_get_main_queue()];
  [_shouts bindToPort:0 error:NULL];
  [_shouts beginReceiving:NULL];
  NSLog(@"ports %lu %lu %d %d", (unsigned long)_uploader.port, (unsigned long)_pages.port, _chat.localPort, _shouts.localPort);
}

// ---- The app asks its own pages ----

- (void)ask {
  NSURLSession *s = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:(id)self delegateQueue:nil];
  NSURL *base = [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%lu", (unsigned long)_pages.port]];
  [[s dataTaskWithURL:[NSURL URLWithString:@"/hello?name=Bob%20%26%20Eve" relativeToURL:base] completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
    [self say:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]];
    NSMutableURLRequest *form = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"/form" relativeToURL:base]];
    form.HTTPMethod = @"POST";
    form.HTTPBody = [@"thing=red+apple&count=3" dataUsingEncoding:NSUTF8StringEncoding];
    [[s dataTaskWithRequest:form completionHandler:^(NSData *answer, NSURLResponse *r2, NSError *e2) {
      if (!answer) return [self say:e2.localizedDescription];
      NSDictionary *got = [NSJSONSerialization JSONObjectWithData:answer options:0 error:NULL][@"got"];
      [self say:[NSString stringWithFormat:@"%@ of %@", got[@"count"], got[@"thing"]]];
      [[s dataTaskWithURL:[NSURL URLWithString:@"/count" relativeToURL:base] completionHandler:^(NSData *numbers, NSURLResponse *r3, NSError *e3) {
        [self say:[[NSString alloc] initWithData:numbers encoding:NSUTF8StringEncoding]];
      }] resume];
    }] resume];
  }] resume];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  NSLog(@"asked for %@ in %@", challenge.protectionSpace.authenticationMethod, challenge.protectionSpace.realm);
  done(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialWithUser:@"ann" password:@"secret" persistence:NSURLCredentialPersistenceForSession]);
}

// ---- Files from a browser ----

- (void)webServerDidStart:(GCDWebServer *)server { NSLog(@"files on %lu", (unsigned long)server.port); }
- (void)webUploader:(GCDWebUploader *)uploader didUploadFileAtPath:(NSString *)path { [self say:[@"uploaded " stringByAppendingString:path.lastPathComponent]]; }
- (void)webUploader:(GCDWebUploader *)uploader didDownloadFileAtPath:(NSString *)path { [self say:[@"downloaded " stringByAppendingString:path.lastPathComponent]]; }
- (void)webUploader:(GCDWebUploader *)uploader didDeleteItemAtPath:(NSString *)path { [self say:[@"deleted " stringByAppendingString:path.lastPathComponent]]; }
- (void)webUploader:(GCDWebUploader *)uploader didCreateDirectoryAtPath:(NSString *)path { [self say:[@"created " stringByAppendingString:path.lastPathComponent]]; }

// ---- The chat: lines, sent to everybody ----

- (void)chat {
  _me = [[GCDAsyncSocket alloc] initWithDelegate:self delegateQueue:dispatch_get_main_queue()];
  NSError *error;
  if (![_me connectToHost:@"localhost" onPort:_chat.localPort withTimeout:5 error:&error]) [self say:error.localizedDescription];
}
- (void)socket:(GCDAsyncSocket *)socket didConnectToHost:(NSString *)host port:(uint16_t)port {
  [socket writeData:[@"I am the phone\r\n" dataUsingEncoding:NSUTF8StringEncoding] withTimeout:-1 tag:0];
  [socket readDataToData:GCDAsyncSocket.CRLFData withTimeout:-1 tag:LINE];
}
- (void)socket:(GCDAsyncSocket *)socket didAcceptNewSocket:(GCDAsyncSocket *)guest {
  [_guests addObject:guest];
  [self say:[NSString stringWithFormat:@"%lu in the chat", (unsigned long)_guests.count]];
  [guest readDataToData:GCDAsyncSocket.CRLFData withTimeout:30 maxLength:1000 tag:LINE];
}
- (void)socket:(GCDAsyncSocket *)socket didReadData:(NSData *)data withTag:(long)tag {
  NSString *line = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, data.length - 2)] encoding:NSUTF8StringEncoding];
  if (socket == _me) {
    [self say:[@"heard: " stringByAppendingString:line]];
    [socket readDataToData:GCDAsyncSocket.CRLFData withTimeout:-1 tag:LINE];
    return;
  }
  for (GCDAsyncSocket *g in _guests) [g writeData:data withTimeout:-1 tag:0];
  if ([line isEqualToString:@"bye"]) [socket disconnectAfterWriting];
  else [socket readDataToData:GCDAsyncSocket.CRLFData withTimeout:-1 tag:LINE];
}
- (void)socketDidDisconnect:(GCDAsyncSocket *)socket withError:(NSError *)error {
  if (![_guests containsObject:socket]) return [self say:error.localizedDescription ?: @"left"];
  [_guests removeObject:socket];
  [self say:[NSString stringWithFormat:@"%lu in the chat: %@", (unsigned long)_guests.count, error.localizedDescription ?: @"bye"]];
}
- (void)udpSocket:(GCDAsyncUdpSocket *)socket didReceiveData:(NSData *)data fromAddress:(NSData *)address withFilterContext:(id)context {
  NSString *shout = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  [self say:[NSString stringWithFormat:@"%@ shouted: %@", [GCDAsyncUdpSocket hostFromAddress:address], shout]];
  [socket sendData:[shout.uppercaseString dataUsingEncoding:NSUTF8StringEncoding] toAddress:address withTimeout:-1 tag:0];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)_lines.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"line"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"line"];
  cell.textLabel.text = _lines[(NSUInteger)path.row];
  cell.textLabel.numberOfLines = 0;
  return cell;
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[[ServerViewController alloc] initWithStyle:UITableViewStylePlain]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
