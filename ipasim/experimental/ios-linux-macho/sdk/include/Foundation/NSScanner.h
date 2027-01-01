#ifndef APX_NSSCANNER_H
#define APX_NSSCANNER_H
#include <Foundation/NSString.h>
#include <Foundation/NSDecimalNumber.h>
@class NSCharacterSet;
NS_ASSUME_NONNULL_BEGIN
@interface NSScanner : NSObject <NSCopying>
@property(readonly, copy) NSString *string;
@property NSUInteger scanLocation;
@property(nullable, copy) NSCharacterSet *charactersToBeSkipped;
@property BOOL caseSensitive;
@property(nullable, retain) id locale;
- (instancetype)initWithString:(NSString *)string NS_DESIGNATED_INITIALIZER;
- (BOOL)scanInt:(nullable int *)result;
- (BOOL)scanInteger:(nullable NSInteger *)result;
- (BOOL)scanLongLong:(nullable long long *)result;
- (BOOL)scanUnsignedLongLong:(nullable unsigned long long *)result;
- (BOOL)scanFloat:(nullable float *)result;
- (BOOL)scanDouble:(nullable double *)result;
- (BOOL)scanHexInt:(nullable unsigned *)result;
- (BOOL)scanHexLongLong:(nullable unsigned long long *)result;
- (BOOL)scanHexFloat:(nullable float *)result;
- (BOOL)scanHexDouble:(nullable double *)result;
- (BOOL)scanDecimal:(nullable NSDecimal *)dcm;
- (BOOL)scanString:(NSString *)string intoString:(NSString *_Nullable *_Nullable)result;
- (BOOL)scanCharactersFromSet:(NSCharacterSet *)set intoString:(NSString *_Nullable *_Nullable)result;
- (BOOL)scanUpToString:(NSString *)string intoString:(NSString *_Nullable *_Nullable)result;
- (BOOL)scanUpToCharactersFromSet:(NSCharacterSet *)set intoString:(NSString *_Nullable *_Nullable)result;
@property(getter=isAtEnd, readonly) BOOL atEnd;
+ (instancetype)scannerWithString:(NSString *)string;
+ (id)localizedScannerWithString:(NSString *)string;
@end
NS_ASSUME_NONNULL_END
#endif
