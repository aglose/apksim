#import "Bench.h"
#import <stdatomic.h>

static _Atomic NSInteger sAlive;

@interface Token : NSObject
@end
@implementation Token
- (instancetype)init {
  if ((self = [super init])) atomic_fetch_add(&sAlive, 1);
  return self;
}
- (void)dealloc { atomic_fetch_sub(&sAlive, 1); }
@end

// ARC turns the autorelease of an object nobody uses into a release; what CoreFoundation autoreleases it leaves alone.
static void Autoreleased(void) { CFAutorelease(CFBridgingRetain([Token new])); }

@interface PoolBench : Bench
@end

@implementation PoolBench

+ (NSString *)title { return @"Autorelease pools"; }

- (void)run {
  const NSInteger total = 100000;
  __block NSInteger most = 0;
  double single = Milliseconds(^{
    @autoreleasepool {
      for (NSInteger i = 0; i < total; i++) {
        Autoreleased();
      }
      most = sAlive;
    }
  });
  EXPECT_EQUAL(@(most), @(total));
  EXPECT(sAlive == 0, @"%ld are left", (long)sAlive);

  most = 0;
  double nested = Milliseconds(^{
    for (NSInteger i = 0; i < total / 100; i++) {
      @autoreleasepool {
        for (NSInteger j = 0; j < 100; j++) {
          Autoreleased();
        }
        most = MAX(most, sAlive);
      }
    }
  });
  EXPECT_EQUAL(@(most), @100);
  EXPECT(sAlive == 0, @"%ld are left", (long)sAlive);

  // A thread's pool is drained when it ends; so is the one around a queue's block, sooner or later.
  dispatch_semaphore_t ended = dispatch_semaphore_create(0);
  id observer = [NSNotificationCenter.defaultCenter addObserverForName:NSThreadWillExitNotification object:nil queue:nil
                                                            usingBlock:^(NSNotification *note) { dispatch_semaphore_signal(ended); }];
  [NSThread detachNewThreadWithBlock:^{
    @autoreleasepool {
      for (int i = 0; i < 1000; i++) {
        Autoreleased();
      }
    }
  }];
  EXPECT(dispatch_semaphore_wait(ended, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0);
  [NSNotificationCenter.defaultCenter removeObserver:observer];
  EXPECT(sAlive == 0, @"%ld are left of the thread", (long)sAlive);

  // Weak references become nil, in variables, tables and arrays of pointers.
  __weak Token *weak = nil;
  NSHashTable *table = [NSHashTable weakObjectsHashTable];
  NSMapTable *map = [NSMapTable strongToWeakObjectsMapTable];
  NSPointerArray *pointers = [NSPointerArray weakObjectsPointerArray];
  @autoreleasepool {
    Token *token = [Token new];
    weak = token;
    [table addObject:token];
    [map setObject:token forKey:@"token"];
    [pointers addPointer:(__bridge void *)token];
    EXPECT(weak == token && [table containsObject:token] && [map objectForKey:@"token"] == token);
  }
  @autoreleasepool {
    EXPECT(weak == nil && table.allObjects.count == 0 && [map objectForKey:@"token"] == nil);
    EXPECT(pointers.count == 1 && [pointers pointerAtIndex:0] == NULL);
  }
  self.numbers = [NSString stringWithFormat:@"%ld objects: one pool %.0f ms, %ld pools %.0f ms", (long)total, single, (long)total / 100, nested];
}

@end

// A page like many: a repeating timer, an observer, a block that calls back, a child and a big buffer.
@interface HeavyController : UIViewController
@property (nonatomic, copy) void (^onAppear)(void);
@property (nonatomic, copy) void (^onClose)(void);
@property (nonatomic) BOOL warned;
@property (nonatomic, strong) NSMutableData *buffer;
@end

@implementation HeavyController {
  NSTimer *_timer;
  id _observer;
  Token *_token;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  _token = [Token new];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  self.buffer = [NSMutableData dataWithLength:1 << 20];
  UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(20, 120, 280, 40)];
  field.placeholder = @"Heavy page";
  [self.view addSubview:field];
  __weak HeavyController *weak = self;
  UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithTitle:@"Close" image:nil identifier:nil
                                                                                                 handler:^(UIAction *action) { [weak close]; }]];
  button.frame = CGRectMake(20, 180, 100, 44);
  [self.view addSubview:button];
  UIViewController *child = [UIViewController new];
  [self addChildViewController:child];
  [self.view addSubview:child.view];
  child.view.frame = CGRectMake(20, 240, 100, 100);
  [child didMoveToParentViewController:self];
  _timer = [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *timer) { weak.view.tag++; }];
  _observer = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:nil
                                                          usingBlock:^(NSNotification *note) { weak.buffer = nil; }];
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  void (^then)(void) = self.onAppear;
  self.onAppear = nil;
  if (then) then();
}

