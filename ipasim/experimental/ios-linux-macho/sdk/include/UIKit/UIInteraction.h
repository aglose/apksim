#ifndef APX_UIINTERACTION_H
#define APX_UIINTERACTION_H
#import <UIKit/UIView.h>
#import <UIKit/UIMenu.h>
NS_ASSUME_NONNULL_BEGIN
@class UIContextMenuInteraction, UITargetedPreview;
NS_SWIFT_UI_ACTOR
@protocol UIContextMenuInteractionDelegate <NSObject>
- (nullable UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)location;
@optional
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
    willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration animator:(nullable id<UIContextMenuInteractionAnimating>)animator;
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
       willEndForConfiguration:(UIContextMenuConfiguration *)configuration animator:(nullable id<UIContextMenuInteractionAnimating>)animator;
@end
NS_SWIFT_UI_ACTOR
@interface UIContextMenuInteraction : NSObject <UIInteraction>
@property (nonatomic, weak, readonly, nullable) id<UIContextMenuInteractionDelegate> delegate;
@property (nonatomic, weak, readonly, nullable) UIView *view;
- (instancetype)initWithDelegate:(id<UIContextMenuInteractionDelegate>)delegate;
- (void)dismissMenu;
@end
NS_ASSUME_NONNULL_END
#endif
