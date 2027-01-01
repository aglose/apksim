#ifndef APX_UIPASTECONTROL_H
#define APX_UIPASTECONTROL_H
#import <Foundation/NSItemProvider.h>
#import <UIKit/UIButtonConfiguration.h>
#import <UIKit/UIControl.h>
#import <UIKit/UIPasteboard.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIPasteConfiguration : NSObject <NSSecureCoding, NSCopying>
- (instancetype)init;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
- (instancetype)initWithAcceptableTypeIdentifiers:(NSArray<NSString *> *)acceptableTypeIdentifiers;
- (instancetype)initWithTypeIdentifiersForAcceptingClass:(Class<NSItemProviderReading>)aClass;
@property (nonatomic, copy) NSArray<NSString *> *acceptableTypeIdentifiers;
- (void)addAcceptableTypeIdentifiers:(NSArray<NSString *> *)acceptableTypeIdentifiers;
- (void)addTypeIdentifiersForAcceptingClass:(Class<NSItemProviderReading>)aClass;
@end
NS_SWIFT_UI_ACTOR
@protocol UIPasteConfigurationSupporting <NSObject>
@property (nonatomic, copy, nullable) UIPasteConfiguration *pasteConfiguration;
@optional
- (void)pasteItemProviders:(NSArray<NSItemProvider *> *)itemProviders;
- (BOOL)canPasteItemProviders:(NSArray<NSItemProvider *> *)itemProviders;
@end
@interface UIResponder (UIPasteConfigurationSupporting) <UIPasteConfigurationSupporting>
@end
@interface UIPasteboard (UIPasteConfigurationSupporting)
@property (nonatomic, copy) NSArray<__kindof NSItemProvider *> *itemProviders;
@end
typedef NS_ENUM(NSUInteger, UIPasteControlDisplayMode) {
  UIPasteControlDisplayModeIconAndLabel,
  UIPasteControlDisplayModeIconOnly,
  UIPasteControlDisplayModeLabelOnly,
  UIPasteControlDisplayModeArrowAndLabel,
} NS_SWIFT_NAME(UIPasteControl.DisplayMode);
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIPasteControl.Configuration)
@interface UIPasteControlConfiguration : NSObject <NSSecureCoding>
@property (nonatomic) UIPasteControlDisplayMode displayMode;
@property (nonatomic) UIButtonConfigurationCornerStyle cornerStyle;
@property (nonatomic) CGFloat cornerRadius;
@property (nonatomic) NSDirectionalRectEdge imagePlacement;
@property (nonatomic, strong, nullable) UIColor *baseForegroundColor, *baseBackgroundColor;
@end
@interface UIPasteControl : UIControl
@property (nonatomic, readonly, copy) UIPasteControlConfiguration *configuration;
@property (nonatomic, weak, nullable) id<UIPasteConfigurationSupporting> target;
- (instancetype)initWithConfiguration:(UIPasteControlConfiguration *)configuration;
- (instancetype)initWithFrame:(CGRect)frame;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@end
NS_ASSUME_NONNULL_END
#endif
