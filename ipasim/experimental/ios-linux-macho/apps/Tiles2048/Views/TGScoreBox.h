#import <UIKit/UIKit.h>

/// A titled number that follows a key of an object, and lets gains float away above it.
@interface TGScoreBox : UIView

- (instancetype)initWithTitle:(NSString *)title identifier:(NSString *)identifier;
- (void)bindToObject:(id)object keyPath:(NSString *)keyPath;

@end
