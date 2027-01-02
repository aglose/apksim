#import "DYTestCase.h"
#import <objc/message.h>
#import <objc/runtime.h>

@implementation DYTestFailure
+ (void)raiseInFile:(const char *)file line:(int)line format:(NSString *)format, ... {
  va_list arguments;
  va_start(arguments, format);
  NSString *text = [[NSString alloc] initWithFormat:format arguments:arguments];
  va_end(arguments);
  @throw [[self alloc] initWithName:@"DYTestFailure" reason:[NSString stringWithFormat:@"%s:%d: %@", file, line, text] userInfo:nil];
}
@end

@implementation DYTestResult
@end

@implementation DYTestCase

- (void)setUp { }
- (void)tearDown { }

- (NSString *)run:(SEL)selector {
  NSString *failure = nil;
  @try {
    [self setUp];
    ((void (*)(id, SEL))objc_msgSend)(self, selector);
  } @catch (DYTestFailure *problem) {
    failure = problem.reason;
  } @catch (NSException *exception) {
    failure = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason];
  } @finally {
    [self tearDown];
  }
  return failure;
}

+ (NSArray<Class> *)subclasses {
  unsigned int count = 0;
  Class *classes = objc_copyClassList(&count);
  NSMutableArray *found = [NSMutableArray array];
  for (unsigned int i = 0; i < count; i++) {
    if (class_getSuperclass(classes[i]) == self) [found addObject:classes[i]];
  }
  free(classes);
  [found sortUsingComparator:^NSComparisonResult(Class a, Class b) { return [NSStringFromClass(a) compare:NSStringFromClass(b)]; }];
  return found;
}

+ (NSArray<DYTestResult *> *)runAll {
  NSMutableArray *results = [NSMutableArray array];
  for (Class cls in [self subclasses]) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (unsigned int i = 0; i < count; i++) {
      NSString *name = NSStringFromSelector(method_getName(methods[i]));
      if ([name hasPrefix:@"test"] && method_getNumberOfArguments(methods[i]) == 2) [names addObject:name];
    }
    free(methods);
    for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)]) {
      DYTestResult *result = [DYTestResult new];
      result.name = [NSString stringWithFormat:@"%@.%@", NSStringFromClass(cls), [name substringFromIndex:4]];
      @autoreleasepool {
        result.failure = [[cls new] run:NSSelectorFromString(name)];
      }
      if (result.failure) NSLog(@"FAIL %@ %@", result.name, result.failure);
      [results addObject:result];
    }
  }
  return results;
}

@end
