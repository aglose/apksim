// The date that a test chooses: who reads it in C and Objective-C, what waits for a date, what only counts, and what the system says when somebody
// sets the clock. Every line of the log begins with a word that check.py looks for; the clock itself is set from there.
#import <AVFoundation/AVFoundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <GameKit/GameKit.h>
#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#include <mach/clock.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <sqlite3.h>
#include <sys/event.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

static double up(void) { return mach_absolute_time() / 1e9; }

// ---- Who tells the date: all in milliseconds since 1970 ----
static long long ms(double s) { return llround(s * 1000); }
// A certificate that signed itself, valid from 2020 to 2049; its key is gone.
static NSString *const kCertificate =
    @"MIIBfjCCASWgAwIBAgIUbvbpS2YmaKOwS81pfN3rt5HFzR8wCgYIKoZIzj0EAwIwFTETMBEGA1UEAwwKY2xvY2sgdGVzdDAeFw0yMDAxMDEwMDAwMDBaFw00OTAxMDEw"
    @"MDAwMDBaMBUxEzARBgNVBAMMCmNsb2NrIHRlc3QwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAATwziP+wUWUb3RGctQvcnt52fk0i6Kg9ySdOa8M92PbaKa2qzSUd37v"
    @"K9UtBlpAJWifwek3IL7tAPw8+VoYLrU4o1MwUTAdBgNVHQ4EFgQUn/XxyBRKDLuMpKIsIaSTqSEbpNAwHwYDVR0jBBgwFoAUn/XxyBRKDLuMpKIsIaSTqSEbpNAwDwYD"
    @"VR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNHADBEAiAxQiM3LPIcV65VjBZFAuxOY6yzabiJibHdveKJw50kuwIgaZk7Mjc/GRORwfK+6kop0AGtbTM42myrJu9Ftn83"
    @"pIU=";
static void trust(void) {
  SecCertificateRef c = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)[[NSData alloc] initWithBase64EncodedString:kCertificate options:0]);
  SecPolicyRef policy = SecPolicyCreateBasicX509();
  SecTrustRef t = NULL;
  SecTrustCreateWithCertificates(c, policy, &t);
  SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef)@[ (__bridge id)c ]);
  bool now = SecTrustEvaluateWithError(t, NULL);
  long long when = ms(SecTrustGetVerifyTime(t) + kCFAbsoluteTimeIntervalSince1970);
  SecTrustSetVerifyDate(t, (__bridge CFDateRef)[NSDate dateWithTimeIntervalSince1970:2.6e9]);  // 2052
  printf("TRUST now=%d when=%lld then=%d\n", now, when, SecTrustEvaluateWithError(t, NULL));
  CFRelease(t), CFRelease(policy), CFRelease(c);
}
static void readers(void) {
  struct timeval tv;
  struct timespec ts;
  gettimeofday(&tv, NULL);
  clock_gettime(CLOCK_REALTIME, &ts);
  NSMutableString *s = [NSMutableString stringWithFormat:@"READ time=%lld gettimeofday=%lld clock_gettime=%lld nsec=%lld", time(NULL) * 1000LL,
                                                         tv.tv_sec * 1000LL + tv.tv_usec / 1000, ts.tv_sec * 1000LL + ts.tv_nsec / 1000000,
                                                         (long long)(clock_gettime_nsec_np(CLOCK_REALTIME) / 1000000)];
  clock_serv_t calendar;
  mach_timespec_t mt;
  host_get_clock_service(mach_host_self(), CALENDAR_CLOCK, &calendar);
  clock_get_time(calendar, &mt);
  [s appendFormat:@" mach=%lld", mt.tv_sec * 1000LL + mt.tv_nsec / 1000000];
  [s appendFormat:@" walltime=%lld", -(long long)dispatch_walltime(NULL, 0) / 1000000];
  [s appendFormat:@" cf=%lld", ms(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)];
  [s appendFormat:@" nsdate=%lld", ms(NSDate.date.timeIntervalSince1970)];
  sqlite3 *db;
  sqlite3_stmt *q;
  sqlite3_open(":memory:", &db);
  sqlite3_prepare_v2(db, "SELECT CAST(round((julianday('now') - 2440587.5) * 86400) AS INTEGER) * 1000", -1, &q, NULL);
  sqlite3_step(q);
  [s appendFormat:@" sqlite=%lld", sqlite3_column_int64(q, 0)];
  sqlite3_finalize(q);
  sqlite3_close(db);
  puts(s.UTF8String);

  struct timeval boot;
  size_t n = sizeof boot;
  sysctlbyname("kern.boottime", &boot, &n, NULL, 0);
  printf("ALSO boot=%lld uptime=%lld monotonic=%lld media=%lld processinfo=%lld\n", boot.tv_sec * 1000LL, ms(up()), (long long)(clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1000000),
         ms(CACurrentMediaTime()), ms(NSProcessInfo.processInfo.systemUptime));
  trust();
}

