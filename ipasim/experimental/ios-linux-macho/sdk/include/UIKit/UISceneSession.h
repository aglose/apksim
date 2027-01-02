#ifndef APX_UISCENESESSION_H
#define APX_UISCENESESSION_H
#import <Foundation/Foundation.h>
#import <UIKit/UISceneDefinitions.h>
NS_ASSUME_NONNULL_BEGIN
@class UIScene, UIStoryboard, UISceneConfiguration;
NS_SWIFT_UI_ACTOR
@interface UISceneConfiguration : NSObject <NSCopying>
+ (instancetype)configurationWithName:(nullable NSString *)name sessionRole:(UISceneSessionRole)sessionRole;
- (instancetype)initWithName:(nullable NSString *)name sessionRole:(UISceneSessionRole)sessionRole;
@property(nonatomic, readonly, nullable) NSString *name;
@property(nonatomic, readonly) UISceneSessionRole role;
@property(nonatomic, nullable) Class sceneClass;
@property(nonatomic, nullable) Class delegateClass;
@property(nonatomic, strong, nullable) UIStoryboard *storyboard;
@end
NS_SWIFT_UI_ACTOR
@interface UISceneSession : NSObject
@property(nonatomic, readonly, nullable) UIScene *scene;
@property(nonatomic, readonly) UISceneSessionRole role;
@property(nonatomic, readonly, copy) UISceneConfiguration *configuration;
@property(nonatomic, readonly) NSString *persistentIdentifier;
@property(nonatomic, strong, nullable) NSUserActivity *stateRestorationActivity;
@property(nonatomic, copy, nullable) NSDictionary<NSString *, id> *userInfo;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIScene.ActivationRequestOptions)
@interface UISceneActivationRequestOptions : NSObject <NSCopying>
@property(nonatomic, strong, nullable) UIScene *requestingScene;
@end
NS_ASSUME_NONNULL_END
#endif
