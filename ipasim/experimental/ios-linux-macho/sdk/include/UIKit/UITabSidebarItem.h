#ifndef APX_UITABSIDEBARITEM_H
#define APX_UITABSIDEBARITEM_H
#import <UIKit/UIBackgroundConfiguration.h>
#import <UIKit/UICellAccessory.h>
#import <UIKit/UICellConfigurationState.h>
#import <UIKit/UIContentConfiguration.h>
#import <UIKit/UIListContentConfiguration.h>
#import <UIKit/UITab.h>
NS_ASSUME_NONNULL_BEGIN
// What a sidebar is about to show: a tab, or an action of a group. The overlay has the Swift names of this and of the item's configurations.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UITabSidebarItem.Request)
@interface UITabSidebarItemRequest : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, strong, readonly, nullable) __kindof UITab *tab NS_REFINED_FOR_SWIFT;
@property(nonatomic, strong, readonly, nullable) UIAction *action NS_REFINED_FOR_SWIFT;
@end
NS_SWIFT_UI_ACTOR
@interface UITabSidebarItem : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)itemFromRequest:(UITabSidebarItemRequest *)request NS_SWIFT_NAME(init(request:));
@property(nonatomic, strong, readonly, nullable) __kindof UITab *tab NS_REFINED_FOR_SWIFT;
@property(nonatomic, strong, readonly, nullable) UIAction *action NS_REFINED_FOR_SWIFT;
@property(nonatomic, readonly) UICellConfigurationState *configurationState NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy) id<UIContentConfiguration> contentConfiguration NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy) UIBackgroundConfiguration *backgroundConfiguration NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy) NSArray<UICellAccessory *> *accessories NS_REFINED_FOR_SWIFT;
- (UIListContentConfiguration *)defaultContentConfiguration NS_REFINED_FOR_SWIFT;
- (UIBackgroundConfiguration *)defaultBackgroundConfiguration NS_REFINED_FOR_SWIFT;
@end
NS_ASSUME_NONNULL_END
#endif
