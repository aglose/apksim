#ifndef APX_UITEXTINPUTMODE_H
#define APX_UITEXTINPUTMODE_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UITextInputMode : NSObject <NSSecureCoding>
@property(nonatomic, readonly, strong, nullable) NSString *primaryLanguage;
+ (nullable UITextInputMode *)currentInputMode;
@property (class, nonatomic, readonly) NSArray<UITextInputMode *> *activeInputModes;
@end
UIKIT_EXTERN NSNotificationName const UITextInputCurrentInputModeDidChangeNotification
    NS_SWIFT_NAME(UITextInputMode.currentInputModeDidChangeNotification);
NS_ASSUME_NONNULL_END
#endif
