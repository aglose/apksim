#ifndef APX_UITEXTITEM_H
#define APX_UITEXTITEM_H
#import <UIKit/UIMenu.h>
#import <UIKit/NSAttributedString.h>
#import <UIKit/NSTextAttachment.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UITextItemContentType) {
  UITextItemContentTypeLink, UITextItemContentTypeTextAttachment, UITextItemContentTypeTag,
} NS_REFINED_FOR_SWIFT;
UIKIT_EXTERN NSAttributedStringKey const UITextItemTagAttributeName NS_SWIFT_NAME(textItemTag);  // an NSString of the app's
NS_SWIFT_UI_ACTOR
@interface UITextItem : NSObject
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, assign, readonly) UITextItemContentType contentType NS_REFINED_FOR_SWIFT;
@property (nonatomic, assign, readonly) NSRange range;
@property (nonatomic, strong, readonly, nullable) NSURL *link NS_REFINED_FOR_SWIFT;
@property (nonatomic, strong, readonly, nullable) NSTextAttachment *textAttachment NS_REFINED_FOR_SWIFT;
@property (nonatomic, strong, readonly, nullable) NSString *tagIdentifier NS_REFINED_FOR_SWIFT;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UITextItemMenuPreview : NSObject
+ (instancetype)defaultPreview;
- (instancetype)initWithView:(UIView *)view;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UITextItem.MenuConfiguration)
@interface UITextItemMenuConfiguration : NSObject
+ (instancetype)configurationWithMenu:(UIMenu *)menu NS_SWIFT_NAME(init(menu:));
+ (instancetype)configurationWithPreview:(nullable UITextItemMenuPreview *)preview menu:(UIMenu *)menu NS_REFINED_FOR_SWIFT;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_ASSUME_NONNULL_END
#endif