// ---- What waits for a date an hour from now, by each way that there is ----
static void fired(NSString *what) { printf("FIRED %s\n", what.UTF8String); }
@interface Later : NSObject
@end
@implementation Later
+ (void)late { fired(@"perform"); }
@end
static dispatch_source_t gSource;
static void arm(void) {
  enum { HOUR = 3600 };
  struct timespec at;
  clock_gettime(CLOCK_REALTIME, &at);
  at.tv_sec += HOUR;
  [NSTimer scheduledTimerWithTimeInterval:HOUR repeats:NO block:^(NSTimer *t) { fired(@"timer"); }];
  __block int beats = 0;
  NSTimer *beat = [NSTimer scheduledTimerWithTimeInterval:1000 repeats:YES block:^(NSTimer *t) {  // once for the three that are missed
    fired([NSString stringWithFormat:@"beat %d next %lld", ++beats, ms(t.fireDate.timeIntervalSince1970)]);
  }];
  printf("BEAT %lld\n", ms(beat.fireDate.timeIntervalSince1970));
  [NSRunLoop.mainRunLoop addTimer:[[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSince1970:at.tv_sec] interval:0 repeats:NO block:^(NSTimer *t) { fired(@"firedate"); }]
                          forMode:NSRunLoopCommonModes];
  [Later performSelector:@selector(late) withObject:nil afterDelay:HOUR];
  [NSThread detachNewThreadWithBlock:^{
    [NSTimer scheduledTimerWithTimeInterval:HOUR repeats:NO block:^(NSTimer *t) { fired(@"thread"); }];
    [NSRunLoop.currentRunLoop run];
  }];
  dispatch_after(dispatch_walltime(&at, 0), dispatch_get_main_queue(), ^{ fired(@"wall main"); });
  dispatch_after(dispatch_walltime(&at, 0), dispatch_get_global_queue(0, 0), ^{ fired(@"wall global"); });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, HOUR * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ fired(@"uptime main"); });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, HOUR * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ fired(@"uptime global"); });
  gSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_timer(gSource, dispatch_walltime(NULL, 1000 * NSEC_PER_SEC), 1000 * NSEC_PER_SEC, 0);
  dispatch_source_set_event_handler(gSource, ^{ fired([NSString stringWithFormat:@"source %lu", dispatch_source_get_data(gSource)]); });
  dispatch_resume(gSource);
  [NSThread detachNewThreadWithBlock:^{
    int q = kqueue();
    struct kevent k;
    EV_SET(&k, 1, EVFILT_TIMER, EV_ADD | EV_ONESHOT, NOTE_SECONDS | NOTE_ABSOLUTE, at.tv_sec, NULL);
    if (kevent(q, &k, 1, &k, 1, NULL) == 1) fired(@"kevent");
    close(q);
  }];
  UNMutableNotificationContent *c = [UNMutableNotificationContent new];
  c.title = @"An hour";
  NSDateComponents *when = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond
                                                         fromDate:[NSDate dateWithTimeIntervalSince1970:at.tv_sec]];
  UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
  [center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:@"interval" content:c trigger:[UNTimeIntervalNotificationTrigger triggerWithTimeInterval:HOUR repeats:NO]]
           withCompletionHandler:nil];
  [center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:@"calendar" content:c trigger:[UNCalendarNotificationTrigger triggerWithDateMatchingComponents:when repeats:NO]]
           withCompletionHandler:^(NSError *e) { puts("ARMED"); }];
}

