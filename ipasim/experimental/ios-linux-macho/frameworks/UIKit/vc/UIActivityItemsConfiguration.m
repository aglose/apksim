// What a responder has to share or copy, as item providers with what is known about them.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// UNDOCUMENTED: the values of the constants.
#define KEY(type, name) type const type##name = @#name
KEY(UIActivityItemsConfigurationMetadataKey, Title);
KEY(UIActivityItemsConfigurationMetadataKey, MessageBody);
KEY(UIActivityItemsConfigurationMetadataKey, LinkPresentationMetadata);
KEY(UIActivityItemsConfigurationMetadataKey, ShareRecipients);
KEY(UIActivityItemsConfigurationMetadataKey, CollaborationModeRestrictions);
KEY(UIActivityItemsConfigurationPreviewIntent, FullSize);
KEY(UIActivityItemsConfigurationPreviewIntent, Thumbnail);
KEY(UIActivityItemsConfigurationInteraction, Copy);
KEY(UIActivityItemsConfigurationInteraction, Share);

@implementation UIActivityItemsConfiguration {
  NSArray<NSItemProvider *> *_providers;
}
+ (instancetype)activityItemsConfigurationWithObjects:(NSArray<id<NSItemProviderWriting>> *)objects { return [[self alloc] initWithObjects:objects]; }
+ (instancetype)activityItemsConfigurationWithItemProviders:(NSArray<NSItemProvider *> *)providers { return [[self alloc] initWithItemProviders:providers]; }
- (instancetype)initWithItemProviders:(NSArray<NSItemProvider *> *)providers {
  if ((self = [super init])) {
    _providers = [providers copy] ?: @[];
    _supportedInteractions = @[ UIActivityItemsConfigurationInteractionCopy, UIActivityItemsConfigurationInteractionShare ];  // UNDOCUMENTED
  }
  return self;
}
- (instancetype)initWithObjects:(NSArray<id<NSItemProviderWriting>> *)objects {
  NSMutableArray *providers = [NSMutableArray array];
  for (id o in objects) [providers addObject:[[NSItemProvider alloc] initWithObject:o]];
  return [self initWithItemProviders:providers];
}
- (NSArray<NSItemProvider *> *)itemProvidersForActivityItemsConfiguration { return _providers; }
- (BOOL)activityItemsConfigurationSupportsInteraction:(UIActivityItemsConfigurationInteraction)i { return [_supportedInteractions containsObject:i]; }
- (id)activityItemsConfigurationMetadataForKey:(UIActivityItemsConfigurationMetadataKey)key { return _metadataProvider ? _metadataProvider(key) : nil; }
- (id)activityItemsConfigurationMetadataForItemAtIndex:(NSInteger)i key:(UIActivityItemsConfigurationMetadataKey)key { return _perItemMetadataProvider ? _perItemMetadataProvider(i, key) : nil; }
- (NSItemProvider *)activityItemsConfigurationPreviewForItemAtIndex:(NSInteger)i intent:(UIActivityItemsConfigurationPreviewIntent)intent suggestedSize:(CGSize)size {
  return _previewProvider ? _previewProvider(i, intent, size) : nil;
}
- (NSArray<UIActivity *> *)applicationActivitiesForActivityItemsConfiguration { return _applicationActivitiesProvider ? _applicationActivitiesProvider() : nil; }
@end

@implementation UIResponder (UIActivityItemsConfiguration)
- (id<UIActivityItemsConfigurationReading>)activityItemsConfiguration { return objc_getAssociatedObject(self, @selector(activityItemsConfiguration)); }
- (void)setActivityItemsConfiguration:(id<UIActivityItemsConfigurationReading>)c {
  objc_setAssociatedObject(self, @selector(activityItemsConfiguration), c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@end
