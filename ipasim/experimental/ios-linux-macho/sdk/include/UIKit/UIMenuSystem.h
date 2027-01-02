#ifndef APX_UIMENUSYSTEM_H
#define APX_UIMENUSYSTEM_H
#import <UIKit/UIMenu.h>
#import <UIKit/UIKeyCommand.h>
NS_ASSUME_NONNULL_BEGIN
@class UICommand;
UIKIT_EXTERN UIMenuIdentifier const UIMenuRoot NS_SWIFT_NAME(root);
UIKIT_EXTERN UIMenuIdentifier const UIMenuApplication NS_SWIFT_NAME(application);
UIKIT_EXTERN UIMenuIdentifier const UIMenuFile NS_SWIFT_NAME(file);
UIKIT_EXTERN UIMenuIdentifier const UIMenuEdit NS_SWIFT_NAME(edit);
UIKIT_EXTERN UIMenuIdentifier const UIMenuView NS_SWIFT_NAME(view);
UIKIT_EXTERN UIMenuIdentifier const UIMenuWindow NS_SWIFT_NAME(window);
UIKIT_EXTERN UIMenuIdentifier const UIMenuHelp NS_SWIFT_NAME(help);
UIKIT_EXTERN UIMenuIdentifier const UIMenuAbout NS_SWIFT_NAME(about);
UIKIT_EXTERN UIMenuIdentifier const UIMenuPreferences NS_SWIFT_NAME(preferences);
UIKIT_EXTERN UIMenuIdentifier const UIMenuServices NS_SWIFT_NAME(services);
UIKIT_EXTERN UIMenuIdentifier const UIMenuHide NS_SWIFT_NAME(hide);
UIKIT_EXTERN UIMenuIdentifier const UIMenuQuit NS_SWIFT_NAME(quit);
UIKIT_EXTERN UIMenuIdentifier const UIMenuNewItem NS_SWIFT_NAME(newItem);
UIKIT_EXTERN UIMenuIdentifier const UIMenuNewScene NS_SWIFT_NAME(newScene);
UIKIT_EXTERN UIMenuIdentifier const UIMenuOpen NS_SWIFT_NAME(open);
UIKIT_EXTERN UIMenuIdentifier const UIMenuOpenRecent NS_SWIFT_NAME(openRecent);
UIKIT_EXTERN UIMenuIdentifier const UIMenuClose NS_SWIFT_NAME(close);
UIKIT_EXTERN UIMenuIdentifier const UIMenuPrint NS_SWIFT_NAME(print);
UIKIT_EXTERN UIMenuIdentifier const UIMenuDocument NS_SWIFT_NAME(document);
UIKIT_EXTERN UIMenuIdentifier const UIMenuUndoRedo NS_SWIFT_NAME(undoRedo);
UIKIT_EXTERN UIMenuIdentifier const UIMenuStandardEdit NS_SWIFT_NAME(standardEdit);
UIKIT_EXTERN UIMenuIdentifier const UIMenuFind NS_SWIFT_NAME(find);
UIKIT_EXTERN UIMenuIdentifier const UIMenuFindPanel NS_SWIFT_NAME(findPanel);
UIKIT_EXTERN UIMenuIdentifier const UIMenuReplace NS_SWIFT_NAME(replace);
UIKIT_EXTERN UIMenuIdentifier const UIMenuShare NS_SWIFT_NAME(share);
UIKIT_EXTERN UIMenuIdentifier const UIMenuTextStyle NS_SWIFT_NAME(textStyle);
UIKIT_EXTERN UIMenuIdentifier const UIMenuSpelling NS_SWIFT_NAME(spelling);
UIKIT_EXTERN UIMenuIdentifier const UIMenuSpellingPanel NS_SWIFT_NAME(spellingPanel);
UIKIT_EXTERN UIMenuIdentifier const UIMenuSpellingOptions NS_SWIFT_NAME(spellingOptions);
UIKIT_EXTERN UIMenuIdentifier const UIMenuSubstitutions NS_SWIFT_NAME(substitutions);
UIKIT_EXTERN UIMenuIdentifier const UIMenuSubstitutionsPanel NS_SWIFT_NAME(substitutionsPanel);
UIKIT_EXTERN UIMenuIdentifier const UIMenuSubstitutionOptions NS_SWIFT_NAME(substitutionOptions);
UIKIT_EXTERN UIMenuIdentifier const UIMenuTransformations NS_SWIFT_NAME(transformations);
UIKIT_EXTERN UIMenuIdentifier const UIMenuSpeech NS_SWIFT_NAME(speech);
UIKIT_EXTERN UIMenuIdentifier const UIMenuLookup NS_SWIFT_NAME(lookup);
UIKIT_EXTERN UIMenuIdentifier const UIMenuLearn NS_SWIFT_NAME(learn);
UIKIT_EXTERN UIMenuIdentifier const UIMenuFormat NS_SWIFT_NAME(format);
UIKIT_EXTERN UIMenuIdentifier const UIMenuFont NS_SWIFT_NAME(font);
UIKIT_EXTERN UIMenuIdentifier const UIMenuTextSize NS_SWIFT_NAME(textSize);
UIKIT_EXTERN UIMenuIdentifier const UIMenuTextColor NS_SWIFT_NAME(textColor);
UIKIT_EXTERN UIMenuIdentifier const UIMenuTextStylePasteboard NS_SWIFT_NAME(textStylePasteboard);
UIKIT_EXTERN UIMenuIdentifier const UIMenuText NS_SWIFT_NAME(text);
UIKIT_EXTERN UIMenuIdentifier const UIMenuAutoFill NS_SWIFT_NAME(autoFill);
UIKIT_EXTERN UIMenuIdentifier const UIMenuWritingDirection NS_SWIFT_NAME(writingDirection);
UIKIT_EXTERN UIMenuIdentifier const UIMenuAlignment NS_SWIFT_NAME(alignment);
UIKIT_EXTERN UIMenuIdentifier const UIMenuToolbar NS_SWIFT_NAME(toolbar);
UIKIT_EXTERN UIMenuIdentifier const UIMenuSidebar NS_SWIFT_NAME(sidebar);
UIKIT_EXTERN UIMenuIdentifier const UIMenuFullscreen NS_SWIFT_NAME(fullscreen);
UIKIT_EXTERN UIMenuIdentifier const UIMenuMinimizeAndZoom NS_SWIFT_NAME(minimizeAndZoom);
UIKIT_EXTERN UIMenuIdentifier const UIMenuBringAllToFront NS_SWIFT_NAME(bringAllToFront);

