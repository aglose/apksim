#import "Part.h"
@implementation Part
- (BOOL)isNewEnough {
  if (@available(iOS 16, *)) return YES;
  return NO;
}
@end
