#import <Foundation/Foundation.h>

/// How often a setting has changed since the launch.
@interface SKChangeCounter : NSObject
@property (class, nonatomic, readonly) NSInteger count;
+ (void)startCounting;
@end
