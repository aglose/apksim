// From the public documentation (frameworks/System/CarPlay).
#ifndef CARPLAY_H
#define CARPLAY_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class CPTemplateApplicationScene, CPInterfaceController, CPSessionConfiguration, CPWindow, CPTemplate, CPTabBarTemplate,
    CPListTemplate, CPGridTemplate, CPNowPlayingTemplate, CPInformationTemplate, CPInformationItem, CPInformationRatingItem,
    CPButton, CPActionSheetTemplate, CPAlertTemplate, CPBarButton, CPListSection, CPListItem, CPListImageRowItem,
    CPListImageRowItemElement, CPListImageRowItemRowElement, CPListImageRowItemCardElement, CPListImageRowItemGridElement,
    CPGridButton, CPNowPlayingButton, CPNowPlayingShuffleButton, CPNowPlayingRepeatButton, CPNowPlayingPlaybackRateButton,
    CPNowPlayingAddToLibraryButton, CPNowPlayingMoreButton, CPNowPlayingImageButton, CPAlertAction, CPTextButton;
@protocol CPTemplateApplicationSceneDelegate, CPInterfaceControllerDelegate, CPSessionConfigurationDelegate,
    CPTabBarTemplateDelegate, CPListTemplateDelegate, CPBarButtonProviding, CPSelectableListItem, CPListTemplateItem,
    CPNowPlayingTemplateObserver;
FOUNDATION_EXPORT const CGSize CPMaximumListSectionImageSize;
FOUNDATION_EXPORT const NSUInteger CPMaximumNumberOfGridImages;
FOUNDATION_EXPORT const NSUInteger CPGridTemplateMaximumItems;
FOUNDATION_EXPORT const CGSize CPNowPlayingButtonMaximumImageSize;
FOUNDATION_EXPORT const CGSize CPButtonMaximumImageSize;
FOUNDATION_EXPORT NSString *const CarPlayErrorDomain;
FOUNDATION_EXPORT UISceneSessionRole const CPTemplateApplicationSceneSessionRoleApplication;
typedef NS_OPTIONS(NSUInteger, CPContentStyle) {
  CPContentStyleLight = 1 << 0, CPContentStyleDark = 1 << 1,
};
typedef NS_OPTIONS(NSUInteger, CPLimitableUserInterface) {
  CPLimitableUserInterfaceKeyboard = 1 << 0, CPLimitableUserInterfaceLists = 1 << 1,
};
typedef NS_ENUM(NSInteger, CPInformationTemplateLayout) {
  CPInformationTemplateLayoutLeading, CPInformationTemplateLayoutTwoColumn,
};
typedef NS_ENUM(NSInteger, CPBarButtonStyle) {
  CPBarButtonStyleNone, CPBarButtonStyleRounded,
};
typedef NS_ENUM(NSUInteger, CPBarButtonType) {
  CPBarButtonTypeText, CPBarButtonTypeImage,
} NS_SWIFT_NAME(CPBarButton.Type);
typedef NS_ENUM(NSInteger, CPListItemAccessoryType) {
  CPListItemAccessoryTypeNone, CPListItemAccessoryTypeDisclosureIndicator, CPListItemAccessoryTypeCloud,
};
typedef NS_ENUM(NSInteger, CPListItemPlayingIndicatorLocation) {
  CPListItemPlayingIndicatorLocationLeading, CPListItemPlayingIndicatorLocationTrailing,
};
typedef NS_ENUM(NSUInteger, CPAlertActionStyle) {
  CPAlertActionStyleDefault, CPAlertActionStyleCancel, CPAlertActionStyleDestructive,
} NS_SWIFT_NAME(CPAlertAction.Style);
typedef NS_ENUM(NSInteger, CPTextButtonStyle) {
  CPTextButtonStyleNormal, CPTextButtonStyleCancel, CPTextButtonStyleConfirm,
};
typedef void (^CPAlertActionHandler)(CPAlertAction *action);
typedef void (^CPBarButtonHandler)(CPBarButton *button);

