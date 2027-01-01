#import "Check.h"
#import <MapKit/MapKit.h>
#import <UIKit/UIWebView.h>
#import <WebKit/WebKit.h>

@interface Pages : NSObject <WKNavigationDelegate, WKUIDelegate>
@property (nonatomic) NSMutableArray *said;
@property (nonatomic) WKNavigation *last, *failed;
@property (nonatomic) NSError *error;
@property (nonatomic) BOOL refuse;
@property (nonatomic, copy) void (^started)(void);  // done once, at the next start
@end
@implementation Pages
- (void)webView:(WKWebView *)w
    decidePolicyForNavigationAction:(WKNavigationAction *)a
                    decisionHandler:(void (^)(WKNavigationActionPolicy))h {
  [_said addObject:F(@"policy %d %@", (int)a.navigationType, a.request.URL.absoluteString)];
  h(_refuse ? WKNavigationActionPolicyCancel : WKNavigationActionPolicyAllow);
  if (!_refuse) return;
  [root() dismissViewControllerAnimated:NO completion:nil];
  status(_said.lastObject);
}
- (void)webView:(WKWebView *)w didStartProvisionalNavigation:(WKNavigation *)n {
  [_said addObject:F(@"start %d", w.loading)];
  void (^started)(void) = _started;
  _started = nil;
  if (started) started();
}
- (void)webView:(WKWebView *)w didCommitNavigation:(WKNavigation *)n { [_said addObject:@"commit"]; }
- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)n {
  _last = n;
  [_said addObject:F(@"finish %d", w.loading)];
}
- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)e {
  _last = _failed = n;
  _error = e;
  [_said addObject:@"fail"];
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)o change:(NSDictionary *)change context:(void *)context {
  id v = [o valueForKey:path];
  if ([v length]) [_said addObject:F(@"%@ %@", path, v)];
}
@end
// The colour that a view shows over a red one: its red, green and blue.
static NSString *over_red(UIView *view) {
  UIView *red = [[UIView alloc] initWithFrame:view.bounds];
  red.backgroundColor = UIColor.redColor;
  [red addSubview:view];
  uint8_t px[4] = {0};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(px, 1, 1, 8, 4, rgb, kCGImageAlphaPremultipliedLast);
  [red.layer renderInContext:c];
  CGContextRelease(c);
  CGColorSpaceRelease(rgb);
  return F(@"%d %d %d", px[0], px[1], px[2]);
}
@interface OldPages : NSObject <UIWebViewDelegate>
@property (nonatomic) NSMutableArray *said;
@end
@implementation OldPages
- (BOOL)webView:(UIWebView *)w shouldStartLoadWithRequest:(NSURLRequest *)r navigationType:(UIWebViewNavigationType)type {
  [_said addObject:F(@"ask %d %@", (int)type, r.URL.absoluteString)];
  return ![r.URL.scheme isEqual:@"app"];
}
- (void)webViewDidStartLoad:(UIWebView *)w { [_said addObject:@"start"]; }
- (void)webViewDidFinishLoad:(UIWebView *)w { [_said addObject:@"finish"]; }
- (void)webView:(UIWebView *)w didFailLoadWithError:(NSError *)e { [_said addObject:F(@"fail %d", (int)e.code)]; }
@end
static void check_old_web(void) {
  UIWebView *web = [[UIWebView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
  OldPages *pages = [OldPages new];
  pages.said = [NSMutableArray array];
  web.delegate = pages;
  [web loadHTMLString:@"<title>Old</title><p>Text with <a href='app://do'>a link</a></p>" baseURL:[NSURL URLWithString:@"https://example.com/"]];
  WAIT([pages.said.lastObject isEqual:@"finish"]);
  SAME([web stringByEvaluatingJavaScriptFromString:@"document.title"], @"Old");
  SAME([web stringByEvaluatingJavaScriptFromString:@"var n = 20; document.title + (n + 1)"], @"Old21");
  SAME([web stringByEvaluatingJavaScriptFromString:@"none()"], @"");
  UITextView *text = web.scrollView.subviews.firstObject;
  [text.delegate textView:text shouldInteractWithURL:[NSURL URLWithString:@"app://do"] inRange:NSMakeRange(0, 1) interaction:UITextItemInteractionInvokeDefaultAction];
  WAIT([pages.said.lastObject isEqual:@"ask 0 app://do"]);
  SAME([pages.said componentsJoinedByString:@"|"], @"ask 5 https://example.com/|start|finish|ask 0 app://do");
}
static void check_transparent_web(void) {
  UIWebView *web = [[UIWebView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
  SAME(over_red(web), @"255 255 255");
  web.backgroundColor = UIColor.clearColor;
  web.opaque = NO;
  SAME(over_red(web), @"255 0 0");
  WKWebView *other = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
  SAME(over_red(other), @"255 255 255");
  other.backgroundColor = UIColor.clearColor;
  other.opaque = NO;
  SAME(over_red(other), @"255 0 0");
}
static void check_rule_lists(void) {
  NSURL *folder = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"rule lists"]];
  WKContentRuleListStore *store = [WKContentRuleListStore storeWithURL:folder];
  static id got;
  void (^take)(WKContentRuleList *, NSError *) = ^(WKContentRuleList *list, NSError *e) { got = list ?: e; };
  NSString *good = @"[{\"trigger\": {\"url-filter\": \"ads\"}, \"action\": {\"type\": \"block\"}}]";
  CHECK(WKContentRuleListStore.defaultStore == WKContentRuleListStore.defaultStore);
  for (NSString *bad in @[ @"[", @"{}", @"[{\"trigger\": {}, \"action\": {\"type\": \"block\"}}]" ]) {
    got = nil;
    [store compileContentRuleListForIdentifier:@"no ads/1" encodedContentRuleList:bad completionHandler:take];
    WAIT(got);
    CHECK([got isKindOfClass:[NSError class]] && [got code] == WKErrorContentRuleListStoreCompileFailed);
  }
  got = nil;
  [store compileContentRuleListForIdentifier:@"no ads/1" encodedContentRuleList:good completionHandler:take];
  WAIT(got);
  CHECK([got isKindOfClass:[WKContentRuleList class]] && [[got identifier] isEqual:@"no ads/1"]);
  WKUserContentController *content = [WKUserContentController new];
  [content addContentRuleList:got];
  [content removeContentRuleList:got];
  got = nil;
  [store getAvailableContentRuleListIdentifiers:^(NSArray *names) { got = names; }];
  WAIT(got);
  CHECK([got isEqual:@[ @"no ads/1" ]]);
  got = nil;
  [[WKContentRuleListStore storeWithURL:folder] lookUpContentRuleListForIdentifier:@"no ads/1" completionHandler:take];
  WAIT(got);
  CHECK([got isKindOfClass:[WKContentRuleList class]]);
  got = nil;
  [store removeContentRuleListForIdentifier:@"no ads/1" completionHandler:^(NSError *e) { got = e ?: @"gone"; }];
  WAIT(got);
  CHECK([got isEqual:@"gone"]);
  got = nil;
  [store lookUpContentRuleListForIdentifier:@"no ads/1" completionHandler:take];
  WAIT(got);
  CHECK([got isKindOfClass:[NSError class]] && [got code] == WKErrorContentRuleListStoreLookUpFailed);
}
void check_web(void) {
  check_rule_lists();
  check_old_web();
  check_transparent_web();
  static Pages *pages;
  pages = [Pages new];
  pages.said = [NSMutableArray array];
  WKWebView *web = [[WKWebView alloc] initWithFrame:CGRectMake(0, 20, 320, 160)
                                      configuration:[WKWebViewConfiguration new]];
  web.navigationDelegate = pages;
  [root().view addSubview:web];
  [web addObserver:pages forKeyPath:@"title" options:0 context:NULL];
  CHECK(!web.loading && !web.canGoBack && web.URL == nil);
  WKNavigation *n =
      [web loadHTMLString:@"<html><head><title>Tom &amp; J</title><style>b{}</style></head><body><h1>One</h1>"
                          @"<p>Text with <a href='two.html'>a link</a></p></body></html>"
                  baseURL:[NSURL URLWithString:@"https://example.com/dir/one.html"]];
  CHECK(web.loading);
  WAIT(pages.last);
  CHECK(pages.last == n);
  SAME([pages.said componentsJoinedByString:@"|"],
       @"policy -1 https://example.com/dir/one.html|start 1|commit|title Tom & J|finish 0");
  NEAR(web.estimatedProgress, 1, 0);
  SAME(web.URL.absoluteString, @"https://example.com/dir/one.html");
  __block id got = nil;
  [web evaluateJavaScript:@"document.title" completionHandler:^(id v, NSError *e) { got = v ?: e; }];
  WAIT(got);
  SAME(got, @"Tom & J");
  got = nil;
  [web evaluateJavaScript:@"document.body.innerText" completionHandler:^(id v, NSError *e) { got = v ?: e; }];
  WAIT(got);
  CHECK([got isKindOfClass:[NSString class]] && [got containsString:@"Text with a link"] &&
        ![got containsString:@"b{}"]);
  got = nil;
  [web evaluateJavaScript:@"f(1)" completionHandler:^(id v, NSError *e) { got = v ?: e; }];
  WAIT(got);
  CHECK([got isKindOfClass:[NSError class]] && [got code] == WKErrorJavaScriptExceptionOccurred &&
        [[got domain] isEqual:WKErrorDomain]);

  // A file, then back.
  NSString *file = [NSTemporaryDirectory() stringByAppendingPathComponent:@"page.txt"];
  [@"plain <b>" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  pages.last = nil;
  [web loadFileURL:[NSURL fileURLWithPath:file] allowingReadAccessToURL:[NSURL fileURLWithPath:NSTemporaryDirectory()]];
  WAIT(pages.last);
  CHECK(web.canGoBack && !web.canGoForward);
  INT(web.backForwardList.backList.count, 1);
  SAME(web.backForwardList.backItem.title, @"Tom & J");
  pages.last = nil;
  [pages.said removeAllObjects];
  CHECK([web goBack] != nil);
  WAIT(pages.last);
  CHECK(!web.canGoBack && web.canGoForward);
  SAME(pages.said.firstObject, @"policy 2 https://example.com/dir/one.html");
  SAME(web.title, @"Tom & J");

  // Nobody answers there, and the page that was there stays.
  pages.last = nil;
  [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"http://127.0.0.1:9/"]]];
  WAIT(pages.last);
  SAME(pages.said.lastObject, @"fail");
  SAME(pages.error.domain, NSURLErrorDomain);
  INT(pages.error.code, NSURLErrorCannotConnectToHost);
  SAME(web.URL.absoluteString, @"https://example.com/dir/one.html");
  CHECK(!web.loading);

  // Another #place in the page: the policy is asked, and then only the address and the list change.
  NSURL *place = [NSURL URLWithString:@"https://example.com/dir/one.html#two"];
  [pages.said removeAllObjects];
  [web loadRequest:[NSURLRequest requestWithURL:place]];
  WAIT(web.canGoBack);
  SAME(web.URL, place);
  SAME(web.title, @"Tom & J");
  CHECK(!web.loading && !web.canGoForward);
  CHECK([web goBack] != nil);
  WAIT(!web.canGoBack);
  SAME(web.URL.absoluteString, @"https://example.com/dir/one.html");
  SAME([pages.said componentsJoinedByString:@"|"], @"policy -1 https://example.com/dir/one.html#two");
  [web evaluateJavaScript:@"document.body.innerText" completionHandler:^(id v, NSError *e) { got = v ?: e; }];
  WAIT([got isKindOfClass:[NSString class]]);
  CHECK([got containsString:@"Text with a link"]);

  // A load that another one replaces fails, and the page and the address are the other one's.
  UITextView *text = web.scrollView.subviews.firstObject;
  void (^tap)(NSString *) = ^(NSString *link) {
    [text.delegate textView:text
        shouldInteractWithURL:[NSURL URLWithString:link]
                      inRange:NSMakeRange(0, 1)
                  interaction:UITextItemInteractionInvokeDefaultAction];
  };
  NSURLRequest *nobody = [NSURLRequest requestWithURL:[NSURL URLWithString:@"http://127.0.0.1:9/"]];
  NSString *plain = [NSURL fileURLWithPath:file].absoluteString;
  [pages.said removeAllObjects];
  pages.error = nil;
  pages.started = ^{ tap(plain); };
  WKNavigation *replaced = [web loadRequest:nobody];
  WAIT([pages.said.lastObject isEqual:@"finish 0"]);
  CHECK(pages.failed == replaced);
  INT(pages.error.code, NSURLErrorCancelled);
  SAME([pages.said componentsJoinedByString:@"|"],
       F(@"policy -1 http://127.0.0.1:9/|start 1|fail|policy 0 %@|start 1|commit|finish 0", plain));
  SAME(web.URL.absoluteString, plain);

  // The address that is shown, asked for by the app, loads again and has no second entry in the list, with a #place or
  // without. A link to the same #place moves there only.
  NSString *end = [plain stringByAppendingString:@"#end"];
  [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:end]]];
  WAIT([web.URL.absoluteString isEqual:end]);
  INT(web.backForwardList.backList.count, 2);
  for (NSString *address in @[ end, plain ]) {
    if (address == plain) {
      CHECK([web goBack] != nil);
      WAIT([web.URL.absoluteString isEqual:plain]);
    }
    NSUInteger back = web.backForwardList.backList.count, forward = web.backForwardList.forwardList.count;
    [address writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [pages.said removeAllObjects];
    pages.last = nil;
    WKNavigation *again = [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:address]]];
    CHECK(web.loading);
    WAIT(pages.last);
    CHECK(pages.last == again);
    SAME([pages.said componentsJoinedByString:@"|"], F(@"policy -1 %@|start 1|commit|finish 0", address));
    SAME(text.text, address);
    INT(web.backForwardList.backList.count, back);
    INT(web.backForwardList.forwardList.count, forward);
  }
  CHECK([web goForward] != nil);
  WAIT([web.URL.absoluteString isEqual:end]);
  [pages.said removeAllObjects];
  tap(end);
  WAIT(pages.said.count);
  INT(web.backForwardList.backList.count, 2);
  SAME([pages.said componentsJoinedByString:@"|"], F(@"policy 0 %@", end));
  CHECK([web goBack] != nil);
  WAIT([web.URL.absoluteString isEqual:plain]);

  // A link belongs to the page that is shown, not to the one that still loads.
  CHECK([web goBack] != nil);
  WAIT(!web.canGoBack && !web.loading);
  [pages.said removeAllObjects];
  pages.started = ^{
    pages.refuse = YES;
    tap(@"two.html");
  };
  [web loadRequest:nobody];
  WAIT(!web.loading);
  pages.refuse = NO;
  CHECK([pages.said containsObject:@"policy 0 https://example.com/dir/two.html"]);
  SAME(web.URL.absoluteString, @"https://example.com/dir/one.html");
  WAIT([pages.said containsObject:@"fail"]);

  // One that has not started has nothing to report.
  [pages.said removeAllObjects];
  [web loadRequest:nobody];
  [web stopLoading];
  WAIT(!web.loading);
  CHECK(![pages.said containsObject:@"fail"]);
  [web removeObserver:pages forKeyPath:@"title"];
  [web removeFromSuperview];

  button(@"Web", ^{
    pages.refuse = YES;
    [pages.said removeAllObjects];
    UIViewController *vc = [UIViewController new];
    vc.view = web;
    [root() presentViewController:vc animated:YES completion:nil];
  });
}

