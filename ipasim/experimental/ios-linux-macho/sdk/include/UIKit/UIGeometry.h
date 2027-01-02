#ifndef APX_UIGEOMETRY_H
#define APX_UIGEOMETRY_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class NSCoder;  // for the names below, which Swift looks up in this module
typedef struct NS_BOXABLE UIEdgeInsets { CGFloat top, left, bottom, right; } UIEdgeInsets;
typedef struct NS_BOXABLE NSDirectionalEdgeInsets { CGFloat top, leading, bottom, trailing; } NSDirectionalEdgeInsets;
typedef struct NS_BOXABLE UIOffset { CGFloat horizontal, vertical; } UIOffset;
typedef struct NS_BOXABLE UIFloatRange { CGFloat minimum, maximum; } UIFloatRange;
typedef NS_OPTIONS(NSUInteger, UIRectEdge) {
  UIRectEdgeNone = 0,
  UIRectEdgeTop = 1 << 0,
  UIRectEdgeLeft = 1 << 1,
  UIRectEdgeBottom = 1 << 2,
  UIRectEdgeRight = 1 << 3,
  UIRectEdgeAll = UIRectEdgeTop | UIRectEdgeLeft | UIRectEdgeBottom | UIRectEdgeRight
};
typedef NS_OPTIONS(NSUInteger, UIRectCorner) {
  UIRectCornerTopLeft = 1 << 0, UIRectCornerTopRight = 1 << 1, UIRectCornerBottomLeft = 1 << 2,
  UIRectCornerBottomRight = 1 << 3, UIRectCornerAllCorners = ~0UL
};
typedef NS_OPTIONS(NSUInteger, UIAxis) {
  UIAxisNeither = 0, UIAxisHorizontal = 1 << 0, UIAxisVertical = 1 << 1, UIAxisBoth = 3
};
typedef NS_OPTIONS(NSUInteger, NSDirectionalRectEdge) {
  NSDirectionalRectEdgeNone = 0, NSDirectionalRectEdgeTop = 1 << 0, NSDirectionalRectEdgeLeading = 1 << 1,
  NSDirectionalRectEdgeBottom = 1 << 2, NSDirectionalRectEdgeTrailing = 1 << 3, NSDirectionalRectEdgeAll = 15
};
typedef NS_ENUM(NSInteger, NSRectAlignment) {
  NSRectAlignmentNone = 0, NSRectAlignmentTop, NSRectAlignmentTopLeading, NSRectAlignmentLeading,
  NSRectAlignmentBottomLeading, NSRectAlignmentBottom, NSRectAlignmentBottomTrailing, NSRectAlignmentTrailing,
  NSRectAlignmentTopTrailing
};
UIKIT_EXTERN const UIEdgeInsets UIEdgeInsetsZero NS_SWIFT_NAME(UIEdgeInsets.zero);
UIKIT_EXTERN const NSDirectionalEdgeInsets NSDirectionalEdgeInsetsZero NS_SWIFT_NAME(NSDirectionalEdgeInsets.zero);
UIKIT_EXTERN const UIOffset UIOffsetZero NS_SWIFT_NAME(UIOffset.zero);
UIKIT_EXTERN const UIFloatRange UIFloatRangeZero NS_SWIFT_NAME(UIFloatRange.zero);
UIKIT_EXTERN const UIFloatRange UIFloatRangeInfinite NS_SWIFT_NAME(UIFloatRange.infinite);
UIKIT_EXTERN BOOL UIFloatRangeIsInfinite(UIFloatRange range) NS_SWIFT_NAME(getter:UIFloatRange.isInfinite(self:));
UIKIT_STATIC_INLINE UIFloatRange UIFloatRangeMake(CGFloat minimum, CGFloat maximum) {
  UIFloatRange r = {minimum, maximum};
  return r;
}
UIKIT_STATIC_INLINE BOOL UIFloatRangeIsEqualToRange(UIFloatRange a, UIFloatRange b) {
  return a.minimum == b.minimum && a.maximum == b.maximum;
}
UIKIT_STATIC_INLINE UIEdgeInsets UIEdgeInsetsMake(CGFloat top, CGFloat left, CGFloat bottom, CGFloat right) {
  UIEdgeInsets i = {top, left, bottom, right};
  return i;
}
UIKIT_STATIC_INLINE NSDirectionalEdgeInsets NSDirectionalEdgeInsetsMake(CGFloat top, CGFloat leading, CGFloat bottom,
                                                                        CGFloat trailing) {
  NSDirectionalEdgeInsets i = {top, leading, bottom, trailing};
  return i;
}
UIKIT_STATIC_INLINE CGRect UIEdgeInsetsInsetRect(CGRect r, UIEdgeInsets i) {
  r.origin.x += i.left;
  r.origin.y += i.top;
  r.size.width -= i.left + i.right;
  r.size.height -= i.top + i.bottom;
  return r;
}
UIKIT_STATIC_INLINE UIOffset UIOffsetMake(CGFloat horizontal, CGFloat vertical) {
  UIOffset o = {horizontal, vertical};
  return o;
}
UIKIT_STATIC_INLINE BOOL UIEdgeInsetsEqualToEdgeInsets(UIEdgeInsets a, UIEdgeInsets b) {
  return a.left == b.left && a.top == b.top && a.right == b.right && a.bottom == b.bottom;
}
UIKIT_STATIC_INLINE BOOL NSDirectionalEdgeInsetsEqualToDirectionalEdgeInsets(NSDirectionalEdgeInsets a,
                                                                             NSDirectionalEdgeInsets b) {
  return a.leading == b.leading && a.top == b.top && a.trailing == b.trailing && a.bottom == b.bottom;
}
UIKIT_STATIC_INLINE BOOL UIOffsetEqualToOffset(UIOffset a, UIOffset b) {
  return a.horizontal == b.horizontal && a.vertical == b.vertical;
}
UIKIT_EXTERN NSString *NSStringFromCGPoint(CGPoint point) NS_SWIFT_NAME(NSCoder.string(for:));
UIKIT_EXTERN NSString *NSStringFromCGVector(CGVector vector) NS_SWIFT_NAME(NSCoder.string(for:));
UIKIT_EXTERN NSString *NSStringFromCGSize(CGSize size) NS_SWIFT_NAME(NSCoder.string(for:));
UIKIT_EXTERN NSString *NSStringFromCGRect(CGRect rect) NS_SWIFT_NAME(NSCoder.string(for:));
UIKIT_EXTERN NSString *NSStringFromCGAffineTransform(CGAffineTransform transform) NS_SWIFT_NAME(NSCoder.string(for:));
UIKIT_EXTERN NSString *NSStringFromUIEdgeInsets(UIEdgeInsets insets) NS_SWIFT_NAME(NSCoder.string(for:));
UIKIT_EXTERN NSString *NSStringFromDirectionalEdgeInsets(NSDirectionalEdgeInsets insets) NS_SWIFT_NAME(NSCoder.string(for:));
UIKIT_EXTERN NSString *NSStringFromUIOffset(UIOffset offset) NS_SWIFT_NAME(NSCoder.string(for:));
UIKIT_EXTERN CGPoint CGPointFromString(NSString *string) NS_SWIFT_NAME(NSCoder.cgPoint(for:));
UIKIT_EXTERN CGVector CGVectorFromString(NSString *string) NS_SWIFT_NAME(NSCoder.cgVector(for:));
UIKIT_EXTERN CGSize CGSizeFromString(NSString *string) NS_SWIFT_NAME(NSCoder.cgSize(for:));
UIKIT_EXTERN CGRect CGRectFromString(NSString *string) NS_SWIFT_NAME(NSCoder.cgRect(for:));
UIKIT_EXTERN CGAffineTransform CGAffineTransformFromString(NSString *string) NS_SWIFT_NAME(NSCoder.cgAffineTransform(for:));
UIKIT_EXTERN UIEdgeInsets UIEdgeInsetsFromString(NSString *string) NS_SWIFT_NAME(NSCoder.uiEdgeInsets(for:));
UIKIT_EXTERN NSDirectionalEdgeInsets NSDirectionalEdgeInsetsFromString(NSString *string)
    NS_SWIFT_NAME(NSCoder.nsDirectionalEdgeInsets(for:));
