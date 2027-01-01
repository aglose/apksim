#import <UIKit/UIKit.h>
extern NSString *const BaseName;
extern int base_loaded;
int base_twice(int n);
@interface BaseShape : NSObject
@property(nonatomic) double side;
- (double)area;
@end
@interface NSString (Base)
- (NSString *)base_shouted;
@end
