#ifndef APX_CIBARCODEDESCRIPTOR_H
#define APX_CIBARCODEDESCRIPTOR_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// What a code is made of, enough to draw it again or to read it with a parser of one's own.
@interface CIBarcodeDescriptor : NSObject <NSSecureCoding, NSCopying>
@end

typedef NS_ENUM(NSInteger, CIQRCodeErrorCorrectionLevel) {
  CIQRCodeErrorCorrectionLevelL = 'L',
  CIQRCodeErrorCorrectionLevelM = 'M',
  CIQRCodeErrorCorrectionLevelQ = 'Q',
  CIQRCodeErrorCorrectionLevelH = 'H',
} NS_SWIFT_NAME(CIQRCodeDescriptor.ErrorCorrectionLevel);
NS_SWIFT_NAME(CIQRCodeDescriptor)
@interface CIQRCodeDescriptor : CIBarcodeDescriptor
@property (readonly) NSData *errorCorrectedPayload;
@property (readonly) NSInteger symbolVersion;
@property (readonly) uint8_t maskPattern;
@property (readonly) CIQRCodeErrorCorrectionLevel errorCorrectionLevel;
- (nullable instancetype)initWithPayload:(NSData *)errorCorrectedPayload symbolVersion:(NSInteger)symbolVersion maskPattern:(uint8_t)maskPattern
                    errorCorrectionLevel:(CIQRCodeErrorCorrectionLevel)errorCorrectionLevel;
+ (nullable instancetype)descriptorWithPayload:(NSData *)errorCorrectedPayload symbolVersion:(NSInteger)symbolVersion maskPattern:(uint8_t)maskPattern
                          errorCorrectionLevel:(CIQRCodeErrorCorrectionLevel)errorCorrectionLevel;
@end

@interface CIAztecCodeDescriptor : CIBarcodeDescriptor
@property (readonly) NSData *errorCorrectedPayload;
@property (readonly) BOOL isCompact;
@property (readonly) NSInteger layerCount;
@property (readonly) NSInteger dataCodewordCount;
- (nullable instancetype)initWithPayload:(NSData *)errorCorrectedPayload isCompact:(BOOL)isCompact layerCount:(NSInteger)layerCount
                       dataCodewordCount:(NSInteger)dataCodewordCount;
+ (nullable instancetype)descriptorWithPayload:(NSData *)errorCorrectedPayload isCompact:(BOOL)isCompact layerCount:(NSInteger)layerCount
                             dataCodewordCount:(NSInteger)dataCodewordCount;
@end

@interface CIPDF417CodeDescriptor : CIBarcodeDescriptor
@property (readonly) NSData *errorCorrectedPayload;
@property (readonly) BOOL isCompact;
@property (readonly) NSInteger rowCount;
@property (readonly) NSInteger columnCount;
- (nullable instancetype)initWithPayload:(NSData *)errorCorrectedPayload isCompact:(BOOL)isCompact rowCount:(NSInteger)rowCount columnCount:(NSInteger)columnCount;
+ (nullable instancetype)descriptorWithPayload:(NSData *)errorCorrectedPayload isCompact:(BOOL)isCompact rowCount:(NSInteger)rowCount
                                   columnCount:(NSInteger)columnCount;
@end

typedef NS_ENUM(NSInteger, CIDataMatrixCodeECCVersion) {
  CIDataMatrixCodeECCVersion000 = 0,
  CIDataMatrixCodeECCVersion050 = 50,
  CIDataMatrixCodeECCVersion080 = 80,
  CIDataMatrixCodeECCVersion100 = 100,
  CIDataMatrixCodeECCVersion140 = 140,
  CIDataMatrixCodeECCVersion200 = 200,
} NS_SWIFT_NAME(CIDataMatrixCodeDescriptor.ECCVersion);
@interface CIDataMatrixCodeDescriptor : CIBarcodeDescriptor
@property (readonly) NSData *errorCorrectedPayload;
@property (readonly) NSInteger rowCount;
@property (readonly) NSInteger columnCount;
@property (readonly) CIDataMatrixCodeECCVersion eccVersion;
- (nullable instancetype)initWithPayload:(NSData *)errorCorrectedPayload rowCount:(NSInteger)rowCount columnCount:(NSInteger)columnCount
                              eccVersion:(CIDataMatrixCodeECCVersion)eccVersion;
+ (nullable instancetype)descriptorWithPayload:(NSData *)errorCorrectedPayload rowCount:(NSInteger)rowCount columnCount:(NSInteger)columnCount
                                    eccVersion:(CIDataMatrixCodeECCVersion)eccVersion;
@end
NS_ASSUME_NONNULL_END
#endif
