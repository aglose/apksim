#ifndef APX_UICELLACCESSORY_H
#define APX_UICELLACCESSORY_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
#import <CoreGraphics/CoreGraphics.h>
NS_ASSUME_NONNULL_BEGIN
@class UIColor, UIFont, UIView, UIMenu, UICellAccessory;
typedef NS_ENUM(NSInteger, UICellAccessoryDisplayedState) {
  UICellAccessoryDisplayedAlways, UICellAccessoryDisplayedWhenEditing, UICellAccessoryDisplayedWhenNotEditing,
} NS_REFINED_FOR_SWIFT;
UIKIT_EXTERN const CGFloat UICellAccessoryStandardDimension;
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessory : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic) UICellAccessoryDisplayedState displayedState;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) CGFloat reservedLayoutWidth;
@property(nonatomic, strong, nullable) UIColor *tintColor;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryDisclosureIndicator : UICellAccessory
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryDetail : UICellAccessory
@property(nonatomic, copy) void (^_Nullable actionHandler)(void);
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryCheckmark : UICellAccessory
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryDelete : UICellAccessory
@property(nonatomic, strong, nullable) UIColor *backgroundColor;
@property(nonatomic, copy) void (^_Nullable actionHandler)(void);
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryInsert : UICellAccessory
@property(nonatomic, strong, nullable) UIColor *backgroundColor;
@property(nonatomic, copy) void (^_Nullable actionHandler)(void);
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryReorder : UICellAccessory
@property (nonatomic) BOOL showsVerticalSeparator;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryMultiselect : UICellAccessory
@property(nonatomic, strong, nullable) UIColor *backgroundColor;
@end
typedef NS_ENUM(NSInteger, UICellAccessoryOutlineDisclosureStyle) {
  UICellAccessoryOutlineDisclosureStyleAutomatic, UICellAccessoryOutlineDisclosureStyleHeader,
  UICellAccessoryOutlineDisclosureStyleCell,
} NS_REFINED_FOR_SWIFT;
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryOutlineDisclosure : UICellAccessory
@property (nonatomic) UICellAccessoryOutlineDisclosureStyle style;
@property(nonatomic, copy) void (^_Nullable actionHandler)(void);
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryLabel : UICellAccessory
- (instancetype)initWithText:(NSString *)text;
@property (nonatomic, readonly, copy) NSString *text;
@property (nonatomic, strong) UIFont *font;
@property (nonatomic) BOOL adjustsFontForContentSizeCategory;
@end
// A touch anywhere in the cell opens the menu.
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryPopUpMenu : UICellAccessory
- (instancetype)initWithMenu:(UIMenu *)menu;
@property (nonatomic, readonly, copy) UIMenu *menu;
@property (nonatomic, copy, nullable) void (^selectedElementDidChangeHandler)(UIMenu *menu);
@end
typedef NS_ENUM(NSInteger, UICellAccessoryPlacement) { UICellAccessoryPlacementLeading, UICellAccessoryPlacementTrailing } NS_REFINED_FOR_SWIFT;
typedef NSUInteger (^UICellAccessoryPosition)(NSArray<__kindof UICellAccessory *> *accessories);
UIKIT_EXTERN UICellAccessoryPosition UICellAccessoryPositionBeforeAccessoryOfClass(Class accessoryClass);
UIKIT_EXTERN UICellAccessoryPosition UICellAccessoryPositionAfterAccessoryOfClass(Class accessoryClass);
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UICellAccessoryCustomView : UICellAccessory
- (instancetype)initWithCustomView:(UIView *)customView placement:(UICellAccessoryPlacement)placement;
@property (nonatomic, readonly, strong) UIView *customView;
@property (nonatomic, readonly) UICellAccessoryPlacement placement;
@property (nonatomic) BOOL maintainsFixedSize;
@property (nonatomic, copy) UICellAccessoryPosition position;
@end
NS_ASSUME_NONNULL_END
#endif
