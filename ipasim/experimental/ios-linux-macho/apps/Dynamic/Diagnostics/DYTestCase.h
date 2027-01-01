// A test case in the way of XCTest: methods named test* are found through the runtime, each runs in a fresh instance
// between setUp and tearDown, and an assertion that fails throws.
#import <Foundation/Foundation.h>

@interface DYTestFailure : NSException
+ (void)raiseInFile:(const char *)file line:(int)line format:(NSString *)format, ... NS_FORMAT_FUNCTION(3, 4) __attribute__((noreturn));
@end

@interface DYTestResult : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *failure;  // nil when it passed
@end

@interface DYTestCase : NSObject
- (void)setUp;
- (void)tearDown;
+ (NSArray<DYTestResult *> *)runAll;  // every subclass
@end

#define DYAssert(expr) \
  do { if (!(expr)) [DYTestFailure raiseInFile:__FILE_NAME__ line:__LINE__ format:@"%s", #expr]; } while (0)
#define DYAssertEqual(a, b) \
  do { \
    __typeof__(a) _a = (a); __typeof__(b) _b = (b); \
    if (_a != _b) [DYTestFailure raiseInFile:__FILE_NAME__ line:__LINE__ format:@"%s: %@ is not %@", #a, @(_a), @(_b)]; \
  } while (0)
#define DYAssertEqualObjects(a, b) \
  do { \
    id _a = (a), _b = (b); \
    if (_a != _b && ![_a isEqual:_b]) [DYTestFailure raiseInFile:__FILE_NAME__ line:__LINE__ format:@"%s: %@ is not %@", #a, _a, _b]; \
  } while (0)
#define DYAssertThrows(expr, wanted) \
  do { \
    NSString *_name = nil; \
    @try { (void)(expr); } @catch (NSException *_e) { _name = _e.name; } \
    if (![_name isEqual:(wanted)]) [DYTestFailure raiseInFile:__FILE_NAME__ line:__LINE__ format:@"%s threw %@", #expr, _name]; \
  } while (0)
