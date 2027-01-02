// https://developer.apple.com/documentation/matter: the codes that set an accessory up. Controllers, clusters and what else talks to an accessory
// is not here, as there is none to talk to.
// UNDOCUMENTED: the numbers of the errors, in the order of the documentation.
#ifndef APX_MATTER_H
#define APX_MATTER_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const MTRErrorDomain;
typedef NS_ERROR_ENUM(MTRErrorDomain, MTRErrorCode) {
  MTRErrorCodeGeneralError = 1, MTRErrorCodeInvalidStringLength, MTRErrorCodeInvalidIntegerValue, MTRErrorCodeInvalidArgument,
  MTRErrorCodeInvalidMessageLength, MTRErrorCodeInvalidState, MTRErrorCodeWrongAddressType, MTRErrorCodeIntegrityCheckFailed, MTRErrorCodeTimeout,
  MTRErrorCodeBufferTooSmall, MTRErrorCodeFabricExists, MTRErrorCodeUnknownSchema, MTRErrorCodeSchemaMismatch, MTRErrorCodeTLVDecodeFailed,
  MTRErrorCodeDNSSDUnauthorized, MTRErrorCodeCancelled, MTRErrorCodeAccessDenied, MTRErrorCodeBusy, MTRErrorCodeNotFound
};

// The bits and numbers of a code, as the published specification has them.
typedef NS_OPTIONS(NSUInteger, MTRDiscoveryCapabilities) {
  MTRDiscoveryCapabilitiesSoftAP = 1 << 0, MTRDiscoveryCapabilitiesBLE = 1 << 1, MTRDiscoveryCapabilitiesOnNetwork = 1 << 2,
  MTRDiscoveryCapabilitiesAllMask = MTRDiscoveryCapabilitiesSoftAP | MTRDiscoveryCapabilitiesBLE | MTRDiscoveryCapabilitiesOnNetwork
};
typedef NS_ENUM(NSUInteger, MTRCommissioningFlow) {
  MTRCommissioningFlowStandard, MTRCommissioningFlowUserActionRequired, MTRCommissioningFlowCustom, MTRCommissioningFlowInvalid
};
typedef NS_ENUM(NSUInteger, MTROptionalQRCodeInfoType) {
  MTROptionalQRCodeInfoTypeUnknown, MTROptionalQRCodeInfoTypeString, MTROptionalQRCodeInfoTypeInt32
};

@interface MTROptionalQRCodeInfo : NSObject <NSCopying>
- (instancetype)initWithTag:(NSNumber *)tag stringValue:(NSString *)value;
- (instancetype)initWithTag:(NSNumber *)tag int32Value:(int32_t)value;
@property (nonatomic, copy, readonly) NSNumber *tag;
@property (nonatomic, assign, readonly) MTROptionalQRCodeInfoType type;
@property (nonatomic, copy, readonly, nullable) NSNumber *integerValue;
@property (nonatomic, copy, readonly, nullable) NSString *stringValue;
@property (nonatomic, copy) NSNumber *infoType;
- (void)setTag:(NSNumber *)tag;
- (void)setType:(MTROptionalQRCodeInfoType)type;
- (void)setIntegerValue:(NSNumber *)integerValue;
- (void)setStringValue:(NSString *)stringValue;
@end

@interface MTRSetupPayload : NSObject <NSCopying, NSSecureCoding>
- (nullable instancetype)initWithPayload:(NSString *)payload;
- (instancetype)initWithSetupPasscode:(NSNumber *)setupPasscode discriminator:(NSNumber *)discriminator;
+ (nullable MTRSetupPayload *)setupPayloadWithOnboardingPayload:(NSString *)onboardingPayload error:(NSError *__autoreleasing *)error;
@property (nonatomic, copy) NSNumber *version, *vendorID, *productID, *discriminator, *setupPasscode, *setUpPINCode;
@property (nonatomic, assign) MTRCommissioningFlow commissioningFlow;
@property (nonatomic, assign) MTRDiscoveryCapabilities discoveryCapabilities;
@property (nonatomic, copy, nullable) NSNumber *rendezvousInformation;
@property (nonatomic, assign) BOOL hasShortDiscriminator;
@property (nonatomic, copy, nullable) NSString *serialNumber;
@property (nonatomic, copy, readonly) NSArray<MTROptionalQRCodeInfo *> *vendorElements;
- (nullable MTROptionalQRCodeInfo *)vendorElementWithTag:(NSNumber *)tag;
- (void)removeVendorElementWithTag:(NSNumber *)tag;
- (void)addOrReplaceVendorElement:(MTROptionalQRCodeInfo *)element;
- (nullable NSArray<MTROptionalQRCodeInfo *> *)getAllOptionalVendorData:(NSError *__autoreleasing *)error;
@property (nonatomic, assign, readonly, getter=isConcatenated) BOOL concatenated;
@property (nonatomic, strong) NSArray<MTRSetupPayload *> *subPayloads;
- (nullable NSString *)manualEntryCode;
- (nullable NSString *)qrCodeString;
- (nullable NSString *)qrCodeString:(NSError *__autoreleasing *)error;
+ (NSUInteger)generateRandomPIN;
+ (NSNumber *)generateRandomSetupPasscode;
+ (BOOL)isValidSetupPasscode:(NSNumber *)setupPasscode;
@end

@interface MTROnboardingPayloadParser : NSObject
+ (nullable MTRSetupPayload *)setupPayloadForOnboardingPayload:(NSString *)onboardingPayload error:(NSError *__autoreleasing *)error;
@end
NS_ASSUME_NONNULL_END
#endif
