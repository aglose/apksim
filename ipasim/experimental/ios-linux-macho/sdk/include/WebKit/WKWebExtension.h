// Web extensions (https://developer.mozilla.org/docs/Mozilla/Add-ons/WebExtensions): what a manifest says, which pages and permissions an extension has
// been given, and its files as pages. Its scripts, background content, popups and rules do not run; the classes that only they need are not here
// (messages, stored data, and the configurations of the tabs and windows that they open).
#ifndef APX_WEBKIT_WEBEXTENSION_H
#define APX_WEBKIT_WEBEXTENSION_H
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class WKWebExtension, WKWebExtensionAction, WKWebExtensionCommand, WKWebExtensionContext, WKWebExtensionController, WKWebExtensionDataRecord, WKWebExtensionMatchPattern, WKWebView, WKWebViewConfiguration, WKWebsiteDataStore, WKSnapshotConfiguration;

// ---- Match patterns ----
FOUNDATION_EXPORT NSErrorDomain const WKWebExtensionMatchPatternErrorDomain NS_SWIFT_NAME(WKWebExtensionMatchPattern.errorDomain);
typedef NS_ERROR_ENUM(WKWebExtensionMatchPatternErrorDomain, WKWebExtensionMatchPatternError) {
  WKWebExtensionMatchPatternErrorUnknown = 1,
  WKWebExtensionMatchPatternErrorInvalidHost,
  WKWebExtensionMatchPatternErrorInvalidPath,
  WKWebExtensionMatchPatternErrorInvalidScheme,
} NS_SWIFT_NAME(WKWebExtensionMatchPattern.Error);
typedef NS_OPTIONS(NSUInteger, WKWebExtensionMatchPatternOptions) {
  WKWebExtensionMatchPatternOptionsNone = 0,
  WKWebExtensionMatchPatternOptionsIgnorePaths = 1 << 0,
  WKWebExtensionMatchPatternOptionsIgnoreSchemes = 1 << 1,
  WKWebExtensionMatchPatternOptionsMatchBidirectionally = 1 << 2,
} NS_SWIFT_NAME(WKWebExtensionMatchPattern.Options);
NS_SWIFT_NAME(WKWebExtension.MatchPattern)
@interface WKWebExtensionMatchPattern : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, copy, readonly) NSString *string;
@property (nonatomic, copy, readonly, nullable) NSString *scheme, *host, *path;  // nil for <all_urls>
@property (nonatomic, readonly) BOOL matchesAllURLs, matchesAllHosts;
+ (void)registerCustomURLScheme:(NSString *)urlScheme;
+ (instancetype)allURLsMatchPattern;
+ (instancetype)allHostsAndSchemesMatchPattern;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithString:(NSString *)string error:(NSError **)error;
- (nullable instancetype)initWithScheme:(NSString *)scheme host:(NSString *)host path:(NSString *)path error:(NSError **)error;
- (BOOL)matchesURL:(nullable NSURL *)url NS_SWIFT_NAME(matches(_:));
- (BOOL)matchesURL:(nullable NSURL *)url options:(WKWebExtensionMatchPatternOptions)options NS_SWIFT_NAME(matches(_:options:));
- (BOOL)matchesPattern:(nullable WKWebExtensionMatchPattern *)pattern NS_SWIFT_NAME(matches(_:));
- (BOOL)matchesPattern:(nullable WKWebExtensionMatchPattern *)pattern options:(WKWebExtensionMatchPatternOptions)options NS_SWIFT_NAME(matches(_:options:));
@end

// ---- Extensions ----
typedef NSString *WKWebExtensionPermission NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(WKWebExtension.Permission);
FOUNDATION_EXPORT WKWebExtensionPermission const WKWebExtensionPermissionActiveTab, WKWebExtensionPermissionAlarms, WKWebExtensionPermissionClipboardWrite, WKWebExtensionPermissionContextMenus,
    WKWebExtensionPermissionCookies, WKWebExtensionPermissionDeclarativeNetRequest, WKWebExtensionPermissionDeclarativeNetRequestFeedback, WKWebExtensionPermissionDeclarativeNetRequestWithHostAccess,
    WKWebExtensionPermissionMenus, WKWebExtensionPermissionNativeMessaging, WKWebExtensionPermissionScripting, WKWebExtensionPermissionStorage,
    WKWebExtensionPermissionTabs, WKWebExtensionPermissionUnlimitedStorage, WKWebExtensionPermissionWebNavigation, WKWebExtensionPermissionWebRequest;
