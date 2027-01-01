#import <UIKit/UIKit.h>

/// A row of coloured discs, one of which is chosen. Sends UIControlEventValueChanged.
@interface SKSwatchControl : UIControl
@property (nonatomic) NSInteger selectedIndex;
- (instancetype)initWithColors:(NSArray<UIColor *> *)colors names:(NSArray<NSString *> *)names;
@end
