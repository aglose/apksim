#ifndef APX_UIPASTEBOARD_H
#define APX_UIPASTEBOARD_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class UIColor, UIImage;
typedef NSString *UIPasteboardName NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(UIPasteboard.Name);
typedef NSString *UIPasteboardOption NS_TYPED_ENUM NS_SWIFT_NAME(UIPasteboard.OptionsKey);
UIKIT_EXTERN UIPasteboardName const UIPasteboardNameGeneral;
@interface UIPasteboard : NSObject
@property(class, nonatomic, readonly) UIPasteboard *generalPasteboard;
+ (nullable UIPasteboard *)pasteboardWithName:(UIPasteboardName)pasteboardName create:(BOOL)create;
+ (UIPasteboard *)pasteboardWithUniqueName;
+ (void)removePasteboardWithName:(UIPasteboardName)pasteboardName;
@property(readonly, nonatomic) UIPasteboardName name;
@property(readonly, getter=isPersistent, nonatomic) BOOL persistent;
- (void)setPersistent:(BOOL)persistent;
@property(readonly, nonatomic) NSInteger changeCount;
@property(nonatomic, readonly) NSArray<NSString *> *pasteboardTypes;
- (BOOL)containsPasteboardTypes:(NSArray<NSString *> *)pasteboardTypes;
- (nullable NSData *)dataForPasteboardType:(NSString *)pasteboardType;
- (nullable id)valueForPasteboardType:(NSString *)pasteboardType;
- (void)setValue:(id)value forPasteboardType:(NSString *)pasteboardType;
- (void)setData:(NSData *)data forPasteboardType:(NSString *)pasteboardType;
@property(readonly, nonatomic) NSInteger numberOfItems;
@property(nonatomic, copy) NSArray<NSDictionary<NSString *, id> *> *items;
- (void)addItems:(NSArray<NSDictionary<NSString *, id> *> *)items;
- (void)setItems:(NSArray<NSDictionary<NSString *, id> *> *)items
         options:(NSDictionary<UIPasteboardOption, id> *)options;
@property(nonatomic, copy, nullable) NSString *string;
@property(nonatomic, copy, nullable) NSArray<NSString *> *strings;
@property(nonatomic, copy, nullable) NSURL *URL;
@property(nonatomic, copy, nullable) NSArray<NSURL *> *URLs;
@property(nonatomic, copy, nullable) UIImage *image;
@property(nonatomic, copy, nullable) NSArray<UIImage *> *images;
@property(nonatomic, copy, nullable) UIColor *color;
@property(nonatomic, copy, nullable) NSArray<UIColor *> *colors;
@property(nonatomic, readonly) BOOL hasStrings;
@property(nonatomic, readonly) BOOL hasURLs;
@property(nonatomic, readonly) BOOL hasImages;
@property(nonatomic, readonly) BOOL hasColors;
@end
UIKIT_EXTERN NSNotificationName const UIPasteboardChangedNotification NS_SWIFT_NAME(UIPasteboard.changedNotification);
UIKIT_EXTERN NSNotificationName const UIPasteboardRemovedNotification NS_SWIFT_NAME(UIPasteboard.removedNotification);
UIKIT_EXTERN NSString *const UIPasteboardChangedTypesAddedKey NS_SWIFT_NAME(UIPasteboard.changedTypesAddedUserInfoKey);
UIKIT_EXTERN NSString *const UIPasteboardChangedTypesRemovedKey NS_SWIFT_NAME(UIPasteboard.changedTypesRemovedUserInfoKey);
UIKIT_EXTERN UIPasteboardOption const UIPasteboardOptionExpirationDate, UIPasteboardOptionLocalOnly;
UIKIT_EXTERN NSString *const UIPasteboardTypeAutomatic NS_SWIFT_NAME(UIPasteboard.typeAutomatic);
NS_ASSUME_NONNULL_END
#endif