UIKIT_EXTERN UIOffset UIOffsetFromString(NSString *string) NS_SWIFT_NAME(NSCoder.uiOffset(for:));
@interface NSValue (NSValueUIGeometryExtensions)
+ (NSValue *)valueWithCGPoint:(CGPoint)point;
+ (NSValue *)valueWithCGVector:(CGVector)vector;
+ (NSValue *)valueWithCGSize:(CGSize)size;
+ (NSValue *)valueWithCGRect:(CGRect)rect;
+ (NSValue *)valueWithCGAffineTransform:(CGAffineTransform)transform;
+ (NSValue *)valueWithUIEdgeInsets:(UIEdgeInsets)insets;
+ (NSValue *)valueWithDirectionalEdgeInsets:(NSDirectionalEdgeInsets)insets;
+ (NSValue *)valueWithUIOffset:(UIOffset)offset;
@property(nonatomic, readonly) CGPoint CGPointValue;
@property(nonatomic, readonly) CGVector CGVectorValue;
@property(nonatomic, readonly) CGSize CGSizeValue;
@property(nonatomic, readonly) CGRect CGRectValue;
@property(nonatomic, readonly) CGAffineTransform CGAffineTransformValue;
@property(nonatomic, readonly) UIEdgeInsets UIEdgeInsetsValue;
@property(nonatomic, readonly) NSDirectionalEdgeInsets directionalEdgeInsetsValue;
@property(nonatomic, readonly) UIOffset UIOffsetValue;
@end
@interface NSCoder (UIGeometryKeyedCoding)
- (void)encodeCGPoint:(CGPoint)point forKey:(NSString *)key;
- (void)encodeCGSize:(CGSize)size forKey:(NSString *)key;
- (void)encodeCGRect:(CGRect)rect forKey:(NSString *)key;
- (void)encodeCGAffineTransform:(CGAffineTransform)transform forKey:(NSString *)key;
- (void)encodeUIEdgeInsets:(UIEdgeInsets)insets forKey:(NSString *)key;
- (CGPoint)decodeCGPointForKey:(NSString *)key;
- (CGSize)decodeCGSizeForKey:(NSString *)key;
- (CGRect)decodeCGRectForKey:(NSString *)key;
- (CGAffineTransform)decodeCGAffineTransformForKey:(NSString *)key;
- (UIEdgeInsets)decodeUIEdgeInsetsForKey:(NSString *)key;
@end
NS_ASSUME_NONNULL_END
#endif
