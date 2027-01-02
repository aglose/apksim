#import "Tracking.h"
#import "DYRuntime.h"

static NSMutableArray<NSString *> *sScreens;
static NSUInteger sActions;

@implementation DYTracker
+ (NSArray<NSString *> *)screens { return [sScreens copy] ?: @[]; }
+ (NSUInteger)actions { return sActions; }
@end

@implementation UIViewController (DYTracking)

+ (void)load {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ DYSwizzle(self, @selector(viewDidAppear:), @selector(dy_viewDidAppear:)); });
}

- (void)dy_viewDidAppear:(BOOL)animated {
  [self dy_viewDidAppear:animated];  // the original
  NSString *name = NSStringFromClass(self.class);
  if ([name hasPrefix:@"UI"] || [name hasPrefix:@"_"]) return;
  if (!sScreens) sScreens = [NSMutableArray array];
  [sScreens addObject:[name stringByReplacingOccurrencesOfString:@"ViewController" withString:@""]];
}

@end

@implementation UIControl (DYTracking)

+ (void)load {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ DYSwizzle(self, @selector(sendAction:to:forEvent:), @selector(dy_sendAction:to:forEvent:)); });
}

- (void)dy_sendAction:(SEL)action to:(id)target forEvent:(UIEvent *)event {
  sActions++;
  [self dy_sendAction:action to:target forEvent:event];
}

@end