@interface SolidRenderer : MKOverlayRenderer
@end
@implementation SolidRenderer
- (void)drawMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale inContext:(CGContextRef)context {
  (void)zoomScale;
  CGContextSetRGBFillColor(context, 0.5, 0, 0.5, 1);
  CGContextFillRect(context, [self rectForMapRect:mapRect]);
}
@end

@interface Atlas : NSObject <MKMapViewDelegate>
@property (nonatomic) NSMutableArray *said;
@end
@implementation Atlas
- (MKAnnotationView *)mapView:(MKMapView *)map viewForAnnotation:(id<MKAnnotation>)a {
  if ([a isKindOfClass:[MKUserLocation class]]) return nil;
  MKAnnotationView *v = [map dequeueReusableAnnotationViewWithIdentifier:@"pin"];
  [_said addObject:v ? @"reused" : @"new"];
  if (!v) v = [[MKPinAnnotationView alloc] initWithAnnotation:a reuseIdentifier:@"pin"];
  v.annotation = a;
  v.canShowCallout = YES;
  v.rightCalloutAccessoryView = [UIButton buttonWithType:UIButtonTypeDetailDisclosure];
  v.rightCalloutAccessoryView.accessibilityLabel = @"Details";
  return v;
}
- (void)mapView:(MKMapView *)map regionDidChangeAnimated:(BOOL)animated { [_said addObject:@"region"]; }
- (void)mapView:(MKMapView *)map didSelectAnnotationView:(MKAnnotationView *)v {
  [_said addObject:F(@"selected %@", v.annotation.title)];
}
- (void)mapView:(MKMapView *)map annotationView:(MKAnnotationView *)v calloutAccessoryControlTapped:(UIControl *)c {
  NSLog(@"accessory %@", v.annotation.title);
}
- (MKOverlayRenderer *)mapView:(MKMapView *)map rendererForOverlay:(id<MKOverlay>)o {
  if ([o isKindOfClass:MKTileOverlay.class]) return [[MKTileOverlayRenderer alloc] initWithTileOverlay:(MKTileOverlay *)o];
  if ([o isKindOfClass:MKCircle.class]) return [[SolidRenderer alloc] initWithOverlay:o];
  MKPolylineRenderer *r = [[MKPolylineRenderer alloc] initWithPolyline:o];
  r.strokeColor = UIColor.blueColor;
  r.lineWidth = 3;
  return r;
}
@end
void check_map(void) {
  NEAR(MKMapSizeWorld.width, 268435456, 0);
  MKMapPoint middle = MKMapPointForCoordinate(CLLocationCoordinate2DMake(0, 0));
  NEAR(middle.x, 134217728, 1e-6);
  NEAR(middle.y, 134217728, 1e-6);
  CLLocationCoordinate2D paris = {48.8566, 2.3522}, back = MKCoordinateForMapPoint(MKMapPointForCoordinate(paris));
  NEAR(back.latitude, paris.latitude, 1e-9);
  NEAR(back.longitude, paris.longitude, 1e-9);
  NEAR(MKMetersPerMapPointAtLatitude(0), 0.1493, 1e-4);
  NEAR(MKMetersPerMapPointAtLatitude(60) * 2, MKMetersPerMapPointAtLatitude(0), 1e-9);
  MKCoordinateRegion near = MKCoordinateRegionMakeWithDistance(paris, 2000, 1000);
  NEAR(near.span.latitudeDelta, 2000 / 111200.0, 2e-5);
  NEAR(near.span.longitudeDelta, 1000 / (111320 * cos(paris.latitude * M_PI / 180)), 5e-5);
  MKMapRect joined = MKMapRectUnion(MKMapRectMake(0, 0, 2, 2), MKMapRectMake(5, 6, 1, 1));
  NEAR(joined.size.width, 6, 0);
  NEAR(joined.size.height, 7, 0);
  CHECK(MKMapRectIsNull(MKMapRectNull) && !MKMapRectIsNull(joined));
  SAME(thrown(^{
         [[MKMapView new]
             setRegion:MKCoordinateRegionMake(CLLocationCoordinate2DMake(100, 0), MKCoordinateSpanMake(1, 1))];
       }), NSInvalidArgumentException);

  static Atlas *atlas;
  atlas = [Atlas new];
  atlas.said = [NSMutableArray array];
  MKMapView *map = [[MKMapView alloc] initWithFrame:CGRectMake(0, 0, 300, 400)];
  map.region = MKCoordinateRegionMake(paris, MKCoordinateSpanMake(0.02, 0.1));
  map.delegate = atlas;
  [map layoutIfNeeded];
  NEAR(map.region.center.latitude, paris.latitude, 1e-4);
  NEAR(map.region.span.longitudeDelta, 0.1, 1e-9);
  CHECK(map.region.span.latitudeDelta > 0.08);  // grown to the shape of the view
  CGPoint p = [map convertCoordinate:map.centerCoordinate toPointToView:map];
  NEAR(p.x, 150, 1e-3);
  NEAR(p.y, 200, 1e-3);
  NEAR([map convertPoint:CGPointMake(0, 200) toCoordinateFromView:map].longitude, paris.longitude - 0.05, 1e-6);

  MKPointAnnotation *tower = [[MKPointAnnotation alloc] initWithCoordinate:paris title:@"Paris" subtitle:@"France"];
  [atlas.said removeAllObjects];
  [map addAnnotation:tower];
  NEAR([map viewForAnnotation:tower].center.x, 150, 0.01);
  [map removeAnnotation:tower];
  [map addAnnotation:tower];
  INT(map.annotations.count, 1);
  [map selectAnnotation:tower animated:NO];
  SAME(map.selectedAnnotations.firstObject, tower);
  SAME([atlas.said componentsJoinedByString:@", "], @"new, reused, selected Paris");
  [map deselectAnnotation:tower animated:NO];
  CLLocationCoordinate2D way[] = {{48.84, 2.32}, {48.87, 2.33}, {48.86, 2.39}};
  MKPolyline *line = [MKPolyline polylineWithCoordinates:way count:3];
  NEAR(line.coordinate.longitude, 2.355, 1e-6);
  [map addOverlay:line];
  CHECK([[map rendererForOverlay:line] isKindOfClass:[MKPolylineRenderer class]]);

  // Beyond 180° the world goes on with its other side.
  NEAR(MKCoordinateForMapPoint(MKMapPointMake(MKMapSizeWorld.width * 1.25, 0)).longitude, -90, 1e-9);
  NEAR(MKCoordinateForMapPoint(MKMapPointMake(MKMapSizeWorld.width, 0)).longitude, 180, 0);
  MKMapView *date = [[MKMapView alloc] initWithFrame:CGRectMake(0, 0, 300, 400)];
  date.region = MKCoordinateRegionMake(CLLocationCoordinate2DMake(0, 179), MKCoordinateSpanMake(4, 6));
  [date layoutIfNeeded];
  MKPointAnnotation *east = [[MKPointAnnotation alloc] initWithCoordinate:CLLocationCoordinate2DMake(0, -179)];
  [date addAnnotation:east];
  CHECK(![date viewForAnnotation:east].hidden);
  NEAR([date viewForAnnotation:east].center.x, 250, 0.01);
  NEAR([date convertPoint:CGPointMake(250, 200) toCoordinateFromView:date].longitude, -179, 1e-6);
  NEAR([date convertCoordinate:east.coordinate toPointToView:date].x, 250, 0.01);
  MKMapRect moved = date.visibleMapRect;
  moved.origin.x += 2 * MKMapSizeWorld.width / 360;
  date.visibleMapRect = moved;
  NEAR(date.centerCoordinate.longitude, -179, 1e-6);
  NEAR(date.region.span.longitudeDelta, 6, 1e-9);
  SAME(thrown(^{ date.region = date.region; }), nil);
  NEAR([date viewForAnnotation:east].center.x, 150, 0.01);

  // An overlay from the other side is drawn, and by a delegate that came after it.
  MKPolyline *equator =
      [MKPolyline polylineWithCoordinates:(CLLocationCoordinate2D[]){{0, 179}, {0, 179.9}} count:2];
  [date addOverlay:equator];
  SAME([date rendererForOverlay:equator], nil);
  date.delegate = atlas;
  uint8_t pixels[300 * 4] = {0};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef line200 = CGBitmapContextCreate(pixels, 300, 1, 8, sizeof pixels, rgb, kCGImageAlphaPremultipliedLast);
  CGContextTranslateCTM(line200, 0, 201);  // the row at 200 from the top
  CGContextScaleCTM(line200, 1, -1);
  [root().view addSubview:date];
  [date.subviews.firstObject.layer setNeedsDisplay];
  [date.layer renderInContext:line200];
  [date removeFromSuperview];
  CHECK([[date rendererForOverlay:equator] isKindOfClass:[MKPolylineRenderer class]]);
  SAME(hex(pixels + 4 * 70, 4), @"0000ffff");  // 2 to 1.1 degrees west of the middle: 50 to 95
  CHECK(![hex(pixels + 4 * 120, 4) isEqual:@"0000ffff"]);
  CGContextRelease(line200);

  // Custom MKOverlayRenderer drawMapRect:zoomScale:inContext: and coordinate conversions
  MKMapView *tiled = [[MKMapView alloc] initWithFrame:CGRectMake(0, 0, 128, 128)];
  tiled.delegate = atlas;
  tiled.visibleMapRect = MKMapRectWorld;
  [tiled layoutIfNeeded];
  MKCircle *solid = [MKCircle circleWithCenterCoordinate:CLLocationCoordinate2DMake(0, 0) radius:1000000];
  [tiled addOverlay:solid];
  MKOverlayRenderer *sr = [tiled rendererForOverlay:solid];
  CHECK([sr isKindOfClass:SolidRenderer.class]);
  MKMapPoint p0 = MKMapPointForCoordinate(CLLocationCoordinate2DMake(10, 20));
  MKMapPoint p1 = [sr mapPointForPoint:[sr pointForMapPoint:p0]];
  NEAR(p1.x, p0.x, 1e-6);
  NEAR(p1.y, p0.y, 1e-6);
  MKMapRect r0 = MKMapRectMake(1000, 2000, 3000, 4000);
  MKMapRect r1 = [sr mapRectForRect:[sr rectForMapRect:r0]];
  NEAR(r1.origin.x, r0.origin.x, 1e-6);
  NEAR(r1.size.height, r0.size.height, 1e-6);
  uint8_t px[4] = {0};
  CGContextRef dot = CGBitmapContextCreate(px, 1, 1, 8, 4, rgb, kCGImageAlphaPremultipliedLast);
  CGContextTranslateCTM(dot, -64, 65);
  CGContextScaleCTM(dot, 1, -1);
  [root().view addSubview:tiled];
  [tiled.subviews.firstObject.layer setNeedsDisplay];
  [tiled.layer renderInContext:dot];
  CHECK(px[0] > 100 && px[1] < 20 && px[2] > 100 && px[3] == 255);  // purple from SolidRenderer
  [tiled removeOverlay:solid];

  // MKTileOverlay + MKTileOverlayRenderer loading file:// PNG tiles
  NSString *tileDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"checkmap-tiles/0/0"];
  [NSFileManager.defaultManager createDirectoryAtPath:tileDir withIntermediateDirectories:YES attributes:nil error:nil];
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), YES, 1);
  [[UIColor colorWithRed:0 green:0.8 blue:0 alpha:1] setFill];
  UIRectFill(CGRectMake(0, 0, 16, 16));
  NSData *png = UIImagePNGRepresentation(UIGraphicsGetImageFromCurrentImageContext());
  UIGraphicsEndImageContext();
  for (NSString *n in @[@"0@1.png", @"0@2.png", @"0@3.png"])
    [png writeToFile:[tileDir stringByAppendingPathComponent:n] atomically:YES];
  NSString *tpl = [NSString stringWithFormat:@"file:///%@/checkmap-tiles/{z}/{x}/{y}@{scale}.png",
                                             [NSTemporaryDirectory() stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]]];
  MKTileOverlay *tiles = [[MKTileOverlay alloc] initWithURLTemplate:tpl];
  tiles.minimumZ = 0;
  tiles.maximumZ = 0;
  tiles.canReplaceMapContent = YES;
  MKTileOverlayPath samplePath = {0, 0, 0, 2};
  CHECK([[tiles URLForTilePath:samplePath].path hasSuffix:@"/0/0/0@2.png"]);
  __block NSData *loaded = nil;
  [tiles loadTileAtPath:samplePath result:^(NSData *d, NSError *e) { if (!e) loaded = d; }];
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:5];
  while (!loaded && until.timeIntervalSinceNow > 0)
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  CHECK(loaded.length == png.length);
  [tiled addOverlay:tiles];
  MKTileOverlayRenderer *tr = (MKTileOverlayRenderer *)[tiled rendererForOverlay:tiles];
  CHECK([tr isKindOfClass:MKTileOverlayRenderer.class]);
  [tiled.subviews.firstObject.layer setNeedsDisplay];
  [tiled.layer renderInContext:dot];  // kicks off async tile load
  until = [NSDate dateWithTimeIntervalSinceNow:5];
  while (until.timeIntervalSinceNow > 0) {
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    memset(px, 0, sizeof px);
    [tiled.subviews.firstObject.layer setNeedsDisplay];
    [tiled.layer renderInContext:dot];
    if (px[1] > 170 && px[0] < 30 && px[2] < 30) break;
  }
  CHECK(px[1] > 170 && px[0] < 30 && px[2] < 30);  // green tile rendered
  [tr reloadData];
  [tiled removeFromSuperview];
  CGContextRelease(dot);
  CGColorSpaceRelease(rgb);

  // Near a pole, before there is a size.
  MKMapView *north = [MKMapView new];
  north.region = MKCoordinateRegionMake(CLLocationCoordinate2DMake(87, 0), MKCoordinateSpanMake(1, 1));
  CHECK(north.region.span.latitudeDelta >= 0);
  SAME(thrown(^{ north.region = north.region; }), nil);

  // A callout takes touches only where it is seen.
  [map selectAnnotation:tower animated:NO];
  UIView *pin = [map viewForAnnotation:tower];
  CGPoint above = CGPointMake(150, pin.frame.origin.y - 20);
  CHECK([[map hitTest:above withEvent:nil] isDescendantOfView:pin]);
  map.hidden = YES;
  SAME([map hitTest:above withEvent:nil], nil);
  map.hidden = NO;
  map.centerCoordinate = CLLocationCoordinate2DMake(0, 0);
  CHECK(pin.hidden && ![[map hitTest:above withEvent:nil] isDescendantOfView:pin]);
  map.centerCoordinate = paris;
  [map deselectAnnotation:tower animated:NO];

  button(@"Map", ^{
    UIViewController *vc = [UIViewController new];
    vc.view = map;
    vc.modalPresentationStyle = UIModalPresentationFullScreen;
    [root() presentViewController:vc animated:NO completion:nil];
  });
}
