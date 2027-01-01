#import "Bench.h"
#import <mach/mach_time.h>
#import <objc/runtime.h>

double Milliseconds(void (NS_NOESCAPE ^work)(void)) {
  static mach_timebase_info_data_t base;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ mach_timebase_info(&base); });
  uint64_t start = mach_absolute_time();
  work();
  return (double)(mach_absolute_time() - start) * base.numer / base.denom / 1e6;
}

@implementation Bench

+ (NSArray<Class> *)all {
  static NSArray *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray *found = [NSMutableArray array];
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned int i = 0; i < count; i++) {
      if (class_getSuperclass(classes[i]) == Bench.class) [found addObject:classes[i]];
    }
    free(classes);
    all = [found sortedArrayUsingComparator:^NSComparisonResult(Class a, Class b) { return [[a title] localizedStandardCompare:[b title]]; }];
  });
  return all;
}

+ (NSString *)title { return NSStringFromClass(self); }

- (instancetype)init {
  if ((self = [super init])) {
    _failures = [NSMutableArray array];
    _numbers = @"";
  }
  return self;
}

- (void)startWithCompletion:(void (^)(void))completion {
  @autoreleasepool {
    [self run];
  }
  completion();
}

- (void)run { [self doesNotRecognizeSelector:_cmd]; }

- (void)fail:(NSString *)text {
  @synchronized(_failures) {
    [_failures addObject:text];
  }
  NSLog(@"FAIL %@: %@", [self.class title], text);
}

- (BOOL)failed { return _failures.count > 0; }
- (NSString *)summary { return self.failed ? _failures.firstObject : self.numbers; }

@end
