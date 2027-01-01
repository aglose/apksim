#ifndef APX_UICOLLECTIONVIEWLISTCELL_H
#define APX_UICOLLECTIONVIEWLISTCELL_H
#import <UIKit/UICellAccessory.h>
#import <UIKit/UICollectionViewCell.h>
NS_ASSUME_NONNULL_BEGIN
@class UILayoutGuide;
NS_SWIFT_UI_ACTOR
@interface UICollectionViewListCell : UICollectionViewCell
- (UIListContentConfiguration *)defaultContentConfiguration NS_REFINED_FOR_SWIFT;
@property (nonatomic) NSInteger indentationLevel;
@property (nonatomic) CGFloat indentationWidth;
@property (nonatomic) BOOL indentsAccessories;
@property (nonatomic, copy) NSArray<UICellAccessory *> *accessories NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) UILayoutGuide *separatorLayoutGuide;
@end
NS_ASSUME_NONNULL_END
#endif
