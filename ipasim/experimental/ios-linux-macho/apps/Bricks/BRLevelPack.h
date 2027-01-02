#import <UIKit/UIKit.h>
#include "BRWorld.h"

@interface BRLevelPack : NSObject
{
  NSArray *levels;
  NSDictionary *colors;
}

+ (BRLevelPack *)mainPack;

@property (nonatomic, readonly) NSUInteger count;

/* Numbers start at 1 and go round after the last level. */
- (NSString *)nameOfLevel:(NSUInteger)number;
- (void)loadLevel:(NSUInteger)number intoWorld:(BRWorld *)world;
- (UIColor *)colorOfBrick:(char)kind;

@end
