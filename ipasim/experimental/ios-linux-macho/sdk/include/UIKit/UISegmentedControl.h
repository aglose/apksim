#ifndef APX_UISEGMENTEDCONTROL_H
#define APX_UISEGMENTEDCONTROL_H
#import <UIKit/UIControl.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIGeometry.h>
#import <UIKit/UIImage.h>
#import <UIKit/UIMenu.h>
NS_ASSUME_NONNULL_BEGIN
enum { UISegmentedControlNoSegment NS_SWIFT_NAME(UISegmentedControl.noSegment) = -1 };
typedef NS_ENUM(NSInteger, UISegmentedControlStyle) {
  UISegmentedControlStylePlain, UISegmentedControlStyleBordered, UISegmentedControlStyleBar, UISegmentedControlStyleBezeled,
};
typedef NS_ENUM(NSInteger, UISegmentedControlSegment) {
  UISegmentedControlSegmentAny, UISegmentedControlSegmentLeft, UISegmentedControlSegmentCenter,
  UISegmentedControlSegmentRight, UISegmentedControlSegmentAlone,
} NS_SWIFT_NAME(UISegmentedControl.Segment);
NS_SWIFT_UI_ACTOR
@interface UISegmentedControl : UIControl <NSCoding>
- (instancetype)initWithFrame:(CGRect)frame NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithItems:(nullable NSArray *)items NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(CGRect)frame actions:(NSArray<UIAction *> *)actions;
@property (nonatomic) UISegmentedControlStyle segmentedControlStyle;
@property (nonatomic, getter=isMomentary) BOOL momentary;
@property (nonatomic, readonly) NSUInteger numberOfSegments;
@property (nonatomic) BOOL apportionsSegmentWidthsByContent;
- (void)insertSegmentWithTitle:(nullable NSString *)title atIndex:(NSUInteger)segment animated:(BOOL)animated;
- (void)insertSegmentWithImage:(nullable UIImage *)image atIndex:(NSUInteger)segment animated:(BOOL)animated;
- (void)insertSegmentWithAction:(UIAction *)action atIndex:(NSUInteger)segment animated:(BOOL)animated;
- (void)removeSegmentAtIndex:(NSUInteger)segment animated:(BOOL)animated;
- (void)removeAllSegments;
- (void)setTitle:(nullable NSString *)title forSegmentAtIndex:(NSUInteger)segment;
- (nullable NSString *)titleForSegmentAtIndex:(NSUInteger)segment;
- (void)setImage:(nullable UIImage *)image forSegmentAtIndex:(NSUInteger)segment;
- (nullable UIImage *)imageForSegmentAtIndex:(NSUInteger)segment;
- (void)setWidth:(CGFloat)width forSegmentAtIndex:(NSUInteger)segment;
- (CGFloat)widthForSegmentAtIndex:(NSUInteger)segment;
- (void)setContentOffset:(CGSize)offset forSegmentAtIndex:(NSUInteger)segment;
- (CGSize)contentOffsetForSegmentAtIndex:(NSUInteger)segment;
- (void)setEnabled:(BOOL)enabled forSegmentAtIndex:(NSUInteger)segment;
- (BOOL)isEnabledForSegmentAtIndex:(NSUInteger)segment;
@property (nonatomic) NSInteger selectedSegmentIndex;
@property(nonatomic, strong, nullable) UIColor *selectedSegmentTintColor;
- (void)setTitleTextAttributes:(nullable NSDictionary<NSAttributedStringKey, id> *)attributes forState:(UIControlState)state;
- (nullable NSDictionary<NSAttributedStringKey, id> *)titleTextAttributesForState:(UIControlState)state;
- (nullable UIImage *)backgroundImageForState:(UIControlState)state barMetrics:(NSInteger)barMetrics;
- (nullable UIImage *)dividerImageForLeftSegmentState:(UIControlState)leftState rightSegmentState:(UIControlState)rightState
                                  barMetrics:(NSInteger)barMetrics;
- (void)setBackgroundImage:(nullable UIImage *)image forState:(UIControlState)state barMetrics:(NSInteger)barMetrics;
- (void)setDividerImage:(nullable UIImage *)image forLeftSegmentState:(UIControlState)left rightSegmentState:(UIControlState)right
             barMetrics:(NSInteger)barMetrics;
- (void)setContentPositionAdjustment:(UIOffset)adjustment forSegmentType:(UISegmentedControlSegment)leftCenterRightOrAlone
                          barMetrics:(NSInteger)barMetrics;
- (UIOffset)contentPositionAdjustmentForSegmentType:(UISegmentedControlSegment)leftCenterRightOrAlone
                                         barMetrics:(NSInteger)barMetrics;
@end
NS_ASSUME_NONNULL_END
#endif
