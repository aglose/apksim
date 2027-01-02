#ifndef APX_UITEXTFORMATTINGCOORDINATOR_H
#define APX_UITEXTFORMATTINGCOORDINATOR_H
#import <UIKit/UIView.h>
@class UIWindowScene;
NS_ASSUME_NONNULL_BEGIN
@protocol UITextFormattingCoordinatorDelegate;
// The font panel for the text of a scene. There is no panel of the system here: the page with the fonts (UIFontPickerViewController) takes its place.
NS_SWIFT_UI_ACTOR
@interface UITextFormattingCoordinator : NSObject
@property(nonatomic, weak, nullable) id<UITextFormattingCoordinatorDelegate> delegate;
@property(class, readonly, getter=isFontPanelVisible) BOOL fontPanelVisible;
+ (instancetype)textFormattingCoordinatorForWindowScene:(UIWindowScene *)windowScene NS_SWIFT_NAME(init(for:));
- (instancetype)initWithWindowScene:(UIWindowScene *)windowScene NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (void)setSelectedAttributes:(NSDictionary<NSString *, id> *)attributes isMultiple:(BOOL)flag;
+ (void)toggleFontPanel:(id)sender;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextFormattingCoordinatorDelegate <NSObject>
- (void)updateTextAttributesWithConversionHandler:(NSDictionary<NSAttributedStringKey, id> *(NS_NOESCAPE ^)(NSDictionary<NSAttributedStringKey, id> *))conversionHandler
    NS_SWIFT_NAME(updateTextAttributes(conversionHandler:));
@end
NS_ASSUME_NONNULL_END
#endif