NS_SWIFT_UI_ACTOR
@interface CPTemplateApplicationScene : UIScene
@property (nonatomic, strong, readonly, nonnull) CPInterfaceController *interfaceController;
@property (nonatomic, strong, nullable) id<CPTemplateApplicationSceneDelegate> delegate;
@property (nonatomic, strong, readonly, nonnull) CPWindow *carWindow;
@property (nonatomic, readonly) UIUserInterfaceStyle contentStyle;
@end

NS_SWIFT_UI_ACTOR
@protocol CPTemplateApplicationSceneDelegate <UISceneDelegate>
@optional
- (void)templateApplicationScene:(CPTemplateApplicationScene *)templateApplicationScene
    didConnectInterfaceController:(CPInterfaceController *)interfaceController
    NS_SWIFT_NAME(templateApplicationScene(_:didConnect:));
- (void)templateApplicationScene:(CPTemplateApplicationScene *)templateApplicationScene
    didConnectInterfaceController:(CPInterfaceController *)interfaceController toWindow:(CPWindow *)window
    NS_SWIFT_NAME(templateApplicationScene(_:didConnect:to:));
- (void)templateApplicationScene:(CPTemplateApplicationScene *)templateApplicationScene
    didDisconnectInterfaceController:(CPInterfaceController *)interfaceController
    NS_SWIFT_NAME(templateApplicationScene(_:didDisconnectInterfaceController:));
- (void)templateApplicationScene:(CPTemplateApplicationScene *)templateApplicationScene
    didDisconnectInterfaceController:(CPInterfaceController *)interfaceController fromWindow:(CPWindow *)window
    NS_SWIFT_NAME(templateApplicationScene(_:didDisconnect:from:));
- (void)contentStyleDidChange:(UIUserInterfaceStyle)contentStyle NS_SWIFT_NAME(contentStyleDidChange(_:));
@end

NS_SWIFT_UI_ACTOR
@interface CPInterfaceController : NSObject
- (void)setRootTemplate:(CPTemplate *)rootTemplate animated:(BOOL)animated
    completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_NAME(setRootTemplate(_:animated:completion:));
- (void)pushTemplate:(CPTemplate *)templateToPush animated:(BOOL)animated
    completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_NAME(pushTemplate(_:animated:completion:));
- (void)popTemplateAnimated:(BOOL)animated completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_NAME(popTemplate(animated:completion:));
- (void)popToRootTemplateAnimated:(BOOL)animated completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_NAME(popToRootTemplate(animated:completion:));
- (void)popToTemplate:(CPTemplate *)targetTemplate animated:(BOOL)animated
    completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_NAME(pop(to:animated:completion:));
@property (nonatomic, weak) id<CPInterfaceControllerDelegate> delegate;
@property (nonatomic, assign) BOOL prefersDarkUserInterfaceStyle;
@property (nonatomic, strong, readonly) UITraitCollection *carTraitCollection;
@property (nonatomic, readonly) CPTemplate *rootTemplate;
@property (nonatomic, strong, readonly, nullable) CPTemplate *topTemplate;
@property (nonatomic, strong, readonly) NSArray<CPTemplate *> *templates;
- (void)presentTemplate:(CPTemplate *)templateToPresent animated:(BOOL)animated
    completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion NS_SWIFT_NAME(presentTemplate(_:animated:completion:));
- (void)dismissTemplateAnimated:(BOOL)animated completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion
    NS_SWIFT_NAME(dismissTemplate(animated:completion:));
@property (nonatomic, readonly, nullable) CPTemplate *presentedTemplate;
- (void)dismissTemplateAnimated:(BOOL)animated NS_SWIFT_NAME(dismissTemplate(animated:));
- (void)popToTemplate:(CPTemplate *)targetTemplate animated:(BOOL)animated NS_SWIFT_NAME(pop(to:animated:));
- (void)popTemplateAnimated:(BOOL)animated NS_SWIFT_NAME(popTemplate(animated:));
- (void)popToRootTemplateAnimated:(BOOL)animated NS_SWIFT_NAME(popToRootTemplate(animated:));
- (void)presentTemplate:(CPTemplate *)templateToPresent animated:(BOOL)animated NS_SWIFT_NAME(presentTemplate(_:animated:));
- (void)pushTemplate:(CPTemplate *)templateToPush animated:(BOOL)animated NS_SWIFT_NAME(pushTemplate(_:animated:));
- (void)setRootTemplate:(CPTemplate *)rootTemplate animated:(BOOL)animated NS_SWIFT_NAME(setRootTemplate(_:animated:));
@end