typedef NSString *WKWebExtensionDataType NS_TYPED_ENUM NS_SWIFT_NAME(WKWebExtension.DataType);
FOUNDATION_EXPORT WKWebExtensionDataType const WKWebExtensionDataTypeLocal, WKWebExtensionDataTypeSession, WKWebExtensionDataTypeSynchronized;
FOUNDATION_EXPORT NSErrorDomain const WKWebExtensionErrorDomain NS_SWIFT_NAME(WKWebExtension.errorDomain);
typedef NS_ERROR_ENUM(WKWebExtensionErrorDomain, WKWebExtensionError) {
  WKWebExtensionErrorUnknown = 1,
  WKWebExtensionErrorInvalidArchive,
  WKWebExtensionErrorInvalidBackgroundPersistence,
  WKWebExtensionErrorInvalidDeclarativeNetRequestEntry,
  WKWebExtensionErrorInvalidManifest,
  WKWebExtensionErrorInvalidManifestEntry,
  WKWebExtensionErrorInvalidResourceCodeSignature,
  WKWebExtensionErrorResourceNotFound,
  WKWebExtensionErrorUnsupportedManifestVersion,
} NS_SWIFT_NAME(WKWebExtension.Error);
NS_SWIFT_UI_ACTOR
@interface WKWebExtension : NSObject
+ (void)extensionWithAppExtensionBundle:(NSBundle *)appExtensionBundle completionHandler:(void (^)(WKWebExtension *_Nullable extension, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
+ (void)extensionWithResourceBaseURL:(NSURL *)resourceBaseURL completionHandler:(void (^)(WKWebExtension *_Nullable extension, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, readonly) NSArray<NSError *> *errors;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *manifest;
@property (nonatomic, readonly) double manifestVersion;
- (BOOL)supportsManifestVersion:(double)manifestVersion NS_SWIFT_NAME(supportsManifestVersion(_:));
@property (nonatomic, copy, readonly, nullable) NSLocale *defaultLocale;
@property (nonatomic, copy, readonly, nullable) NSString *displayName, *displayShortName, *displayVersion, *displayDescription, *displayActionLabel, *version;
- (nullable UIImage *)iconForSize:(CGSize)size NS_SWIFT_NAME(icon(for:));
- (nullable UIImage *)actionIconForSize:(CGSize)size NS_SWIFT_NAME(actionIcon(for:));
@property (nonatomic, copy, readonly) NSSet<WKWebExtensionPermission> *requestedPermissions, *optionalPermissions;
@property (nonatomic, copy, readonly) NSSet<WKWebExtensionMatchPattern *> *requestedPermissionMatchPatterns, *optionalPermissionMatchPatterns, *allRequestedMatchPatterns;
@property (nonatomic, readonly) BOOL hasBackgroundContent, hasPersistentBackgroundContent, hasInjectedContent, hasOptionsPage, hasOverrideNewTabPage, hasCommands, hasContentModificationRules;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(WKWebExtension.Command)
@interface WKWebExtensionCommand : NSObject
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, weak) WKWebExtensionContext *webExtensionContext;
@property (nonatomic, readonly, copy) NSString *identifier NS_SWIFT_NAME(id);
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *activationKey;
@property (nonatomic) UIKeyModifierFlags modifierFlags;
@property (nonatomic, readonly, copy) UIMenuElement *menuItem;
@property (nonatomic, readonly, copy, nullable) UIKeyCommand *keyCommand;
@end

// ---- Tabs and windows of the app ----
typedef NS_ENUM(NSInteger, WKWebExtensionWindowType) { WKWebExtensionWindowTypeNormal, WKWebExtensionWindowTypePopup } NS_SWIFT_NAME(WKWebExtension.WindowType);
typedef NS_ENUM(NSInteger, WKWebExtensionWindowState) { WKWebExtensionWindowStateNormal, WKWebExtensionWindowStateFullscreen, WKWebExtensionWindowStateMaximized, WKWebExtensionWindowStateMinimized } NS_SWIFT_NAME(WKWebExtension.WindowState);
typedef NS_OPTIONS(NSUInteger, WKWebExtensionTabChangedProperties) {
  WKWebExtensionTabChangedPropertiesNone = 0,
  WKWebExtensionTabChangedPropertiesLoading = 1 << 0,
  WKWebExtensionTabChangedPropertiesMuted = 1 << 1,
  WKWebExtensionTabChangedPropertiesPinned = 1 << 2,
  WKWebExtensionTabChangedPropertiesPlayingAudio = 1 << 3,
  WKWebExtensionTabChangedPropertiesReaderMode = 1 << 4,
  WKWebExtensionTabChangedPropertiesSize = 1 << 5,
  WKWebExtensionTabChangedPropertiesTitle = 1 << 6,
  WKWebExtensionTabChangedPropertiesURL = 1 << 7,
  WKWebExtensionTabChangedPropertiesZoomFactor = 1 << 8,
} NS_SWIFT_NAME(WKWebExtension.TabChangedProperties);
@protocol WKWebExtensionWindow;
NS_SWIFT_UI_ACTOR
@protocol WKWebExtensionTab <NSObject>
@optional
- (nullable id<WKWebExtensionWindow>)windowForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(window(for:));
- (NSUInteger)indexInWindowForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(indexInWindow(for:));
- (nullable WKWebView *)webViewForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(webView(for:));
- (nullable NSString *)titleForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(title(for:));
- (nullable NSURL *)urlForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(url(for:));
- (BOOL)isSelectedForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(isSelected(for:));
- (void)activateForWebExtensionContext:(WKWebExtensionContext *)context completionHandler:(void (^)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(activate(for:completionHandler:));
- (void)closeForWebExtensionContext:(WKWebExtensionContext *)context completionHandler:(void (^)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(close(for:completionHandler:));
- (void)loadURL:(NSURL *)url forWebExtensionContext:(WKWebExtensionContext *)context completionHandler:(void (^)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(loadURL(_:for:completionHandler:));
- (BOOL)shouldGrantPermissionsOnUserGestureForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(shouldGrantPermissionsOnUserGesture(for:));
- (BOOL)shouldBypassPermissionsForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(shouldBypassPermissions(for:));
@end
NS_SWIFT_UI_ACTOR
@protocol WKWebExtensionWindow <NSObject>
@optional
- (NSArray<id<WKWebExtensionTab>> *)tabsForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(tabs(for:));
- (nullable id<WKWebExtensionTab>)activeTabForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(activeTab(for:));
- (WKWebExtensionWindowType)windowTypeForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(windowType(for:));
- (WKWebExtensionWindowState)windowStateForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(windowState(for:));
- (BOOL)isPrivateForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(isPrivate(for:));
- (CGRect)frameForWebExtensionContext:(WKWebExtensionContext *)context NS_SWIFT_NAME(frame(for:));
- (void)focusForWebExtensionContext:(WKWebExtensionContext *)context completionHandler:(void (^)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(focus(for:completionHandler:));
- (void)closeForWebExtensionContext:(WKWebExtensionContext *)context completionHandler:(void (^)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(close(for:completionHandler:));
@end
// The button of an extension, as the manifest has it: no script changes it here.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(WKWebExtension.Action)
@interface WKWebExtensionAction : NSObject
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, weak) WKWebExtensionContext *webExtensionContext;
@property (nonatomic, readonly, nullable, weak) id<WKWebExtensionTab> associatedTab;
- (nullable UIImage *)iconForSize:(CGSize)size NS_SWIFT_NAME(icon(for:));
@property (nonatomic, readonly, copy) NSString *label, *badgeText;
@property (nonatomic) BOOL hasUnreadBadgeText;
@property (nonatomic, copy, nullable) NSString *inspectionName;
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly, copy) NSArray<UIMenuElement *> *menuItems;
@property (nonatomic, readonly) BOOL presentsPopup;  // NO: there are no popups here
@property (nonatomic, readonly, nullable) UIViewController *popupViewController;
@property (nonatomic, readonly, nullable) WKWebView *popupWebView;
- (void)closePopup;
@end

// ---- What an extension may do ----
FOUNDATION_EXPORT NSErrorDomain const WKWebExtensionContextErrorDomain NS_SWIFT_NAME(WKWebExtensionContext.errorDomain);
typedef NS_ERROR_ENUM(WKWebExtensionContextErrorDomain, WKWebExtensionContextError) {
  WKWebExtensionContextErrorUnknown = 1,
  WKWebExtensionContextErrorAlreadyLoaded,
  WKWebExtensionContextErrorBackgroundContentFailedToLoad,
  WKWebExtensionContextErrorBaseURLAlreadyInUse,
  WKWebExtensionContextErrorNoBackgroundContent,
  WKWebExtensionContextErrorNotLoaded,
} NS_SWIFT_NAME(WKWebExtensionContext.Error);
typedef NS_ENUM(NSInteger, WKWebExtensionContextPermissionStatus) {
  WKWebExtensionContextPermissionStatusUnknown = 0,
  WKWebExtensionContextPermissionStatusDeniedExplicitly,
  WKWebExtensionContextPermissionStatusDeniedImplicitly,
  WKWebExtensionContextPermissionStatusGrantedExplicitly,
  WKWebExtensionContextPermissionStatusGrantedImplicitly,
  WKWebExtensionContextPermissionStatusRequestedExplicitly,
  WKWebExtensionContextPermissionStatusRequestedImplicitly,
} NS_SWIFT_NAME(WKWebExtensionContext.PermissionStatus);
FOUNDATION_EXPORT NSNotificationName const WKWebExtensionContextErrorsDidUpdateNotification,
    WKWebExtensionContextPermissionsWereGrantedNotification,
    WKWebExtensionContextPermissionsWereDeniedNotification,
    WKWebExtensionContextGrantedPermissionsWereRemovedNotification,
    WKWebExtensionContextDeniedPermissionsWereRemovedNotification,
    WKWebExtensionContextPermissionMatchPatternsWereGrantedNotification,
    WKWebExtensionContextPermissionMatchPatternsWereDeniedNotification,
    WKWebExtensionContextGrantedPermissionMatchPatternsWereRemovedNotification,
    WKWebExtensionContextDeniedPermissionMatchPatternsWereRemovedNotification;
typedef NSString *WKWebExtensionContextNotificationUserInfoKey NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(WKWebExtensionContext.NotificationUserInfoKey);
FOUNDATION_EXPORT WKWebExtensionContextNotificationUserInfoKey const WKWebExtensionContextNotificationUserInfoKeyPermissions, WKWebExtensionContextNotificationUserInfoKeyMatchPatterns;
NS_SWIFT_UI_ACTOR
@interface WKWebExtensionContext : NSObject
+ (instancetype)contextForExtension:(WKWebExtension *)extension;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initForExtension:(WKWebExtension *)extension NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(for:));
@property (nonatomic, readonly, strong) WKWebExtension *webExtension;
@property (nonatomic, readonly, weak, nullable) WKWebExtensionController *webExtensionController;
@property (nonatomic, readonly, getter=isLoaded) BOOL loaded;
@property (nonatomic, readonly, copy) NSArray<NSError *> *errors;
@property (nonatomic, copy) NSURL *baseURL;
@property (nonatomic, copy) NSString *uniqueIdentifier;
@property (nonatomic, getter=isInspectable) BOOL inspectable;
@property (nonatomic, copy, nullable) NSString *inspectionName;
@property (nonatomic, copy, null_resettable) NSSet<NSString *> *unsupportedAPIs;
@property (nonatomic, readonly, copy, nullable) WKWebViewConfiguration *webViewConfiguration;
@property (nonatomic, readonly, copy, nullable) NSURL *optionsPageURL, *overrideNewTabPageURL;
// With the dates when they end.
@property (nonatomic, copy) NSDictionary<WKWebExtensionPermission, NSDate *> *grantedPermissions, *deniedPermissions;
@property (nonatomic, copy) NSDictionary<WKWebExtensionMatchPattern *, NSDate *> *grantedPermissionMatchPatterns, *deniedPermissionMatchPatterns;
@property (nonatomic) BOOL hasRequestedOptionalAccessToAllHosts, hasAccessToPrivateData;
@property (nonatomic, readonly, copy) NSSet<WKWebExtensionPermission> *currentPermissions;
@property (nonatomic, readonly, copy) NSSet<WKWebExtensionMatchPattern *> *currentPermissionMatchPatterns;
- (BOOL)hasPermission:(WKWebExtensionPermission)permission NS_SWIFT_UNAVAILABLE("Use tab version with nil");
- (BOOL)hasPermission:(WKWebExtensionPermission)permission inTab:(nullable id<WKWebExtensionTab>)tab NS_SWIFT_NAME(hasPermission(_:in:));
- (BOOL)hasAccessToURL:(NSURL *)url NS_SWIFT_UNAVAILABLE("Use tab version with nil");
- (BOOL)hasAccessToURL:(NSURL *)url inTab:(nullable id<WKWebExtensionTab>)tab NS_SWIFT_NAME(hasAccess(to:in:));
@property (nonatomic, readonly) BOOL hasAccessToAllURLs, hasAccessToAllHosts, hasInjectedContent, hasContentModificationRules;
- (BOOL)hasInjectedContentForURL:(NSURL *)url NS_SWIFT_NAME(hasInjectedContent(for:));
- (WKWebExtensionContextPermissionStatus)permissionStatusForPermission:(WKWebExtensionPermission)permission NS_SWIFT_UNAVAILABLE("Use tab version with nil");
- (WKWebExtensionContextPermissionStatus)permissionStatusForPermission:(WKWebExtensionPermission)permission inTab:(nullable id<WKWebExtensionTab>)tab NS_SWIFT_NAME(permissionStatus(for:in:));
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forPermission:(WKWebExtensionPermission)permission NS_SWIFT_UNAVAILABLE("Use expiration date version with nil");
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forPermission:(WKWebExtensionPermission)permission expirationDate:(nullable NSDate *)expirationDate NS_SWIFT_NAME(setPermissionStatus(_:for:expirationDate:));
- (WKWebExtensionContextPermissionStatus)permissionStatusForURL:(NSURL *)url NS_SWIFT_UNAVAILABLE("Use tab version with nil");
- (WKWebExtensionContextPermissionStatus)permissionStatusForURL:(NSURL *)url inTab:(nullable id<WKWebExtensionTab>)tab NS_SWIFT_NAME(permissionStatus(for:in:));
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forURL:(NSURL *)url NS_SWIFT_UNAVAILABLE("Use expiration date version with nil");
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forURL:(NSURL *)url expirationDate:(nullable NSDate *)expirationDate NS_SWIFT_NAME(setPermissionStatus(_:for:expirationDate:));
- (WKWebExtensionContextPermissionStatus)permissionStatusForMatchPattern:(WKWebExtensionMatchPattern *)pattern NS_SWIFT_UNAVAILABLE("Use tab version with nil");
- (WKWebExtensionContextPermissionStatus)permissionStatusForMatchPattern:(WKWebExtensionMatchPattern *)pattern inTab:(nullable id<WKWebExtensionTab>)tab NS_SWIFT_NAME(permissionStatus(for:in:));
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forMatchPattern:(WKWebExtensionMatchPattern *)pattern NS_SWIFT_UNAVAILABLE("Use expiration date version with nil");
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forMatchPattern:(WKWebExtensionMatchPattern *)pattern expirationDate:(nullable NSDate *)expirationDate NS_SWIFT_NAME(setPermissionStatus(_:for:expirationDate:));
- (void)loadBackgroundContentWithCompletionHandler:(void (^)(NSError *_Nullable error))completionHandler;  // always an error
- (WKWebExtensionAction *)actionForTab:(nullable id<WKWebExtensionTab>)tab NS_SWIFT_NAME(action(for:));
- (void)performActionForTab:(nullable id<WKWebExtensionTab>)tab NS_SWIFT_NAME(performAction(for:));
@property (nonatomic, readonly, copy) NSArray<WKWebExtensionCommand *> *commands;
- (void)performCommand:(WKWebExtensionCommand *)command;
- (BOOL)performCommandForKeyCommand:(UIKeyCommand *)keyCommand NS_SWIFT_NAME(performCommand(for:));
- (NSArray<UIMenuElement *> *)menuItemsForTab:(id<WKWebExtensionTab>)tab NS_SWIFT_NAME(menuItems(for:));
- (void)userGesturePerformedInTab:(id<WKWebExtensionTab>)tab NS_SWIFT_NAME(userGesturePerformed(in:));
- (BOOL)hasActiveUserGestureInTab:(id<WKWebExtensionTab>)tab NS_SWIFT_NAME(hasActiveUserGesture(in:));
- (void)clearUserGestureInTab:(id<WKWebExtensionTab>)tab NS_SWIFT_NAME(clearUserGesture(in:));
@property (nonatomic, readonly, copy) NSArray<id<WKWebExtensionWindow>> *openWindows;
@property (nonatomic, readonly, weak, nullable) id<WKWebExtensionWindow> focusedWindow;
@property (nonatomic, readonly, copy) NSSet<id<WKWebExtensionTab>> *openTabs;
// What the app says of its windows and tabs.
- (void)didOpenWindow:(id<WKWebExtensionWindow>)newWindow NS_SWIFT_NAME(didOpenWindow(_:));
- (void)didCloseWindow:(id<WKWebExtensionWindow>)closedWindow NS_SWIFT_NAME(didCloseWindow(_:));
- (void)didFocusWindow:(nullable id<WKWebExtensionWindow>)focusedWindow NS_SWIFT_NAME(didFocusWindow(_:));
- (void)didOpenTab:(id<WKWebExtensionTab>)newTab NS_SWIFT_NAME(didOpenTab(_:));
- (void)didCloseTab:(id<WKWebExtensionTab>)closedTab windowIsClosing:(BOOL)windowIsClosing NS_SWIFT_NAME(didCloseTab(_:windowIsClosing:));
- (void)didActivateTab:(id<WKWebExtensionTab>)activatedTab previousActiveTab:(nullable id<WKWebExtensionTab>)previousTab NS_SWIFT_NAME(didActivateTab(_:previousActiveTab:));
- (void)didSelectTabs:(NSArray<id<WKWebExtensionTab>> *)selectedTabs NS_SWIFT_NAME(didSelectTabs(_:));
- (void)didDeselectTabs:(NSArray<id<WKWebExtensionTab>> *)deselectedTabs NS_SWIFT_NAME(didDeselectTabs(_:));
- (void)didMoveTab:(id<WKWebExtensionTab>)movedTab fromIndex:(NSUInteger)index inWindow:(nullable id<WKWebExtensionWindow>)oldWindow NS_SWIFT_NAME(didMoveTab(_:from:in:));
- (void)didReplaceTab:(id<WKWebExtensionTab>)oldTab withTab:(id<WKWebExtensionTab>)newTab NS_SWIFT_NAME(didReplaceTab(_:with:));
- (void)didChangeTabProperties:(WKWebExtensionTabChangedProperties)properties forTab:(id<WKWebExtensionTab>)changedTab NS_SWIFT_NAME(didChangeTabProperties(_:for:));
@end

// ---- Controllers ----
NS_SWIFT_UI_ACTOR
@protocol WKWebExtensionControllerDelegate <NSObject>
@optional
- (NSArray<id<WKWebExtensionWindow>> *)webExtensionController:(WKWebExtensionController *)controller openWindowsForExtensionContext:(WKWebExtensionContext *)extensionContext NS_SWIFT_NAME(webExtensionController(_:openWindowsFor:));
- (nullable id<WKWebExtensionWindow>)webExtensionController:(WKWebExtensionController *)controller focusedWindowForExtensionContext:(WKWebExtensionContext *)extensionContext NS_SWIFT_NAME(webExtensionController(_:focusedWindowFor:));
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(WKWebExtensionController.Configuration)
@interface WKWebExtensionControllerConfiguration : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)defaultConfiguration;
+ (instancetype)nonPersistentConfiguration;
+ (instancetype)configurationWithIdentifier:(NSUUID *)identifier;
@property (nonatomic, readonly, getter=isPersistent) BOOL persistent;
@property (nonatomic, nullable, readonly, copy) NSUUID *identifier;
@property (nonatomic, null_resettable, copy) WKWebViewConfiguration *webViewConfiguration;
@property (nonatomic, null_resettable, retain) WKWebsiteDataStore *defaultWebsiteDataStore;
@end
NS_SWIFT_UI_ACTOR
@interface WKWebExtensionController : NSObject
- (instancetype)init;
- (instancetype)initWithConfiguration:(WKWebExtensionControllerConfiguration *)configuration NS_DESIGNATED_INITIALIZER;
@property (nonatomic, weak) id<WKWebExtensionControllerDelegate> delegate;
@property (nonatomic, readonly, copy) WKWebExtensionControllerConfiguration *configuration;
- (BOOL)loadExtensionContext:(WKWebExtensionContext *)extensionContext error:(NSError **)error NS_SWIFT_NAME(load(_:));
- (BOOL)unloadExtensionContext:(WKWebExtensionContext *)extensionContext error:(NSError **)error NS_SWIFT_NAME(unload(_:));
- (nullable WKWebExtensionContext *)extensionContextForExtension:(WKWebExtension *)extension NS_SWIFT_NAME(extensionContext(for:));
- (nullable WKWebExtensionContext *)extensionContextForURL:(NSURL *)URL NS_SWIFT_NAME(extensionContext(for:));
@property (nonatomic, readonly, copy) NSSet<WKWebExtension *> *extensions;
@property (nonatomic, readonly, copy) NSSet<WKWebExtensionContext *> *extensionContexts;
// No extension stores anything here: there are no records.
@property (class, nonatomic, readonly, copy) NSSet<WKWebExtensionDataType> *allExtensionDataTypes;
- (void)fetchDataRecordsOfTypes:(NSSet<WKWebExtensionDataType> *)dataTypes completionHandler:(void (^)(NSArray<WKWebExtensionDataRecord *> *))completionHandler;
- (void)fetchDataRecordOfTypes:(NSSet<WKWebExtensionDataType> *)dataTypes forExtensionContext:(WKWebExtensionContext *)extensionContext completionHandler:(void (^)(WKWebExtensionDataRecord *_Nullable))completionHandler;
- (void)removeDataOfTypes:(NSSet<WKWebExtensionDataType> *)dataTypes fromDataRecords:(NSArray<WKWebExtensionDataRecord *> *)dataRecords completionHandler:(void (^)(void))completionHandler;
// What the app says of its windows and tabs.
- (void)didOpenWindow:(id<WKWebExtensionWindow>)newWindow NS_SWIFT_NAME(didOpenWindow(_:));
- (void)didCloseWindow:(id<WKWebExtensionWindow>)closedWindow NS_SWIFT_NAME(didCloseWindow(_:));
- (void)didFocusWindow:(nullable id<WKWebExtensionWindow>)focusedWindow NS_SWIFT_NAME(didFocusWindow(_:));
- (void)didOpenTab:(id<WKWebExtensionTab>)newTab NS_SWIFT_NAME(didOpenTab(_:));
- (void)didCloseTab:(id<WKWebExtensionTab>)closedTab windowIsClosing:(BOOL)windowIsClosing NS_SWIFT_NAME(didCloseTab(_:windowIsClosing:));
- (void)didActivateTab:(id<WKWebExtensionTab>)activatedTab previousActiveTab:(nullable id<WKWebExtensionTab>)previousTab NS_SWIFT_NAME(didActivateTab(_:previousActiveTab:));
- (void)didSelectTabs:(NSArray<id<WKWebExtensionTab>> *)selectedTabs NS_SWIFT_NAME(didSelectTabs(_:));
- (void)didDeselectTabs:(NSArray<id<WKWebExtensionTab>> *)deselectedTabs NS_SWIFT_NAME(didDeselectTabs(_:));
- (void)didMoveTab:(id<WKWebExtensionTab>)movedTab fromIndex:(NSUInteger)index inWindow:(nullable id<WKWebExtensionWindow>)oldWindow NS_SWIFT_NAME(didMoveTab(_:from:in:));
- (void)didReplaceTab:(id<WKWebExtensionTab>)oldTab withTab:(id<WKWebExtensionTab>)newTab NS_SWIFT_NAME(didReplaceTab(_:with:));
- (void)didChangeTabProperties:(WKWebExtensionTabChangedProperties)properties forTab:(id<WKWebExtensionTab>)changedTab NS_SWIFT_NAME(didChangeTabProperties(_:for:));
@end
NS_ASSUME_NONNULL_END
#endif
