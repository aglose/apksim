#ifndef APX_UIWINDOWSCENE_H
#define APX_UIWINDOWSCENE_H
#import <UIKit/UIInterface.h>
#import <UIKit/UIOrientation.h>
#import <UIKit/UIScene.h>
#import <UIKit/UITraitCollection.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UIScreenshotService, UIWindow, UIScreen, UIApplicationShortcutItem, UIAlertAction;
NS_SWIFT_UI_ACTOR
@interface UIStatusBarManager : NSObject
@property(nonatomic, readonly) UIStatusBarStyle statusBarStyle;
@property(nonatomic, readonly, getter=isStatusBarHidden) BOOL statusBarHidden;
@property(nonatomic, readonly) CGRect statusBarFrame;
@end
NS_SWIFT_UI_ACTOR
@interface UISceneSizeRestrictions : NSObject
@property(nonatomic) CGSize minimumSize;
@property(nonatomic) CGSize maximumSize;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowScene.GeometryPreferences)
@interface UIWindowSceneGeometryPreferences : NSObject
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowSceneGeometryPreferences.iOS)
@interface UIWindowSceneGeometryPreferencesIOS : UIWindowSceneGeometryPreferences
- (instancetype)initWithInterfaceOrientations:(UIInterfaceOrientationMask)interfaceOrientations;
@property(nonatomic) UIInterfaceOrientationMask interfaceOrientations;
@end
typedef NS_ENUM(NSInteger, UIWindowSceneResizingRestrictions) {
  UIWindowSceneResizingRestrictionsUnspecified,
  UIWindowSceneResizingRestrictionsNone,
  UIWindowSceneResizingRestrictionsUniform,
  UIWindowSceneResizingRestrictionsFreeform
} NS_SWIFT_NAME(UIWindowScene.ResizingRestrictions);
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowSceneGeometryPreferences.Mac)
@interface UIWindowSceneGeometryPreferencesMac : UIWindowSceneGeometryPreferences
- (instancetype)init;
- (instancetype)initWithSystemFrame:(CGRect)systemFrame;
@property(nonatomic) CGRect systemFrame;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowSceneGeometryPreferences.Vision)
@interface UIWindowSceneGeometryPreferencesVision : UIWindowSceneGeometryPreferences
- (instancetype)init;
- (instancetype)initWithSize:(CGSize)size NS_REFINED_FOR_SWIFT;
@property(nonatomic) CGSize size NS_REFINED_FOR_SWIFT;
@property(nonatomic) CGSize minimumSize NS_REFINED_FOR_SWIFT;
@property(nonatomic) CGSize maximumSize NS_REFINED_FOR_SWIFT;
@property(nonatomic) UIWindowSceneResizingRestrictions resizingRestrictions NS_REFINED_FOR_SWIFT;
@end
// How a scene lies and how large it is, at one moment.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowScene.Geometry)
@interface UIWindowSceneGeometry : NSObject <NSCopying>
@property(nonatomic, readonly) CGRect systemFrame;
@property(nonatomic, readonly) id<UICoordinateSpace> coordinateSpace;
@property(nonatomic, readonly) UIInterfaceOrientation interfaceOrientation;
@property(nonatomic, readonly, getter=isInterfaceOrientationLocked) BOOL interfaceOrientationLocked;
@property(nonatomic, readonly, getter=isInteractivelyResizing) BOOL interactivelyResizing;
@property(nonatomic, readonly) CGSize minimumSize;
@property(nonatomic, readonly) CGSize maximumSize;
@property(nonatomic, readonly) UIWindowSceneResizingRestrictions resizingRestrictions;
@end
NS_SWIFT_UI_ACTOR
@interface UISceneWindowingBehaviors : NSObject
@property(nonatomic, getter=isClosable) BOOL closable;
@property(nonatomic, getter=isMiniaturizable) BOOL miniaturizable;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowScene.WindowingControlStyle)
@interface UISceneWindowingControlStyle : NSObject
@property(class, nonatomic, readonly) UISceneWindowingControlStyle *automaticStyle NS_SWIFT_NAME(automatic);
@property(class, nonatomic, readonly) UISceneWindowingControlStyle *minimalStyle NS_SWIFT_NAME(minimal);
@property(class, nonatomic, readonly) UISceneWindowingControlStyle *unifiedStyle NS_SWIFT_NAME(unified);
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
// What to ask before the user closes a scene for good. Kept, and never asked: the one scene cannot be closed.
NS_SWIFT_UI_ACTOR
@interface UISceneClosureConfirmation : NSObject <NSCopying>
+ (instancetype)confirmationWithTitle:(nullable NSString *)title
                              message:(nullable NSString *)message
                              actions:(NSArray<UIAlertAction *> *)actions NS_SWIFT_NAME(init(title:message:actions:));
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UIWindowScene : UIScene <UITraitEnvironment, UITraitChangeObservable>
@property(nonatomic, readonly) id<UITraitOverrides> traitOverrides NS_REFINED_FOR_SWIFT;
@property(nonatomic, readonly) UIScreen *screen;
@property(nonatomic, readonly) UIInterfaceOrientation interfaceOrientation;
@property(nonatomic, readonly) id<UICoordinateSpace> coordinateSpace;
@property(nonatomic, readonly) UITraitCollection *traitCollection;
@property(nonatomic, readonly, nullable) UIStatusBarManager *statusBarManager;
@property(nonatomic, readonly) NSArray<UIWindow *> *windows;
@property(nonatomic, readonly, nullable) UIWindow *keyWindow;
@property(nonatomic, readonly, nullable) UISceneSizeRestrictions *sizeRestrictions;
@property(nonatomic, readonly) UIWindowSceneGeometry *effectiveGeometry;
@property(nonatomic, readonly, nullable) UISceneWindowingBehaviors *windowingBehaviors;  // of windows on a Mac: nil
@property(nonatomic, copy, nullable) UISceneClosureConfirmation *closureConfirmation;
@property(nonatomic, readonly, nullable) UIScreenshotService *screenshotService;
- (void)requestGeometryUpdateWithPreferences:(UIWindowSceneGeometryPreferences *)geometryPreferences
                                errorHandler:(void (^_Nullable)(NSError *error))errorHandler
    NS_SWIFT_NAME(requestGeometryUpdate(_:errorHandler:));
@end
NS_SWIFT_UI_ACTOR
@protocol UIWindowSceneDelegate <UISceneDelegate>
@optional
@property(nonatomic, strong, nullable) UIWindow *window;
- (void)windowScene:(UIWindowScene *)windowScene
    didUpdateCoordinateSpace:(id<UICoordinateSpace>)previousCoordinateSpace
        interfaceOrientation:(UIInterfaceOrientation)previousInterfaceOrientation
             traitCollection:(UITraitCollection *)previousTraitCollection;
- (void)windowScene:(UIWindowScene *)windowScene
    didUpdateEffectiveGeometry:(UIWindowSceneGeometry *)previousEffectiveGeometry;
- (UISceneWindowingControlStyle *)preferredWindowingControlStyleForScene:(UIWindowScene *)windowScene
    NS_SWIFT_NAME(preferredWindowingControlStyle(for:));  // never asked: no window has such controls
- (void)windowScene:(UIWindowScene *)windowScene
    performActionForShortcutItem:(UIApplicationShortcutItem *)shortcutItem
               completionHandler:(void (^)(BOOL succeeded))completionHandler;
@end
NS_ASSUME_NONNULL_END
#endif