NS_SWIFT_UI_ACTOR
@protocol CPInterfaceControllerDelegate <NSObject>
@optional
- (void)templateWillAppear:(CPTemplate *)aTemplate animated:(BOOL)animated NS_SWIFT_NAME(templateWillAppear(_:animated:));
- (void)templateDidAppear:(CPTemplate *)aTemplate animated:(BOOL)animated NS_SWIFT_NAME(templateDidAppear(_:animated:));
- (void)templateWillDisappear:(CPTemplate *)aTemplate animated:(BOOL)animated NS_SWIFT_NAME(templateWillDisappear(_:animated:));
- (void)templateDidDisappear:(CPTemplate *)aTemplate animated:(BOOL)animated NS_SWIFT_NAME(templateDidDisappear(_:animated:));
@end

NS_SWIFT_UI_ACTOR
@interface CPSessionConfiguration : NSObject
- (instancetype)initWithDelegate:(id<CPSessionConfigurationDelegate>)delegate NS_SWIFT_NAME(init(delegate:));
@property (nonatomic, weak) id<CPSessionConfigurationDelegate> delegate;
@property (nonatomic, readonly) CPContentStyle contentStyle;
@property (nonatomic, readonly) CPLimitableUserInterface limitedUserInterfaces;
@property (nonatomic, readonly) BOOL supportsVideoPlayback;
@end

NS_SWIFT_UI_ACTOR
@protocol CPSessionConfigurationDelegate <NSObject>
@optional
- (void)sessionConfiguration:(CPSessionConfiguration *)sessionConfiguration contentStyleChanged:(CPContentStyle)contentStyle
    NS_SWIFT_NAME(sessionConfiguration(_:contentStyleChanged:));
- (void)sessionConfiguration:(CPSessionConfiguration *)sessionConfiguration
    limitedUserInterfacesChanged:(CPLimitableUserInterface)limitedUserInterfaces
    NS_SWIFT_NAME(sessionConfiguration(_:limitedUserInterfacesChanged:));
@end

NS_SWIFT_UI_ACTOR
@interface CPWindow : UIWindow
@property (nonatomic, weak, nullable) CPTemplateApplicationScene *templateApplicationScene;
@property (nonatomic, readonly) UILayoutGuide *mapButtonSafeAreaLayoutGuide;
@end

NS_SWIFT_UI_ACTOR
@interface CPTemplate : NSObject <NSSecureCoding>
@property (nonatomic, copy, nullable) NSString *tabTitle;
@property (nonatomic, strong, nullable) UIImage *tabImage;
@property (nonatomic) UITabBarSystemItem tabSystemItem;
@property (nonatomic) BOOL showsTabBadge;
@property (nonatomic, strong, nullable) id userInfo;
@end

NS_SWIFT_UI_ACTOR
@interface CPTabBarTemplate : CPTemplate
- (instancetype)initWithTemplates:(NSArray<__kindof CPTemplate *> *)templates NS_SWIFT_NAME(init(templates:));
@property (nonatomic, weak, nullable) id<CPTabBarTemplateDelegate> delegate;
@property (nonatomic, strong, readonly) NSArray<__kindof CPTemplate *> *templates;
- (void)updateTemplates:(NSArray<__kindof CPTemplate *> *)newTemplates NS_SWIFT_NAME(updateTemplates(_:));
@property (class, nonatomic, readonly) NSInteger maximumTabCount;
- (void)selectTemplate:(CPTemplate *)newTemplate NS_SWIFT_NAME(select(_:));
- (void)selectTemplateAtIndex:(NSInteger)index NS_SWIFT_NAME(selectTemplate(at:));
@property (nonatomic, strong, readonly, nullable) CPTemplate *selectedTemplate;
@end

NS_SWIFT_UI_ACTOR
@protocol CPTabBarTemplateDelegate <NSObject>
- (void)tabBarTemplate:(CPTabBarTemplate *)tabBarTemplate didSelectTemplate:(CPTemplate *)selectedTemplate
    NS_SWIFT_NAME(tabBarTemplate(_:didSelect:));
@end

