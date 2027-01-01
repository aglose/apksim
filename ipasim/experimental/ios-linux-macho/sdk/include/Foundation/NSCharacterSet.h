#ifndef APX_NSCHARACTERSET_H
#define APX_NSCHARACTERSET_H
#include <Foundation/NSString.h>
NS_ASSUME_NONNULL_BEGIN
@interface NSCharacterSet : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
@property(readonly, class, copy) NSCharacterSet *controlCharacterSet;
@property(readonly, class, copy) NSCharacterSet *whitespaceCharacterSet;
@property(readonly, class, copy) NSCharacterSet *whitespaceAndNewlineCharacterSet;
@property(readonly, class, copy) NSCharacterSet *decimalDigitCharacterSet;
@property(readonly, class, copy) NSCharacterSet *letterCharacterSet;
@property(readonly, class, copy) NSCharacterSet *lowercaseLetterCharacterSet;
@property(readonly, class, copy) NSCharacterSet *uppercaseLetterCharacterSet;
@property(readonly, class, copy) NSCharacterSet *nonBaseCharacterSet;
@property(readonly, class, copy) NSCharacterSet *alphanumericCharacterSet;
@property(readonly, class, copy) NSCharacterSet *decomposableCharacterSet;
@property(readonly, class, copy) NSCharacterSet *illegalCharacterSet;
@property(readonly, class, copy) NSCharacterSet *punctuationCharacterSet;
@property(readonly, class, copy) NSCharacterSet *capitalizedLetterCharacterSet;
@property(readonly, class, copy) NSCharacterSet *symbolCharacterSet;
@property(readonly, class, copy) NSCharacterSet *newlineCharacterSet;
+ (NSCharacterSet *)characterSetWithRange:(NSRange)aRange;
+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)aString;
+ (NSCharacterSet *)characterSetWithBitmapRepresentation:(NSData *)data;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
- (BOOL)characterIsMember:(unichar)aCharacter;
@property(readonly, copy) NSData *bitmapRepresentation;
@property(readonly, copy) NSCharacterSet *invertedSet;
- (BOOL)longCharacterIsMember:(uint32_t)theLongChar;
- (BOOL)isSupersetOfSet:(NSCharacterSet *)theOtherSet;
- (BOOL)hasMemberInPlane:(uint8_t)thePlane;
@end
@interface NSMutableCharacterSet : NSCharacterSet
- (void)addCharactersInRange:(NSRange)aRange;
- (void)removeCharactersInRange:(NSRange)aRange;
- (void)addCharactersInString:(NSString *)aString;
- (void)removeCharactersInString:(NSString *)aString;
- (void)formUnionWithCharacterSet:(NSCharacterSet *)otherSet;
- (void)formIntersectionWithCharacterSet:(NSCharacterSet *)otherSet;
- (void)invert;
+ (NSMutableCharacterSet *)controlCharacterSet;
+ (NSMutableCharacterSet *)whitespaceCharacterSet;
+ (NSMutableCharacterSet *)whitespaceAndNewlineCharacterSet;
+ (NSMutableCharacterSet *)decimalDigitCharacterSet;
+ (NSMutableCharacterSet *)letterCharacterSet;
+ (NSMutableCharacterSet *)lowercaseLetterCharacterSet;
+ (NSMutableCharacterSet *)uppercaseLetterCharacterSet;
+ (NSMutableCharacterSet *)alphanumericCharacterSet;
+ (NSMutableCharacterSet *)punctuationCharacterSet;
+ (NSMutableCharacterSet *)symbolCharacterSet;
+ (NSMutableCharacterSet *)newlineCharacterSet;
+ (NSMutableCharacterSet *)characterSetWithRange:(NSRange)aRange;
+ (NSMutableCharacterSet *)characterSetWithCharactersInString:(NSString *)aString;
+ (NSMutableCharacterSet *)characterSetWithBitmapRepresentation:(NSData *)data;
@end
@interface NSCharacterSet (NSURLUtilities)
@property(class, readonly, copy) NSCharacterSet *URLUserAllowedCharacterSet;
@property(class, readonly, copy) NSCharacterSet *URLPasswordAllowedCharacterSet;
@property(class, readonly, copy) NSCharacterSet *URLHostAllowedCharacterSet;
@property(class, readonly, copy) NSCharacterSet *URLPathAllowedCharacterSet;
@property(class, readonly, copy) NSCharacterSet *URLQueryAllowedCharacterSet;
@property(class, readonly, copy) NSCharacterSet *URLFragmentAllowedCharacterSet;
@end
NS_ASSUME_NONNULL_END
#endif
