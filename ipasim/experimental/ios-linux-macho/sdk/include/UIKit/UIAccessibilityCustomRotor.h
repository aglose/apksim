#ifndef APX_UIACCESSIBILITYCUSTOMROTOR_H
#define APX_UIACCESSIBILITYCUSTOMROTOR_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class UIAccessibilityCustomRotor, UITextRange;
typedef NS_ENUM(NSInteger, UIAccessibilityCustomRotorDirection) {
  UIAccessibilityCustomRotorDirectionPrevious, UIAccessibilityCustomRotorDirectionNext
} NS_SWIFT_NAME(UIAccessibilityCustomRotor.Direction);
typedef NS_ENUM(NSInteger, UIAccessibilityCustomSystemRotorType) {
  UIAccessibilityCustomSystemRotorTypeNone, UIAccessibilityCustomSystemRotorTypeLink, UIAccessibilityCustomSystemRotorTypeVisitedLink,
  UIAccessibilityCustomSystemRotorTypeHeading, UIAccessibilityCustomSystemRotorTypeHeadingLevel1, UIAccessibilityCustomSystemRotorTypeHeadingLevel2,
  UIAccessibilityCustomSystemRotorTypeHeadingLevel3, UIAccessibilityCustomSystemRotorTypeHeadingLevel4, UIAccessibilityCustomSystemRotorTypeHeadingLevel5,
  UIAccessibilityCustomSystemRotorTypeHeadingLevel6, UIAccessibilityCustomSystemRotorTypeBoldText, UIAccessibilityCustomSystemRotorTypeItalicText,
  UIAccessibilityCustomSystemRotorTypeUnderlineText, UIAccessibilityCustomSystemRotorTypeMisspelledWord, UIAccessibilityCustomSystemRotorTypeImage,
  UIAccessibilityCustomSystemRotorTypeTextField, UIAccessibilityCustomSystemRotorTypeTable, UIAccessibilityCustomSystemRotorTypeList,
  UIAccessibilityCustomSystemRotorTypeLandmark
} NS_SWIFT_NAME(UIAccessibilityCustomRotor.SystemRotorType);
NS_SWIFT_UI_ACTOR
@interface UIAccessibilityCustomRotorItemResult : NSObject
- (instancetype)initWithTargetElement:(id<NSObject>)element targetRange:(nullable UITextRange *)range;
@property(nonatomic, weak, nullable) id<NSObject> targetElement;
@property(nonatomic, retain, nullable) UITextRange *targetRange;
@end
NS_SWIFT_UI_ACTOR
@interface UIAccessibilityCustomRotorSearchPredicate : NSObject
@property(nonatomic, retain) UIAccessibilityCustomRotorItemResult *currentItem;
@property(nonatomic) UIAccessibilityCustomRotorDirection searchDirection;
@end
typedef UIAccessibilityCustomRotorItemResult *_Nullable (^UIAccessibilityCustomRotorSearch)(UIAccessibilityCustomRotorSearchPredicate *predicate)
    NS_SWIFT_NAME(UIAccessibilityCustomRotor.Search);
NS_SWIFT_UI_ACTOR
@interface UIAccessibilityCustomRotor : NSObject
- (instancetype)initWithName:(NSString *)name itemSearchBlock:(UIAccessibilityCustomRotorSearch)search NS_SWIFT_NAME(init(name:itemSearch:));
- (instancetype)initWithAttributedName:(NSAttributedString *)name itemSearchBlock:(UIAccessibilityCustomRotorSearch)search NS_SWIFT_NAME(init(attributedName:itemSearch:));
- (instancetype)initWithSystemType:(UIAccessibilityCustomSystemRotorType)type itemSearchBlock:(UIAccessibilityCustomRotorSearch)search NS_SWIFT_NAME(init(systemType:itemSearch:));
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSAttributedString *attributedName;
@property(nonatomic, copy) UIAccessibilityCustomRotorSearch itemSearchBlock;
@property(nonatomic, readonly) UIAccessibilityCustomSystemRotorType systemRotorType;
@end
@interface NSObject (UIAccessibilityCustomRotor)
@property(nonatomic, retain, nullable) NSArray<UIAccessibilityCustomRotor *> *accessibilityCustomRotors;
@end
NS_ASSUME_NONNULL_END
#endif