NS_SWIFT_UI_ACTOR
@interface CPListTemplate : CPTemplate <CPBarButtonProviding>
- (instancetype)initWithTitle:(nullable NSString *)title sections:(NSArray<CPListSection *> *)sections
    NS_SWIFT_NAME(init(title:sections:));
@property (class, nonatomic, readonly) NSUInteger maximumSectionCount;
@property (class, nonatomic, readonly) NSUInteger maximumItemCount;
@property (class, nonatomic, readonly) CGSize maximumGridButtonImageSize;
@property (class, nonatomic, readonly) NSUInteger maximumHeaderGridButtonCount;
@property (nonatomic, readonly) NSUInteger sectionCount;
@property (nonatomic, copy, readonly) NSArray<CPListSection *> *sections;
- (void)updateSections:(NSArray<CPListSection *> *)sections NS_SWIFT_NAME(updateSections(_:));
@property (nonatomic, readonly) NSUInteger itemCount;
- (nullable NSIndexPath *)indexPathForItem:(id<CPListTemplateItem>)item NS_SWIFT_NAME(indexPath(for:));
@property (nonatomic, copy, readonly, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSArray<CPGridButton *> *headerGridButtons;
@property (nonatomic, assign) BOOL showsSpinnerWhileEmpty;
@property (nonatomic, copy) NSArray<NSString *> *emptyViewTitleVariants;
@property (nonatomic, copy) NSArray<NSString *> *emptyViewSubtitleVariants;
@property (nonatomic, weak, nullable) id<CPListTemplateDelegate> delegate;
@end

NS_SWIFT_UI_ACTOR
@protocol CPListTemplateDelegate <NSObject>
- (void)listTemplate:(CPListTemplate *)listTemplate didSelectListItem:(CPListItem *)item
    completionHandler:(void (^)(void))completionHandler NS_SWIFT_NAME(listTemplate(_:didSelect:completionHandler:));
@end

NS_SWIFT_UI_ACTOR
@interface CPGridTemplate : CPTemplate <CPBarButtonProviding>
- (instancetype)initWithTitle:(nullable NSString *)title gridButtons:(NSArray<CPGridButton *> *)gridButtons
    NS_SWIFT_NAME(init(title:gridButtons:));
@property (class, nonatomic, readonly) CGSize maximumGridButtonImageSize;
@property (nonatomic, readonly) NSString *title;
- (void)updateTitle:(NSString *)title NS_SWIFT_NAME(updateTitle(_:));
@property (nonatomic, readonly) NSArray<CPGridButton *> *gridButtons;
- (void)updateGridButtons:(NSArray<CPGridButton *> *)gridButtons NS_SWIFT_NAME(updateGridButtons(_:));
@end

NS_SWIFT_UI_ACTOR
@interface CPNowPlayingTemplate : CPTemplate
@property (class, nonatomic, strong, readonly) CPNowPlayingTemplate *sharedTemplate;
@property (nonatomic, assign, getter=isUpNextButtonEnabled) BOOL upNextButtonEnabled;
@property (nonatomic, copy) NSString *upNextTitle;
@property (nonatomic, assign, getter=isAlbumArtistButtonEnabled) BOOL albumArtistButtonEnabled;
@property (nonatomic, strong, readonly) NSArray<__kindof CPNowPlayingButton *> *nowPlayingButtons;
- (void)updateNowPlayingButtons:(NSArray<__kindof CPNowPlayingButton *> *)nowPlayingButtons
    NS_SWIFT_NAME(updateNowPlayingButtons(_:));
- (void)addObserver:(id<CPNowPlayingTemplateObserver>)observer NS_SWIFT_NAME(add(_:));
- (void)removeObserver:(id<CPNowPlayingTemplateObserver>)observer NS_SWIFT_NAME(remove(_:));
@end

NS_SWIFT_UI_ACTOR
@interface CPInformationTemplate : CPTemplate <CPBarButtonProviding>
- (instancetype)initWithTitle:(NSString *)title layout:(CPInformationTemplateLayout)layout
    items:(NSArray<__kindof CPInformationItem *> *)items actions:(NSArray<CPTextButton *> *)actions
    NS_SWIFT_NAME(init(title:layout:items:actions:));
@property (nonatomic, readonly) CPInformationTemplateLayout layout;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSArray<__kindof CPInformationItem *> *items;
@property (nonatomic, copy) NSArray<__kindof CPTextButton *> *actions;
@end

@interface CPInformationItem : NSObject
- (instancetype)initWithTitle:(nullable NSString *)title detail:(nullable NSString *)detail;
@property (nonatomic, readonly, nullable) NSString *title;
@property (nonatomic, readonly, nullable) NSString *detail;
@end

@interface CPInformationRatingItem : CPInformationItem
- (instancetype)initWithRating:(nullable NSNumber *)rating maximumRating:(nullable NSNumber *)maximumRating
    title:(nullable NSString *)title detail:(nullable NSString *)detail;
@property (nonatomic, readonly, nullable) NSNumber *rating;
@property (nonatomic, readonly, nullable) NSNumber *maximumRating;
@end

@interface CPButton : NSObject
- (instancetype)initWithImage:(UIImage *)image handler:(nullable void (^)(CPButton *button))handler;
@property (nonatomic, copy, readonly, nullable) UIImage *image;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@end

NS_SWIFT_UI_ACTOR
@interface CPActionSheetTemplate : CPTemplate
- (instancetype)initWithTitle:(nullable NSString *)title message:(nullable NSString *)message
    actions:(NSArray<CPAlertAction *> *)actions NS_SWIFT_NAME(init(title:message:actions:));
@property (nonatomic, copy, readonly, nullable) NSString *title;
@property (nonatomic, copy, readonly, nullable) NSString *message;
@property (nonatomic, strong, readonly) NSArray<CPAlertAction *> *actions;
@end

NS_SWIFT_UI_ACTOR
@interface CPAlertTemplate : CPTemplate
- (instancetype)initWithTitleVariants:(NSArray<NSString *> *)titleVariants actions:(NSArray<CPAlertAction *> *)actions
    NS_SWIFT_NAME(init(titleVariants:actions:));
@property (class, nonatomic, readonly) NSUInteger maximumActionCount;
@property (nonatomic, copy, readonly) NSArray<NSString *> *titleVariants;
@property (nonatomic, strong, readonly) NSArray<CPAlertAction *> *actions;
@end

NS_SWIFT_UI_ACTOR
@protocol CPBarButtonProviding <NSObject>
@property (nonatomic, strong, nullable) CPBarButton *backButton;
@property (nonatomic, strong) NSArray<CPBarButton *> *leadingNavigationBarButtons;
@property (nonatomic, strong) NSArray<CPBarButton *> *trailingNavigationBarButtons;
@end

@interface CPBarButton : NSObject
- (instancetype)initWithImage:(UIImage *)image handler:(nullable CPBarButtonHandler)handler;
- (instancetype)initWithTitle:(NSString *)title handler:(nullable CPBarButtonHandler)handler;
@property (nonatomic, strong, nullable) UIImage *image;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign) CPBarButtonStyle buttonStyle;
- (instancetype)initWithType:(CPBarButtonType)type handler:(nullable CPBarButtonHandler)handler;
@property (nonatomic, readonly) CPBarButtonType buttonType;
@end