// ---- What may not hang while the date stands still. Each begins with 0.3 seconds, or a second for the request ----
static void took(const char *what, double since) { printf("TOOK %s %d\n", what, (int)((up() - since) * 1000)); }
static NSDate *soon(void) { return [NSDate dateWithTimeIntervalSinceNow:0.3]; }
static void waits(UIView *box) {
  double start = up();
  [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:NO block:^(NSTimer *t) { took("timer", start); }];
  __block int n = 0;
  [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *t) { if (++n == 3) { took("repeating", start); [t invalidate]; } }];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ took("after", start); });
  [UIView animateWithDuration:0.3 animations:^{ box.transform = CGAffineTransformMakeTranslation(40, 0); } completion:^(BOOL done) { box.transform = CGAffineTransformIdentity; took("animation", start); }];
  void (^thread)(const char *, void (^)(void)) = ^(const char *what, void (^wait)(void)) {
    [NSThread detachNewThreadWithBlock:^{ double begun = up(); wait(); took(what, begun); }];
  };
  thread("sleepUntilDate", ^{ [NSThread sleepUntilDate:soon()]; });
  thread("condition", ^{ NSCondition *c = [NSCondition new]; [c lock]; [c waitUntilDate:soon()]; [c unlock]; });
  thread("lock", ^{ NSLock *l = [NSLock new]; [l lock]; [l lockBeforeDate:soon()]; [l unlock]; });
  thread("conditionLock", ^{ [[[NSConditionLock alloc] initWithCondition:0] lockWhenCondition:1 beforeDate:soon()]; });
  thread("runUntilDate", ^{ [NSRunLoop.currentRunLoop addPort:[NSMachPort port] forMode:NSDefaultRunLoopMode]; [NSRunLoop.currentRunLoop runUntilDate:soon()]; });
  thread("semaphore", ^{ dispatch_semaphore_wait(dispatch_semaphore_create(0), dispatch_walltime(NULL, 300 * NSEC_PER_MSEC)); });
  thread("group", ^{ dispatch_group_t g = dispatch_group_create(); dispatch_group_enter(g); dispatch_group_wait(g, dispatch_walltime(NULL, 300 * NSEC_PER_MSEC)); dispatch_group_leave(g); });
  thread("pthread", ^{
    pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
    pthread_cond_t c = PTHREAD_COND_INITIALIZER;
    struct timespec at;
    clock_gettime(CLOCK_REALTIME, &at);
    if ((at.tv_nsec += 300000000) >= 1000000000) at.tv_sec++, at.tv_nsec -= 1000000000;
    pthread_mutex_lock(&m);
    while (!pthread_cond_timedwait(&c, &m, &at)) {}
    pthread_mutex_unlock(&m);
  });
  GKGameActivity *game = [[GKGameActivity alloc] initWithDefinition:[[NSClassFromString(@"GKGameActivityDefinition") alloc] init]];
  [game start];
  [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:NO block:^(NSTimer *t) { [game pause]; printf("TOOK activity %d\n", (int)(game.duration * 1000)); }];
  // A server that takes the connection and says nothing.
  int s = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t size = sizeof a;
  bind(s, (struct sockaddr *)&a, size);
  listen(s, 1);
  getsockname(s, (struct sockaddr *)&a, &size);
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%d/", ntohs(a.sin_port)]]];
  r.timeoutInterval = 1;
  [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *answer, NSError *e) {
    close(s);
    if (e.code == NSURLErrorTimedOut) took("request", start);
  }] resume];
}

// ---- What comes while a block of the main queue runs the loop, which holds back the rest of that queue ----
static double gArrived, gDay;
static void notify(NSString *identifier, double seconds) {
  UNMutableNotificationContent *c = [UNMutableNotificationContent new];
  c.title = @"Soon";
  [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:[UNNotificationRequest requestWithIdentifier:identifier content:c
      trigger:[UNTimeIntervalNotificationTrigger triggerWithTimeInterval:seconds repeats:NO]] withCompletionHandler:^(NSError *e) { puts("ASKED"); }];
}
static void notifyIn(double seconds) { notify(@"soon", seconds); }
// The first is taken back, and the date on which it would have come is close before the second's.
static void pair(void) {
  notify(@"first", 10);
  notify(@"second", 10.05);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    [UNUserNotificationCenter.currentNotificationCenter removePendingNotificationRequestsWithIdentifiers:@[ @"first" ]];
    puts("REMOVED");
  });
}
// The delegate, told of one, runs the loop until the two others have come: one of the same moment and one of a later.
static NSCountedSet *gChain;
static void chain(void) {
  gChain = [NSCountedSet set];
  notify(@"chain", 1);
  notify(@"with it", 1);
  notify(@"after it", 1.5);
}
static void waitForChain(void) {
  double end = up() + 5;
  while (gChain.count < 3 && up() < end) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  printf("CHAIN %lu\n", (unsigned long)gChain.count);
}
// Nothing is done for a while, so what comes meanwhile is done at once after it.
static void block(void) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{  // no animation of the button is left
    puts("BLOCKED");
    [NSThread sleepForTimeInterval:2];
  });
}
static void nested(void) {
  dispatch_async(dispatch_get_main_queue(), ^{
    double start = up();
    gArrived = gDay = 0;
    notifyIn(1);
    while ((!gArrived || !gDay) && up() < start + 8) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    printf("NESTED notification=%d day=%d\n", gArrived ? (int)((gArrived - start) * 1000) : -1, gDay ? (int)((gDay - start) * 1000) : -1);
  });
}
// ---- A timer of the default mode, which a scroll view that follows a finger holds back ----
static void beatHeld(void) {
  __block int n = 0;
  [NSTimer scheduledTimerWithTimeInterval:1000 repeats:YES block:^(NSTimer *t) { printf("HELD %d %lld\n", ++n, ms(t.fireDate.timeIntervalSince1970)); }];
  puts("HOLDING");
}
// ---- How long a transfer took, by a player's log ----
static AVPlayer *gPlayer;
static void play(void) {
  const char *stream = getenv("CHECKCLOCK_STREAM");  // of check.py's server; tests/monkey.py has none
  if (!stream) { puts("NO STREAM"); return; }
  gPlayer = [AVPlayer playerWithURL:[NSURL URLWithString:@(stream)]];
  [gPlayer play];
  [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *t) {
    AVPlayerItemAccessLogEvent *e = gPlayer.currentItem.accessLog.events.firstObject;
    if (e.numberOfMediaRequests < 2 || e.observedBitrate <= 0) return;
    printf("LOG requests=%ld bytes=%lld took=%d bitrate=%lld\n", (long)e.numberOfMediaRequests, e.numberOfBytesTransferred, (int)(e.transferDuration * 1000), (long long)e.observedBitrate);
    [t invalidate];
    [gPlayer replaceCurrentItemWithPlayerItem:nil];
  }];
}

