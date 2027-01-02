#ifndef APX_UISWIPEACTIONSCONFIGURATION_H
#define APX_UISWIPEACTIONSCONFIGURATION_H
#import <Foundation/Foundation.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIImage.h>
NS_ASSUME_NONNULL_BEGIN
@class UIContextualAction, UIView;
typedef void (^UIContextualActionHandler)(UIContextualAction *action, __kindof UIView *sourceView, void (^completionHandler)(BOOL));
typedef NS_ENUM(NSInteger, UIContextualActionStyle) { UIContextualActionStyleNormal, UIContextualActionStyleDestructive }
    NS_SWIFT_NAME(UIContextualAction.Style);
NS_SWIFT_UI_ACTOR
@interface UIContextualAction : NSObject
+ (instancetype)contextualActionWithStyle:(UIContextualActionStyle)style title:(nullable NSString *)title
                                  handler:(UIContextualActionHandler)handler;
@property (nonatomic, readonly) UIContextualActionStyle style;
@property (nonatomic, copy, readonly) UIContextualActionHandler handler;
@property(nonatomic, copy, nullable) NSString *title;
@property(nonatomic, copy, null_resettable) UIColor *backgroundColor;
@property(nonatomic, copy, nullable) UIImage *image;
@end
NS_SWIFT_UI_ACTOR
@interface UISwipeActionsConfiguration : NSObject
+ (instancetype)configurationWithActions:(NSArray<UIContextualAction *> *)actions;
@property (nonatomic, copy, readonly) NSArray<UIContextualAction *> *actions;
@property (nonatomic) BOOL performsFirstActionWithFullSwipe;
@end
NS_ASSUME_NONNULL_END
#endif
