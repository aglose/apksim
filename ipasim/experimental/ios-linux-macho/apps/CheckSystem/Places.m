#import "Check.h"
#import <CoreLocation/CoreLocation.h>
#import <Network/Network.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <arpa/inet.h>

static double metres(double a, double b, double c, double d) {
  return [[[CLLocation alloc] initWithLatitude:a longitude:b]
      distanceFromLocation:[[CLLocation alloc] initWithLatitude:c longitude:d]];
}
void check_location(void) {
  // On WGS 84: Vincenty's own example (Flinders Peak to Buninyon), a degree along the equator and one along a meridian.
  NEAR(metres(-37.95103341666667, 144.42486788888889, -37.65282113888889, 143.92649552777777), 54972.271, 0.001);
  NEAR(metres(0, 0, 0, 1), 111319.491, 0.001);
  NEAR(metres(0, 0, 1, 0), 110574.389, 0.001);
  NEAR(metres(0, 179.5, 0, -179.5), 111319.491, 0.001);
  NEAR(metres(10, 20, 10, 20), 0, 0);
  NEAR(metres(0, 0, 0.5, 179.7), 19936288.579, 40000);  // where the formula gives up
  CHECK(CLLocationCoordinate2DIsValid(CLLocationCoordinate2DMake(90, -180)));
  CHECK(!CLLocationCoordinate2DIsValid(CLLocationCoordinate2DMake(90.1, 0)));
  CHECK(!CLLocationCoordinate2DIsValid(kCLLocationCoordinate2DInvalid));
  CLLocation *l = [[CLLocation alloc] initWithLatitude:1.5 longitude:-2.5];
  NEAR(l.verticalAccuracy, -1, 0);
  NEAR(l.speed, -1, 0);
  CHECK([l.description hasPrefix:@"<+1.50000000,-2.50000000> +/- 0.00m (speed -1.00 mps / course -1.00) @ "]);
  CLLocation *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[CLLocation class]
                                                       fromData:[NSKeyedArchiver archivedDataWithRootObject:l
                                                                                      requiringSecureCoding:YES
                                                                                                      error:NULL]
                                                          error:NULL];
  NEAR(back.coordinate.longitude, -2.5, 0);
  SAME(back.timestamp, l.timestamp);
  CLCircularRegion *r = [[CLCircularRegion alloc] initWithCenter:CLLocationCoordinate2DMake(0, 0) radius:120000
                                                      identifier:@"home"];
  CHECK([r containsCoordinate:CLLocationCoordinate2DMake(1, 0)] &&
        ![r containsCoordinate:CLLocationCoordinate2DMake(1, 1)]);
  __block NSError *error = nil;
  [[CLGeocoder new] geocodeAddressString:@"1 Main Street"
                       completionHandler:^(NSArray *marks, NSError *e) { error = e; }];
  WAIT(error);
  SAME(error.domain, kCLErrorDomain);
  INT(error.code, kCLErrorNetwork);
}

@interface Finder : NSObject <CLLocationManagerDelegate>
@property(nonatomic) CLLocationManager *manager;
@end
@implementation Finder
- (instancetype)init {
  if ((self = [super init])) {
    _manager = [CLLocationManager new];
    _manager.delegate = self;
  }
  return self;
}
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
  CHECK([NSThread isMainThread]);
  fprintf(stderr, "authorization %d\n", manager.authorizationStatus);
}
- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
  CLLocationCoordinate2D c = locations.lastObject.coordinate;
  status(F(@"at %.2f %.2f", c.latitude, c.longitude));
}
- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
  SAME(error.domain, kCLErrorDomain);
  status(F(@"location error %ld", (long)error.code));
}
@end
// Starts when it may, as most apps do.
@interface Starter : Finder
@end
@implementation Starter
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
  if (manager.authorizationStatus == kCLAuthorizationStatusAuthorizedWhenInUse) [manager startUpdatingLocation];
}
- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
  fprintf(stderr, "started\n");
  status(@"started");
}
@end
void check_finder(void) {
  static Finder *finder;
  button(@"Where", ^{
    finder = [Finder new];
    [finder.manager requestWhenInUseAuthorization];
    [finder.manager startUpdatingLocation];
  });
  button(@"Start", ^{
    [finder.manager stopUpdatingLocation];
    finder = [Starter new];
    [finder.manager requestWhenInUseAuthorization];
  });
  button(@"Once", ^{
    [finder.manager stopUpdatingLocation];
    [finder.manager requestLocation];
  });
}

