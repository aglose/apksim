#ifndef APX_UISCENEDEFINITIONS_H
#define APX_UISCENEDEFINITIONS_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UISceneActivationState) {
  UISceneActivationStateUnattached = -1,
  UISceneActivationStateForegroundActive,
  UISceneActivationStateForegroundInactive,
  UISceneActivationStateBackground
} NS_SWIFT_NAME(UIScene.ActivationState);
typedef NSString *UISceneSessionRole NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(UISceneSession.Role);
UIKIT_EXTERN UISceneSessionRole const UIWindowSceneSessionRoleApplication NS_SWIFT_NAME(windowApplication);
UIKIT_EXTERN UISceneSessionRole const UIWindowSceneSessionRoleExternalDisplay NS_SWIFT_NAME(windowExternalDisplay);
NS_ASSUME_NONNULL_END
#endif
