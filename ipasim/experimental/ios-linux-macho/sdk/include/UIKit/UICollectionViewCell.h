#ifndef APX_UICOLLECTIONVIEWCELL_H
#define APX_UICOLLECTIONVIEWCELL_H
#import <UIKit/UIView.h>
#import <UIKit/UILabel.h>
#import <UIKit/UIGestureRecognizer.h>
#import <UIKit/UICollectionViewLayout.h>
#import <UIKit/UIContentConfiguration.h>
NS_ASSUME_NONNULL_BEGIN
@class UICollectionViewCell;
NS_SWIFT_UI_ACTOR
@interface UICollectionReusableView : UIView
@property(nonatomic, readonly, copy, nullable) NSString *reuseIdentifier;
- (void)prepareForReuse;
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)layoutAttributes;
- (void)willTransitionFromLayout:(UICollectionViewLayout *)oldLayout toLayout:(UICollectionViewLayout *)newLayout;
- (void)didTransitionFromLayout:(UICollectionViewLayout *)oldLayout toLayout:(UICollectionViewLayout *)newLayout;
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes;
@end
typedef void (^UICollectionViewCellConfigurationUpdateHandler)(__kindof UICollectionViewCell *cell,
                                                               UICellConfigurationState *state);
NS_SWIFT_UI_ACTOR
@interface UICollectionViewCell : UICollectionReusableView <UIGestureRecognizerDelegate>
@property (nonatomic, readonly) UICellConfigurationState *configurationState;
- (void)setNeedsUpdateConfiguration;
- (void)updateConfigurationUsingState:(UICellConfigurationState *)state;
@property(nonatomic, copy, nullable) UICollectionViewCellConfigurationUpdateHandler configurationUpdateHandler NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, nullable) id<UIContentConfiguration> contentConfiguration NS_REFINED_FOR_SWIFT;
@property (nonatomic) BOOL automaticallyUpdatesContentConfiguration;
@property (nonatomic, readonly) UIView *contentView;
@property (nonatomic, getter=isSelected) BOOL selected;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
- (UIBackgroundConfiguration *)defaultBackgroundConfiguration NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, nullable) UIBackgroundConfiguration *backgroundConfiguration NS_REFINED_FOR_SWIFT;
@property (nonatomic) BOOL automaticallyUpdatesBackgroundConfiguration;
@property(nonatomic, strong, nullable) UIView *backgroundView;
@property(nonatomic, strong, nullable) UIView *selectedBackgroundView;
@end
NS_ASSUME_NONNULL_END
#import <UIKit/UICollectionViewListCell.h>
#endif
