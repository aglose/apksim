#import <UIKit/UIKit.h>
@class Product;

@interface ProductCell : UICollectionViewCell
@property (nonatomic, readonly) UIView *swatch;
- (void)showProduct:(Product *)product favourite:(BOOL)favourite;
@end

@interface ChipCell : UICollectionViewCell
@property (nonatomic, readonly) UILabel *label;
@end

@interface CountHeader : UICollectionReusableView
@property (nonatomic, readonly) UILabel *label;
@end
