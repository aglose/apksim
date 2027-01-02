#ifndef APX_MKADDRESS_H
#define APX_MKADDRESS_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface MKAddress : NSObject <NSSecureCoding, NSCopying>
- (nullable instancetype)initWithFullAddress:(NSString *)fullAddress shortAddress:(nullable NSString *)shortAddress NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, readonly) NSString *fullAddress;
@property (nonatomic, copy, readonly, nullable) NSString *shortAddress;
@end
typedef NS_ENUM(NSInteger, MKAddressRepresentationsContextStyle) {
  MKAddressRepresentationsContextStyleAutomatic,
  MKAddressRepresentationsContextStyleShort,
  MKAddressRepresentationsContextStyleFull,
} NS_SWIFT_NAME(MKAddressRepresentations.ContextStyle);
@interface MKAddressRepresentations : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, readonly, nullable) NSString *cityName, *cityWithContext, *regionName;
- (nullable NSString *)fullAddressIncludingRegion:(BOOL)includingRegion singleLine:(BOOL)singleLine;
- (nullable NSString *)cityWithContextUsingStyle:(MKAddressRepresentationsContextStyle)style NS_SWIFT_NAME(cityWithContext(_:));
@end
// UNDOCUMENTED: the numbers.
typedef NS_OPTIONS(NSUInteger, MKAddressFilterOption) {
  MKAddressFilterOptionCountry = 1 << 0,
  MKAddressFilterOptionAdministrativeArea = 1 << 1,
  MKAddressFilterOptionSubAdministrativeArea = 1 << 2,
  MKAddressFilterOptionLocality = 1 << 3,
  MKAddressFilterOptionSubLocality = 1 << 4,
  MKAddressFilterOptionPostalCode = 1 << 5,
} NS_SWIFT_NAME(MKAddressFilter.Options);
@interface MKAddressFilter : NSObject <NSSecureCoding, NSCopying>
@property (class, nonatomic, readonly) MKAddressFilter *filterIncludingAll NS_SWIFT_NAME(includingAll);
@property (class, nonatomic, readonly) MKAddressFilter *filterExcludingAll NS_SWIFT_NAME(excludingAll);
- (instancetype)initIncludingOptions:(MKAddressFilterOption)options NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(including:));
- (instancetype)initExcludingOptions:(MKAddressFilterOption)options NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(excluding:));
- (instancetype)init NS_UNAVAILABLE;
- (BOOL)includesOptions:(MKAddressFilterOption)options NS_SWIFT_NAME(includes(_:));
- (BOOL)excludesOptions:(MKAddressFilterOption)options NS_SWIFT_NAME(excludes(_:));
@end
NS_ASSUME_NONNULL_END
#endif