- (void)didReceiveMemoryWarning {
  [super didReceiveMemoryWarning];
  self.warned = YES;
}

- (void)close {
  if (self.onClose) self.onClose();
}

- (void)dealloc {
  [_timer invalidate];
  [NSNotificationCenter.defaultCenter removeObserver:_observer];
}

@end

@interface LeakBench : Bench
@end

@implementation LeakBench {
  NSPointerArray *_pages;
  NSInteger _round, _before;
}

+ (NSString *)title { return @"View controllers"; }

- (void)startWithCompletion:(void (^)(void))completion {
  _pages = [NSPointerArray weakObjectsPointerArray];
  _before = sAlive;
  [self next:completion];
}

// Six rounds, by turns presented and pushed, every third animated.
- (void)next:(void (^)(void))completion {
  if (_round == 6) {
    [self finish:completion];
    return;
  }
  UIViewController *host = self.host;
  BOOL animated = _round % 3 == 0, pushed = _round % 2;
  HeavyController *page = [HeavyController new];
  [_pages addPointer:(__bridge void *)page];
  __weak HeavyController *weak = page;
  page.onAppear = ^{
    HeavyController *shown = weak;
    EXPECT(shown.view.window != nil && shown.buffer.length == 1 << 20);
    if (pushed) EXPECT(host.navigationController.topViewController == shown && shown.navigationController != nil);
    else EXPECT(host.presentedViewController == shown || host.navigationController.presentedViewController == shown);
    [shown didReceiveMemoryWarning];
    [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidReceiveMemoryWarningNotification object:UIApplication.sharedApplication];
    EXPECT(shown.warned && shown.buffer == nil);
    [shown close];
  };
  void (^after)(void) = ^{
    self->_round++;
    // UIKit may hold on until the end of the transition's turn of the run loop.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{ [self next:completion]; });
  };
  if (pushed) {
    page.onClose = ^{
      // In another turn: this one is still inside -viewDidAppear:.
      dispatch_async(dispatch_get_main_queue(), ^{
        [host.navigationController popViewControllerAnimated:animated];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, animated ? NSEC_PER_SEC : NSEC_PER_SEC / 20), dispatch_get_main_queue(), after);
      });
    };
    [host.navigationController pushViewController:page animated:animated];
  } else {
    page.modalPresentationStyle = _round == 0 ? UIModalPresentationPageSheet : UIModalPresentationFullScreen;
    page.onClose = ^{
      dispatch_async(dispatch_get_main_queue(), ^{ [host dismissViewControllerAnimated:animated completion:after]; });
    };
    [host presentViewController:page animated:animated completion:nil];
  }
}

- (void)finish:(void (^)(void))completion {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
    NSUInteger left = 0;
    for (NSUInteger i = 0; i < self->_pages.count; i++) {
      if ([self->_pages pointerAtIndex:i]) {
        left++;
        [self fail:[NSString stringWithFormat:@"round %lu leaked its view controller", (unsigned long)i]];
      }
    }
    EXPECT(sAlive == self->_before, @"%ld tokens are left", (long)(sAlive - self->_before));
    EXPECT(self.host.navigationController.viewControllers.count == 1 && !self.host.presentedViewController);
    self.numbers = [NSString stringWithFormat:@"%lu opened and closed, %lu leaked", (unsigned long)self->_pages.count, (unsigned long)left];
    completion();
  });
}

@end
