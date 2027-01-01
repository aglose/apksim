#import "Vision_Private.h"

@interface VNObservation () {
 @package
  NSUUID *_uuid;
  VNConfidence _confidence;
  NSUInteger _requestRevision;
  CMTimeRange _timeRange;
}
@end
@interface VNBarcodeObservation () {
 @package
  VNBarcodeSymbology _symbology;
  NSString *_payloadStringValue;
  NSData *_payloadData;
  CIBarcodeDescriptor *_barcodeDescriptor;
  BOOL _isGS1DataCarrier, _isColorInverted;
}
@end
