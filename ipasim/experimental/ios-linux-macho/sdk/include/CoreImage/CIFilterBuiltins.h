// Filters with typed properties (Swift: import CoreImage.CIFilterBuiltins). Only the ones here so far: the others are asked for by name.
#ifndef APX_CIFILTERBUILTINS_H
#define APX_CIFILTERBUILTINS_H
#import <CoreImage/CIBarcodeDescriptor.h>
#import <CoreImage/CIFilter.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_NAME(CIFilterProtocol)
@protocol CIFilter
@property (readonly, nonatomic, nullable) CIImage *outputImage;
@end
@protocol CIQRCodeGenerator <CIFilter>
@property (nonatomic, retain) NSData *message;
@property (nonatomic, retain) NSString *correctionLevel;
@end
@protocol CIBarcodeGenerator <CIFilter>
@property (nonatomic, retain) CIBarcodeDescriptor *barcodeDescriptor;
@end
@protocol CICode128BarcodeGenerator <CIFilter>
@property (nonatomic, retain) NSData *message;
@property (nonatomic) float quietSpace;
@property (nonatomic) float barcodeHeight;
@end
@protocol CIAztecCodeGenerator <CIFilter>
@property (nonatomic, retain) NSData *message;
@property (nonatomic) float correctionLevel;
@property (nonatomic) float layers;
@property (nonatomic) float compactStyle;
@end
@protocol CIPDF417BarcodeGenerator <CIFilter>
@property (nonatomic, retain) NSData *message;
@property (nonatomic) float minWidth;
@property (nonatomic) float maxWidth;
@property (nonatomic) float minHeight;
@property (nonatomic) float maxHeight;
@property (nonatomic) float dataColumns;
@property (nonatomic) float rows;
@property (nonatomic) float preferredAspectRatio;
@property (nonatomic) float compactionMode;
@property (nonatomic) float compactStyle;
@property (nonatomic) float correctionLevel;
@property (nonatomic) float alwaysSpecifyCompaction;
@end
@interface CIFilter (Builtins)
+ (CIFilter<CICode128BarcodeGenerator> *)code128BarcodeGeneratorFilter NS_SWIFT_NAME(code128BarcodeGenerator());
+ (CIFilter<CIAztecCodeGenerator> *)aztecCodeGeneratorFilter NS_SWIFT_NAME(aztecCodeGenerator());
+ (CIFilter<CIPDF417BarcodeGenerator> *)PDF417BarcodeGenerator NS_SWIFT_NAME(pdf417BarcodeGenerator());
+ (CIFilter<CIQRCodeGenerator> *)QRCodeGenerator NS_SWIFT_NAME(qrCodeGenerator());
+ (CIFilter<CIBarcodeGenerator> *)barcodeGeneratorFilter NS_SWIFT_NAME(barcodeGenerator());
@end
NS_ASSUME_NONNULL_END
#endif