@protocol CPListTemplateItem <NSObject>
@property (nonatomic, copy, readonly, nullable) NSString *text;
@property (nonatomic, strong, nullable) id userInfo;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@end

@protocol CPSelectableListItem <CPListTemplateItem>
@property (nonatomic, copy, nullable) void (^handler)(id<CPSelectableListItem>item, dispatch_block_t completionBlock);
@end

@interface CPListSection : NSObject
- (instancetype)initWithItems:(NSArray<id<CPListTemplateItem>> *)items header:(NSString *)header
    headerSubtitle:(nullable NSString *)headerSubtitle headerImage:(nullable UIImage *)headerImage
    headerButton:(nullable CPButton *)headerButton sectionIndexTitle:(nullable NSString *)sectionIndexTitle;
@property (nonatomic, copy, readonly, nullable) NSString *header;
@property (nonatomic, copy, readonly, nullable) NSString *headerSubtitle;
@property (nonatomic, copy, readonly, nullable) CPButton *headerButton;
@property (nonatomic, copy, nullable) UIImage *headerImage;
@property (nonatomic, copy, readonly) NSArray<id<CPListTemplateItem>> *items;
- (NSUInteger)indexOfItem:(id<CPListTemplateItem>)item;
- (id<CPListTemplateItem>)itemAtIndex:(NSUInteger)index;
@property (nonatomic, copy, readonly, nullable) NSString *sectionIndexTitle;
- (instancetype)initWithItems:(NSArray<id<CPListTemplateItem>> *)items;
- (instancetype)initWithItems:(NSArray<id<CPListTemplateItem>> *)items header:(NSString *)header
    sectionIndexTitle:(NSString *)sectionIndexTitle;
