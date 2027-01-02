#ifndef APX_NSBYTECOUNTFORMATTER_H
#define APX_NSBYTECOUNTFORMATTER_H
#include <Foundation/NSFormatter.h>
#include <Foundation/NSMeasurement.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_OPTIONS(NSUInteger, NSByteCountFormatterUnits) {
  NSByteCountFormatterUseDefault = 0,
  NSByteCountFormatterUseBytes = 1UL << 0,
  NSByteCountFormatterUseKB = 1UL << 1,
  NSByteCountFormatterUseMB = 1UL << 2,
  NSByteCountFormatterUseGB = 1UL << 3,
  NSByteCountFormatterUseTB = 1UL << 4,
  NSByteCountFormatterUsePB = 1UL << 5,
  NSByteCountFormatterUseEB = 1UL << 6,
  NSByteCountFormatterUseZB = 1UL << 7,
  NSByteCountFormatterUseYBOrHigher = 0x0FFUL << 8,
  NSByteCountFormatterUseAll = 0x0FFFFUL
};
typedef NS_ENUM(NSInteger, NSByteCountFormatterCountStyle) {
  NSByteCountFormatterCountStyleFile = 0,
  NSByteCountFormatterCountStyleMemory = 1,
  NSByteCountFormatterCountStyleDecimal = 2,
  NSByteCountFormatterCountStyleBinary = 3
};
@interface NSByteCountFormatter : NSFormatter
+ (NSString *)stringFromByteCount:(long long)byteCount countStyle:(NSByteCountFormatterCountStyle)countStyle;
- (NSString *)stringFromByteCount:(long long)byteCount;
+ (NSString *)stringFromMeasurement:(NSMeasurement<NSUnitInformationStorage *> *)measurement
                         countStyle:(NSByteCountFormatterCountStyle)countStyle;
- (NSString *)stringFromMeasurement:(NSMeasurement<NSUnitInformationStorage *> *)measurement;
@property NSByteCountFormatterUnits allowedUnits;
@property NSByteCountFormatterCountStyle countStyle;
@property BOOL allowsNonnumericFormatting;
@property BOOL includesUnit;
@property BOOL includesCount;
@property BOOL includesActualByteCount;
@property(getter=isAdaptive) BOOL adaptive;
@property BOOL zeroPadsFractionDigits;
@property NSFormattingContext formattingContext;
@end
NS_ASSUME_NONNULL_END
#endif
