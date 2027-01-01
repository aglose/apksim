#ifndef APX_UISTRINGDRAWING_H
#define APX_UISTRINGDRAWING_H
#import <UIKit/NSParagraphStyle.h>
#import <UIKit/NSStringDrawing.h>
NS_ASSUME_NONNULL_BEGIN
// The names before iOS 6, which apps that were written then still use.
typedef NSLineBreakMode UILineBreakMode;
#define UILineBreakModeWordWrap NSLineBreakByWordWrapping
#define UILineBreakModeCharacterWrap NSLineBreakByCharWrapping
#define UILineBreakModeClip NSLineBreakByClipping
#define UILineBreakModeHeadTruncation NSLineBreakByTruncatingHead
#define UILineBreakModeTailTruncation NSLineBreakByTruncatingTail
#define UILineBreakModeMiddleTruncation NSLineBreakByTruncatingMiddle
typedef NSTextAlignment UITextAlignment;
#define UITextAlignmentLeft NSTextAlignmentLeft
#define UITextAlignmentCenter NSTextAlignmentCenter
#define UITextAlignmentRight NSTextAlignmentRight
UIKIT_EXTERN NSString *const UITextAttributeFont, *const UITextAttributeTextColor;
UIKIT_EXTERN NSString *const UITextAttributeTextShadowColor, *const UITextAttributeTextShadowOffset;
NS_ASSUME_NONNULL_END
#endif