@interface App : UIResponder <UIApplicationDelegate, UNUserNotificationCenterDelegate>
@property(nonatomic) UIWindow *window;
@end
@implementation App {
  UILabel *_date;
  UIView *_box;
}
- (void)act:(UIButton *)b {
  if (b.tag == 0) readers();
  else if (b.tag == 1) arm();
  else if (b.tag == 2) waits(_box);
  else if (b.tag == 3) nested();
  else if (b.tag == 4) beatHeld();
  else if (b.tag == 5) notifyIn(3600);
  else if (b.tag == 6) play();
  else if (b.tag == 7) pair();
  else if (b.tag == 8) chain();
  else block();
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  setvbuf(stdout, NULL, _IOLBF, 0);
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  for (NSString *name in @[ NSSystemClockDidChangeNotification, NSCalendarDayChangedNotification, UIApplicationSignificantTimeChangeNotification ])
    [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
      printf("SAID %s %d%d\n", name.UTF8String, n.userInfo != nil, NSThread.isMainThread);
      if (name == NSCalendarDayChangedNotification) gDay = up();
      [self show];
    }];
  UNUserNotificationCenter.currentNotificationCenter.delegate = self;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  UIViewController *root = [UIViewController new];
  root.view.backgroundColor = UIColor.whiteColor;
  _date = [[UILabel alloc] initWithFrame:CGRectMake(20, 80, 350, 90)];
  _date.numberOfLines = 0;
  [root.view addSubview:_date];
  _box = [[UIView alloc] initWithFrame:CGRectMake(20, 290, 40, 20)];
  _box.backgroundColor = UIColor.systemBlueColor;
  [root.view addSubview:_box];
  NSArray *names = @[ @"Read", @"Arm", @"Wait", @"Nested", @"Hold", @"Hour", @"Play", @"Pair", @"Chain", @"Block" ];
  for (NSUInteger i = 0; i < names.count; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.tag = (NSInteger)i;
    b.frame = CGRectMake(20 + 70 * (i % 5), 180 + 50 * (i / 5) + 10, 66, 44);
    [b setTitle:names[i] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(act:) forControlEvents:UIControlEventTouchUpInside];
    [root.view addSubview:b];
  }
  UIDatePicker *p = [[UIDatePicker alloc] initWithFrame:CGRectMake(20, 320, 350, 200)];
  p.preferredDatePickerStyle = UIDatePickerStyleWheels;
  [root.view addSubview:p];
  UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(20, 560, 350, 200)];
  scroll.contentSize = CGSizeMake(350, 2000);
  scroll.backgroundColor = UIColor.lightGrayColor;
  [root.view addSubview:scroll];
  self.window.rootViewController = root;
  [self.window makeKeyAndVisible];
  [self show];
  return YES;
}
- (void)show {
  NSDateFormatter *f = [NSDateFormatter new];
  f.dateFormat = @"EEEE d MMMM yyyy HH:mm:ss.SSS";
  _date.text = [f stringFromDate:NSDate.date];
}
- (void)applicationSignificantTimeChange:(UIApplication *)app { puts("SAID delegate"); }
- (void)userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)n withCompletionHandler:(void (^)(UNNotificationPresentationOptions))done {
  gArrived = up();
  fired([@"notification " stringByAppendingString:n.request.identifier]);
  done(UNNotificationPresentationOptionNone);
  BOOL waits = gChain && !gChain.count;
  [gChain addObject:n.request.identifier];
  if (waits) waitForChain();
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(App.class)); }
}