// The main menu is built once the app has launched, first by UIApplication and then by its delegate, and is not shown: there is no menu bar. Its key
// commands work with a keyboard after those of the responders. It begins with the standard menus, which have no elements. Nothing is built for
// contextSystem.
NS_SWIFT_UI_ACTOR
@interface UIMenuSystem : NSObject
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@property (class, nonatomic, readonly) UIMenuSystem *mainSystem NS_SWIFT_NAME(main);
@property (class, nonatomic, readonly) UIMenuSystem *contextSystem NS_SWIFT_NAME(context);
- (void)setNeedsRebuild;
- (void)setNeedsRevalidate;
@end
// UNDOCUMENTED: the numbers of both.
typedef NS_ENUM(NSInteger, UIMenuSystemElementGroupPreference) {
  UIMenuSystemElementGroupPreferenceAutomatic, UIMenuSystemElementGroupPreferenceRemoved, UIMenuSystemElementGroupPreferenceIncluded,
} NS_SWIFT_NAME(UIMenuSystem.ElementGroupPreference);
typedef NS_ENUM(NSInteger, UIMenuSystemFindElementGroupConfigurationStyle) {
  UIMenuSystemFindElementGroupConfigurationStyleAutomatic, UIMenuSystemFindElementGroupConfigurationStyleSearch,
  UIMenuSystemFindElementGroupConfigurationStyleNonEditableText, UIMenuSystemFindElementGroupConfigurationStyleEditableText,
} NS_SWIFT_NAME(UIMenuSystem.FindElementGroupConfiguration.Style);
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIMenuSystem.FindElementGroupConfiguration)
@interface UIMenuSystemFindElementGroupConfiguration : NSObject
@property (nonatomic, assign) UIMenuSystemFindElementGroupConfigurationStyle style;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
// Which of the standard menus the main one begins with. No menu stands for an inspector.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIMainMenuSystem.Configuration)
@interface UIMainMenuSystemConfiguration : NSObject <NSCopying>
@property (nonatomic, assign) UIMenuSystemElementGroupPreference newScenePreference;
@property (nonatomic, assign) UIMenuSystemElementGroupPreference documentPreference;
@property (nonatomic, assign) UIMenuSystemElementGroupPreference printingPreference;
@property (nonatomic, assign) UIMenuSystemElementGroupPreference findingPreference;
@property (nonatomic, strong, readonly) UIMenuSystemFindElementGroupConfiguration *findingConfiguration;
@property (nonatomic, assign) UIMenuSystemElementGroupPreference toolbarPreference;
@property (nonatomic, assign) UIMenuSystemElementGroupPreference sidebarPreference;
@property (nonatomic, assign) UIMenuSystemElementGroupPreference inspectorPreference;
@property (nonatomic, assign) UIMenuSystemElementGroupPreference textFormattingPreference;
@end
@protocol UIMenuBuilder;
NS_SWIFT_UI_ACTOR
@interface UIMainMenuSystem : UIMenuSystem
@property (class, nonatomic, readonly) UIMainMenuSystem *sharedSystem NS_SWIFT_NAME(shared);
- (void)setBuildConfiguration:(UIMainMenuSystemConfiguration *)configuration buildHandler:(void (^_Nullable)(id<UIMenuBuilder> builder))buildHandler;
@end
NS_SWIFT_UI_ACTOR
@interface UIContextMenuSystem : UIMenuSystem
@property (class, nonatomic, readonly) UIContextMenuSystem *sharedSystem NS_SWIFT_NAME(shared);
@end

