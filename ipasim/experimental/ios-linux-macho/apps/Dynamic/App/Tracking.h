#import <UIKit/UIKit.h>

// Counts screens and taps without a line in any view controller, as analytics libraries do.
@interface DYTracker : NSObject
@property (class, nonatomic, readonly) NSArray<NSString *> *screens;
@property (class, nonatomic, readonly) NSUInteger actions;
@end
