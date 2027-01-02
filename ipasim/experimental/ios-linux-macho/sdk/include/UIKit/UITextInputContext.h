#ifndef APX_UITEXTINPUTCONTEXT_H
#define APX_UITEXTINPUTCONTEXT_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
// How an app expects its text to come in. It is kept; the keyboard on the screen is the same whatever it says.
NS_SWIFT_UI_ACTOR
@interface UITextInputContext : NSObject
+ (nullable UITextInputContext *)current;
@property(nonatomic, getter=isPencilInputExpected) BOOL pencilInputExpected;
@property(nonatomic, getter=isDictationInputExpected) BOOL dictationInputExpected;
@property(nonatomic, getter=isHardwareKeyboardInputExpected) BOOL hardwareKeyboardInputExpected;
@end
NS_ASSUME_NONNULL_END
#endif