// UNDOCUMENTED: the selectors of the methods about a command. The documentation has only their Swift names, and these follow those of the others.
NS_SWIFT_UI_ACTOR
@protocol UIMenuBuilder
@property (nonatomic, readonly) UIMenuSystem *system;
- (nullable UIMenu *)menuForIdentifier:(UIMenuIdentifier)identifier NS_SWIFT_NAME(menu(for:));
- (nullable UIAction *)actionForIdentifier:(UIActionIdentifier)identifier NS_SWIFT_NAME(action(for:));
- (nullable UICommand *)commandForAction:(SEL)action propertyList:(nullable id)propertyList NS_SWIFT_NAME(command(for:propertyList:));
- (void)replaceMenuForIdentifier:(UIMenuIdentifier)replacedIdentifier withMenu:(UIMenu *)replacementMenu NS_SWIFT_NAME(replace(menu:with:));
- (void)replaceMenuForIdentifier:(UIMenuIdentifier)replacedIdentifier withElements:(NSArray<UIMenuElement *> *)replacementElements NS_SWIFT_NAME(replace(menu:with:));
- (void)replaceActionForIdentifier:(UIActionIdentifier)replacedIdentifier withElements:(NSArray<UIMenuElement *> *)replacementElements NS_SWIFT_NAME(replace(action:with:));
- (void)replaceCommandForAction:(SEL)replacedAction propertyList:(nullable id)propertyList withElements:(NSArray<UIMenuElement *> *)replacementElements NS_SWIFT_NAME(replace(command:propertyList:with:));
- (void)replaceChildrenOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier
                         fromChildrenBlock:(NSArray<UIMenuElement *> *(NS_NOESCAPE ^)(NSArray<UIMenuElement *> *))childrenBlock NS_SWIFT_NAME(replaceChildren(ofMenu:from:));
- (void)insertSiblingMenu:(UIMenu *)siblingMenu beforeMenuForIdentifier:(UIMenuIdentifier)siblingIdentifier NS_SWIFT_NAME(insertSibling(_:beforeMenu:));
- (void)insertSiblingMenu:(UIMenu *)siblingMenu afterMenuForIdentifier:(UIMenuIdentifier)siblingIdentifier NS_SWIFT_NAME(insertSibling(_:afterMenu:));
- (void)insertChildMenu:(UIMenu *)childMenu atStartOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier NS_SWIFT_NAME(insertChild(_:atStartOfMenu:));
- (void)insertChildMenu:(UIMenu *)childMenu atEndOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier NS_SWIFT_NAME(insertChild(_:atEndOfMenu:));
- (void)insertElements:(NSArray<UIMenuElement *> *)insertedElements beforeMenuForIdentifier:(UIMenuIdentifier)siblingIdentifier NS_SWIFT_NAME(insertElements(_:beforeMenu:));
- (void)insertElements:(NSArray<UIMenuElement *> *)insertedElements afterMenuForIdentifier:(UIMenuIdentifier)siblingIdentifier NS_SWIFT_NAME(insertElements(_:afterMenu:));
- (void)insertElements:(NSArray<UIMenuElement *> *)insertedElements beforeActionForIdentifier:(UIActionIdentifier)siblingIdentifier NS_SWIFT_NAME(insertElements(_:beforeAction:));
- (void)insertElements:(NSArray<UIMenuElement *> *)insertedElements afterActionForIdentifier:(UIActionIdentifier)siblingIdentifier NS_SWIFT_NAME(insertElements(_:afterAction:));
- (void)insertElements:(NSArray<UIMenuElement *> *)insertedElements beforeCommandForAction:(SEL)siblingAction propertyList:(nullable id)propertyList NS_SWIFT_NAME(insertElements(_:beforeCommand:propertyList:));
- (void)insertElements:(NSArray<UIMenuElement *> *)insertedElements afterCommandForAction:(SEL)siblingAction propertyList:(nullable id)propertyList NS_SWIFT_NAME(insertElements(_:afterCommand:propertyList:));
- (void)insertElements:(NSArray<UIMenuElement *> *)childElements atStartOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier NS_SWIFT_NAME(insertElements(_:atStartOfMenu:));
- (void)insertElements:(NSArray<UIMenuElement *> *)childElements atEndOfMenuForIdentifier:(UIMenuIdentifier)parentIdentifier NS_SWIFT_NAME(insertElements(_:atEndOfMenu:));
- (void)removeMenuForIdentifier:(UIMenuIdentifier)removedIdentifier NS_SWIFT_NAME(remove(menu:));
- (void)removeActionForIdentifier:(UIActionIdentifier)removedIdentifier NS_SWIFT_NAME(remove(action:));
- (void)removeCommandForAction:(SEL)removedAction propertyList:(nullable id)propertyList NS_SWIFT_NAME(remove(command:propertyList:));
@end
NS_ASSUME_NONNULL_END
#endif