@end

@interface CPListItem : NSObject <CPSelectableListItem>
- (instancetype)initWithText:(nullable NSString *)text detailText:(nullable NSString *)detailText;
- (instancetype)initWithText:(nullable NSString *)text detailText:(nullable NSString *)detailText image:(nullable UIImage *)image;
- (instancetype)initWithText:(nullable NSString *)text detailText:(nullable NSString *)detailText image:(nullable UIImage *)image
    accessoryImage:(nullable UIImage *)accessoryImage accessoryType:(CPListItemAccessoryType)accessoryType;
@property (nonatomic, copy, readonly, nullable) NSString *text;
@property (nonatomic, copy, readonly, nullable) NSString *detailText;
@property (nonatomic, strong, readonly, nullable) UIImage *image;
- (void)setText:(NSString *)text;
- (void)setDetailText:(nullable NSString *)detailText;
- (void)setImage:(nullable UIImage *)image;
@property (nonatomic, strong, nullable) id userInfo;
@property (class, nonatomic, readonly) CGSize maximumImageSize;
@property (nonatomic, copy, nullable) void (^handler)(id<CPSelectableListItem>, void (^)(void));
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign) CPListItemAccessoryType accessoryType;
@property (nonatomic, strong, readonly, nullable) UIImage *accessoryImage;
- (void)setAccessoryImage:(nullable UIImage *)accessoryImage;
@property (nonatomic, assign, getter=isPlaying) BOOL playing;
@property (nonatomic, assign) CGFloat playbackProgress;
@property (nonatomic, assign) CPListItemPlayingIndicatorLocation playingIndicatorLocation;
@property (nonatomic, assign, getter=isExplicitContent) BOOL explicitContent;
- (instancetype)initWithText:(nullable NSString *)text detailText:(nullable NSString *)detailText image:(nullable UIImage *)image
    showsDisclosureIndicator:(BOOL)showsDisclosureIndicator;
@property (nonatomic, assign, readonly) BOOL showsDisclosureIndicator;
@property (nonatomic, assign) BOOL showsExplicitLabel;
@end

@interface CPListImageRowItem : NSObject <CPSelectableListItem>
- (instancetype)initWithText:(nullable NSString *)text elements:(NSArray<CPListImageRowItemRowElement *> *)elements
    allowsMultipleLines:(BOOL)allowsMultipleLines;
- (instancetype)initWithText:(nullable NSString *)text cardElements:(NSArray<CPListImageRowItemCardElement *> *)elements
    allowsMultipleLines:(BOOL)allowsMultipleLines;
- (instancetype)initWithText:(nullable NSString *)text gridElements:(NSArray<CPListImageRowItemGridElement *> *)elements
    allowsMultipleLines:(BOOL)allowsMultipleLines;
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, copy) NSArray<CPListImageRowItemElement *> *elements;
@property (nonatomic, readonly) BOOL allowsMultipleLines;
@property (nonatomic, strong, nullable) id userInfo;
@property (nonatomic, copy, nullable) void (^listImageRowHandler)(CPListImageRowItem *item, NSInteger index,
    dispatch_block_t completionBlock);
@property (nonatomic, copy, nullable) void (^handler)(id<CPSelectableListItem>, void (^)(void));
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
- (instancetype)initWithText:(NSString *)text images:(NSArray<UIImage *> *)images;
- (instancetype)initWithText:(NSString *)text images:(NSArray<UIImage *> *)images imageTitles:(NSArray<NSString *> *)imageTitles;
@property (nonatomic, strong, readonly) NSArray<UIImage *> *gridImages;
@property (nonatomic, copy, readonly) NSArray<NSString *> *imageTitles;
@property (class, nonatomic, readonly) CGSize maximumImageSize;
- (void)updateImages:(NSArray<UIImage *> *)gridImages;
@end

