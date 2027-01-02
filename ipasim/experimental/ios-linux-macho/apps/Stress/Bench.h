#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// One measurement: does its work, reports numbers and what was wrong. Subclasses register themselves by existing.
@interface Bench : NSObject
@property (class, nonatomic, readonly) NSArray<Class> *all;      // ordered by name
@property (class, nonatomic, readonly) NSString *title;          // for subclasses to override
@property (nonatomic, readonly) NSMutableArray<NSString *> *failures;
@property (nonatomic, copy) NSString *numbers;
@property (nonatomic, weak) UIViewController *host;              // where a bench may push and present
@property (nonatomic, readonly) BOOL failed;
@property (nonatomic, readonly) NSString *summary;

- (void)startWithCompletion:(void (^)(void))completion;          // calls -run by default
- (void)run;                                                     // on the main thread, for benches that need not wait
@end

double Milliseconds(void (NS_NOESCAPE ^work)(void));

#define EXPECT(condition, ...)                                                                                      \
  do {                                                                                                              \
    if (!(condition)) {                                                                                             \
      NSString *_text = [NSString stringWithFormat:@"" __VA_ARGS__];                                                \
      [self fail:[NSString stringWithFormat:@"%s:%d: %s %@", __FILE_NAME__, __LINE__, #condition, _text]];         \
    }                                                                                                               \
  } while (0)
#define EXPECT_EQUAL(actual, wanted)                                                                                \
  do {                                                                                                              \
    id _a = (actual), _w = (wanted);                                                                                \
    if (_a != _w && ![_a isEqual:_w]) [self fail:[NSString stringWithFormat:@"%s:%d: %s is %@, not %@", __FILE_NAME__, __LINE__, #actual, _a, _w]]; \
  } while (0)

@interface Bench (Failing)
- (void)fail:(NSString *)text;  // any thread
@end

NS_ASSUME_NONNULL_END
