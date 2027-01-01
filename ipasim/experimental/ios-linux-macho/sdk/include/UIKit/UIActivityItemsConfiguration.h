#ifndef APX_UIACTIVITYITEMSCONFIGURATION_H
#define APX_UIACTIVITYITEMSCONFIGURATION_H
#import <Foundation/NSItemProvider.h>
#import <UIKit/UIResponder.h>
#import <UIKit/UIActivityViewController.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *UIActivityItemsConfigurationMetadataKey NS_TYPED_EXTENSIBLE_ENUM;
UIKIT_EXTERN UIActivityItemsConfigurationMetadataKey const UIActivityItemsConfigurationMetadataKeyTitle, UIActivityItemsConfigurationMetadataKeyMessageBody,
    UIActivityItemsConfigurationMetadataKeyLinkPresentationMetadata, UIActivityItemsConfigurationMetadataKeyShareRecipients,
    UIActivityItemsConfigurationMetadataKeyCollaborationModeRestrictions;
typedef NSString *UIActivityItemsConfigurationPreviewIntent NS_TYPED_EXTENSIBLE_ENUM;
UIKIT_EXTERN UIActivityItemsConfigurationPreviewIntent const UIActivityItemsConfigurationPreviewIntentFullSize, UIActivityItemsConfigurationPreviewIntentThumbnail;
typedef NSString *UIActivityItemsConfigurationInteraction NS_TYPED_EXTENSIBLE_ENUM;
UIKIT_EXTERN UIActivityItemsConfigurationInteraction const UIActivityItemsConfigurationInteractionCopy, UIActivityItemsConfigurationInteractionShare;

NS_SWIFT_UI_ACTOR
@protocol UIActivityItemsConfigurationReading <NSObject>
@property (nonatomic, copy, readonly) NSArray<NSItemProvider *> *itemProvidersForActivityItemsConfiguration;
@optional
- (BOOL)activityItemsConfigurationSupportsInteraction:(UIActivityItemsConfigurationInteraction)interaction NS_SWIFT_NAME(activityItemsConfigurationSupports(interaction:));
- (nullable id)activityItemsConfigurationMetadataForKey:(UIActivityItemsConfigurationMetadataKey)key NS_SWIFT_NAME(activityItemsConfigurationMetadata(key:));
- (nullable id)activityItemsConfigurationMetadataForItemAtIndex:(NSInteger)index key:(UIActivityItemsConfigurationMetadataKey)key NS_SWIFT_NAME(activityItemsConfigurationMetadataForItem(at:key:));
- (nullable NSItemProvider *)activityItemsConfigurationPreviewForItemAtIndex:(NSInteger)index intent:(UIActivityItemsConfigurationPreviewIntent)intent
                                                               suggestedSize:(CGSize)suggestedSize NS_SWIFT_NAME(activityItemsConfigurationPreviewForItem(at:intent:suggestedSize:));
@property (nonatomic, copy, readonly, nullable) NSArray<UIActivity *> *applicationActivitiesForActivityItemsConfiguration;
@end

// A UIActivityViewController made with it shows its items under their titles and its activities. Previews and the recipients are not shown.
NS_SWIFT_UI_ACTOR
@interface UIActivityItemsConfiguration : NSObject <UIActivityItemsConfigurationReading>
+ (instancetype)activityItemsConfigurationWithObjects:(NSArray<id<NSItemProviderWriting>> *)objects NS_SWIFT_UNAVAILABLE("Use init(objects:)");
+ (instancetype)activityItemsConfigurationWithItemProviders:(NSArray<NSItemProvider *> *)itemProviders NS_SWIFT_UNAVAILABLE("Use init(itemProviders:)");
- (instancetype)initWithObjects:(NSArray<id<NSItemProviderWriting>> *)objects NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithItemProviders:(NSArray<NSItemProvider *> *)itemProviders NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nonatomic, strong, nullable) id localObject;
@property (nonatomic, copy) NSArray<UIActivityItemsConfigurationInteraction> *supportedInteractions;
@property (nonatomic, strong, nullable) id _Nullable (^metadataProvider)(UIActivityItemsConfigurationMetadataKey key);
@property (nonatomic, strong, nullable) id _Nullable (^perItemMetadataProvider)(NSInteger index, UIActivityItemsConfigurationMetadataKey key);
@property (nonatomic, strong, nullable) NSItemProvider *_Nullable (^previewProvider)(NSInteger index, UIActivityItemsConfigurationPreviewIntent intent, CGSize suggestedSize);
@property (nonatomic, strong, nullable) NSArray<UIActivity *> *_Nonnull (^applicationActivitiesProvider)(void);
@end
@interface UIResponder (UIActivityItemsConfiguration)
@property (nonatomic, strong, nullable) id<UIActivityItemsConfigurationReading> activityItemsConfiguration;
@end
NS_ASSUME_NONNULL_END
#endif