@interface CPListImageRowItemElement : NSObject
@property (nonatomic, copy) UIImage *image;
@property (class, nonatomic, readonly) CGSize maximumImageSize;
@property (nonatomic, copy, nullable) NSString *accessibilityLabel;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@end

@interface CPListImageRowItemRowElement : CPListImageRowItemElement
- (instancetype)initWithImage:(UIImage *)image title:(nullable NSString *)title subtitle:(nullable NSString *)subtitle;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *subtitle;
@end

@interface CPListImageRowItemCardElement : CPListImageRowItemElement
- (instancetype)initWithImage:(UIImage *)image showsImageFullHeight:(BOOL)showsImageFullHeight title:(nullable NSString *)title
    subtitle:(nullable NSString *)subtitle tintColor:(nullable UIColor *)tintColor;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *subtitle;
@property (nonatomic, copy, nullable) UIColor *tintColor;
@property (nonatomic, assign, readonly) BOOL showsImageFullHeight;
@property (class, nonatomic, readonly) CGSize maximumFullHeightImageSize;
@property (class, nonatomic, readonly) CGSize maximumImageSize;
@end

@interface CPListImageRowItemGridElement : CPListImageRowItemElement
- (instancetype)initWithImage:(UIImage *)image;
@end

@interface CPGridButton : NSObject
- (instancetype)initWithTitleVariants:(NSArray<NSString *> *)titleVariants image:(UIImage *)image
    handler:(nullable void (^)(CPGridButton *gridButton))handler;
@property (nonatomic, readonly) UIImage *image;
- (void)updateImage:(UIImage *)image;
@property (nonatomic, readonly) NSArray<NSString *> *titleVariants;
- (void)updateTitleVariants:(NSArray<NSString *> *)titleVariants;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@end

NS_SWIFT_UI_ACTOR
@protocol CPNowPlayingTemplateObserver <NSObject>
@optional
- (void)nowPlayingTemplateAlbumArtistButtonTapped:(CPNowPlayingTemplate *)nowPlayingTemplate
    NS_SWIFT_NAME(nowPlayingTemplateAlbumArtistButtonTapped(_:));
- (void)nowPlayingTemplateUpNextButtonTapped:(CPNowPlayingTemplate *)nowPlayingTemplate
    NS_SWIFT_NAME(nowPlayingTemplateUpNextButtonTapped(_:));
@end

@interface CPNowPlayingButton : NSObject
- (instancetype)initWithHandler:(nullable void (^)(CPNowPlayingButton *))handler;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign, getter=isSelected) BOOL selected;
@end

@interface CPNowPlayingShuffleButton : CPNowPlayingButton
@end

@interface CPNowPlayingRepeatButton : CPNowPlayingButton
@end

@interface CPNowPlayingPlaybackRateButton : CPNowPlayingButton
@end

@interface CPNowPlayingAddToLibraryButton : CPNowPlayingButton
@end

@interface CPNowPlayingMoreButton : CPNowPlayingButton
@end

@interface CPNowPlayingImageButton : CPNowPlayingButton
- (instancetype)initWithImage:(UIImage *)image handler:(nullable void (^)(CPNowPlayingButton *))handler;
@property (nonatomic, strong, readonly, nullable) UIImage *image;
@end

@interface CPAlertAction : NSObject
- (instancetype)initWithTitle:(NSString *)title style:(CPAlertActionStyle)style handler:(CPAlertActionHandler)handler;
- (instancetype)initWithTitle:(NSString *)title color:(UIColor *)color handler:(CPAlertActionHandler)handler;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, assign, readonly) CPAlertActionStyle style;
@property (nonatomic, copy, readonly, nullable) UIColor *color;
@property (nonatomic, copy, readonly) CPAlertActionHandler handler;
@end

@interface CPTextButton : NSObject
- (instancetype)initWithTitle:(NSString *)title textStyle:(CPTextButtonStyle)textStyle
    handler:(nullable void (^)(CPTextButton *contactButton))handler;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) CPTextButtonStyle textStyle;
@end

NS_ASSUME_NONNULL_END
#endif
