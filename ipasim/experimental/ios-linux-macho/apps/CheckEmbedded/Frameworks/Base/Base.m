#import "Base.h"
NSString *const BaseName = @"Base";
int base_loaded;
int base_twice(int n) { return 2 * n; }
@implementation BaseShape
+ (void)load { base_loaded++; }
- (double)area { return _side * _side; }
@end
@implementation NSString (Base)
- (NSString *)base_shouted { return [self.uppercaseString stringByAppendingString:@"!"]; }
@end