// ---- The network ----
static NSMutableArray *gReports;
static void changed(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags flags, void *info) {
  [(__bridge NSMutableArray *)info addObject:@(flags)];
}
static void counted(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags flags, void *info) { ++*(int *)info; }
static __weak id gInfo;
static BOOL gInfoThere;
static void last(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags flags, void *info) {
  CHECK(SCNetworkReachabilitySetCallback(target, NULL, NULL));
  gInfoThere = gInfo != nil;
}
// A report that is on its way when the target is unscheduled does not arrive: usual code frees `info` right after that.
static void unscheduled(void) {
  static int calls;
  CFRunLoopRef loop = CFRunLoopGetCurrent();
  dispatch_queue_t queue = dispatch_queue_create("reports", NULL);
  SCNetworkReachabilityContext context = {0, &calls, NULL, NULL, NULL};
  SCNetworkReachabilityRef r = SCNetworkReachabilityCreateWithName(NULL, "example.com");
  CHECK(SCNetworkReachabilitySetCallback(r, counted, &context));
  for (int again = 0; again < 2; again++) {  // scheduled anew at once, one report comes and not two
    calls = 0;
    CHECK(SCNetworkReachabilityScheduleWithRunLoop(r, loop, kCFRunLoopDefaultMode));
    CHECK(SCNetworkReachabilityUnscheduleFromRunLoop(r, loop, kCFRunLoopDefaultMode));
    if (again) CHECK(SCNetworkReachabilityScheduleWithRunLoop(r, loop, kCFRunLoopDefaultMode));
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.1, false);
    INT(calls, again);
    INT(SCNetworkReachabilityUnscheduleFromRunLoop(r, loop, kCFRunLoopDefaultMode), again);
    calls = 0;
    dispatch_suspend(queue);
    CHECK(SCNetworkReachabilitySetDispatchQueue(r, queue));
    CHECK(SCNetworkReachabilitySetDispatchQueue(r, NULL));
    if (again) CHECK(SCNetworkReachabilitySetDispatchQueue(r, queue));
    dispatch_resume(queue);
    dispatch_sync(queue, ^{});
    INT(calls, again);
    CHECK(SCNetworkReachabilitySetDispatchQueue(r, NULL));
  }
  // `info` stays for the whole call, also when that takes the callback away.
  @autoreleasepool {
    NSMutableArray *info = [NSMutableArray array];
    gInfo = info;
    SCNetworkReachabilityContext retained = {0, (__bridge void *)info, CFRetain, CFRelease, NULL};
    CHECK(SCNetworkReachabilitySetCallback(r, last, &retained));
  }
  CHECK(gInfo != nil);
  CHECK(SCNetworkReachabilitySetDispatchQueue(r, queue));
  dispatch_sync(queue, ^{});
  CHECK(gInfoThere && !gInfo);
  CHECK(SCNetworkReachabilitySetDispatchQueue(r, NULL));
  CFRelease(r);

  // A report that never ran, for its thread has ended, keeps nothing.
  @autoreleasepool {
    NSMutableArray *info = [NSMutableArray array];
    gInfo = info;
    [NSThread detachNewThreadWithBlock:^{
      SCNetworkReachabilityContext retained = {0, (__bridge void *)info, CFRetain, CFRelease, NULL};
      SCNetworkReachabilityRef target = SCNetworkReachabilityCreateWithName(NULL, "example.com");
      CHECK(SCNetworkReachabilitySetCallback(target, counted, &retained));
      CHECK(SCNetworkReachabilityScheduleWithRunLoop(target, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode));
      CHECK(SCNetworkReachabilityUnscheduleFromRunLoop(target, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode));
      CFRelease(target);
    }];
  }
  WAIT(!gInfo);
}
void check_reachability(void) {
  struct sockaddr_in any = {.sin_len = sizeof any, .sin_family = AF_INET}, loop = any;
  loop.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  SCNetworkReachabilityRef r = SCNetworkReachabilityCreateWithAddress(NULL, (struct sockaddr *)&any);
  SCNetworkReachabilityRef l = SCNetworkReachabilityCreateWithAddress(NULL, (struct sockaddr *)&loop);
  SCNetworkReachabilityFlags flags = 99;
  CHECK(SCNetworkReachabilityGetFlags(r, &flags));
  INT(flags, kSCNetworkReachabilityFlagsReachable);
  CHECK(SCNetworkReachabilityGetFlags(l, &flags));
  INT(flags, kSCNetworkReachabilityFlagsReachable | kSCNetworkReachabilityFlagsIsLocalAddress);
  CHECK(!SCNetworkReachabilityCreateWithName(NULL, ""));
  INT(SCError(), kSCStatusInvalidArgument);
  INT(CFGetTypeID(r), SCNetworkReachabilityGetTypeID());
  CFRelease(r);
  CFRelease(l);
  char text[INET6_ADDRSTRLEN];
  struct in6_addr six;
  INT(inet_pton(AF_INET6, "2001:db8:0:0:1:0:0:1", &six), 1);
  SAME(@(inet_ntop(AF_INET6, &six, text, sizeof text)), @"2001:db8::1:0:0:1");
  SAME(@(inet_ntoa(loop.sin_addr)), @"127.0.0.1");
  CHECK(!CNCopyCurrentNetworkInfo(CFSTR("en0")));
  unscheduled();

  static SCNetworkReachabilityRef watched;
  static nw_path_monitor_t monitor;
  gReports = [NSMutableArray array];
  watched = SCNetworkReachabilityCreateWithName(NULL, "example.com");
  SCNetworkReachabilityContext context = {0, (__bridge void *)gReports, NULL, NULL, NULL};
  CHECK(SCNetworkReachabilitySetCallback(watched, changed, &context));
  CHECK(SCNetworkReachabilityScheduleWithRunLoop(watched, CFRunLoopGetMain(), kCFRunLoopCommonModes));
  monitor = nw_path_monitor_create();
  dispatch_queue_t queue = dispatch_queue_create("paths", NULL);
  nw_path_monitor_set_queue(monitor, queue);
  nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
    CHECK(![NSThread isMainThread]);
    nw_path_status_t s = nw_path_get_status(path);
    BOOL wifi = nw_path_uses_interface_type(path, nw_interface_type_wifi);
    dispatch_async(dispatch_get_main_queue(), ^{ [gReports addObject:F(@"path %d%@", s, wifi ? @" wifi" : @"")]; });
  });
  nw_path_monitor_start(monitor);
  WAIT(gReports.count == 2);
  CHECK([gReports containsObject:@(kSCNetworkReachabilityFlagsReachable)] && [gReports containsObject:@"path 1 wifi"]);
  [gReports removeAllObjects];
  button(@"Network", ^{
    NSArray *sorted = [[gReports valueForKey:@"description"] sortedArrayUsingSelector:@selector(compare:)];
    [gReports removeAllObjects];
    status(F(@"reports: %@", [sorted componentsJoinedByString:@", "]));
  });
}
