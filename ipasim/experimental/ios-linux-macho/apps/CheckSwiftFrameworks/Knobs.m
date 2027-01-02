#import <Foundation/Foundation.h>
#import "App-Bridging-Header.h"
// Objective-C code that uses a Swift class whose superclass is in a framework with a layout that may change, as the header that
// the compiler generates declares it: by a stub, in __objc_stublist, that makes the class.
__attribute__((objc_subclassing_restricted, objc_class_stub, objc_runtime_name("_TtC20CheckSwiftFrameworks4Knob"))) @interface Knob : NSObject
- (NSInteger)press;
- (NSInteger)addedInApp;
@end
@interface Knob (InObjC)
- (NSInteger)addedInObjC;
@end
@implementation Knob (InObjC)
- (NSInteger)addedInObjC { return [self press] + 1; }
@end
#define OK(c) expect_c((c) ? 1 : 0, #c)
void knobs_in_objc(void) {
  @autoreleasepool {
    Knob *k = [[Knob alloc] init];
    OK([k press] == 26 && [k addedInApp] == 108 && [k addedInObjC] == 27);
    OK([k isKindOfClass:[Knob class]] && [NSStringFromClass([Knob class]) isEqual:@"CheckSwiftFrameworks.Knob"]);
  }
}
