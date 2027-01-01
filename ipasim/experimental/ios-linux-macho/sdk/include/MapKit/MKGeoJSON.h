#ifndef APX_MKGEOJSON_H
#define APX_MKGEOJSON_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface MKGeoJSONFeature : NSObject <MKGeoJSONObject>
@property (nonatomic, readonly, nullable) NSString *identifier;
@property (nonatomic, readonly, nullable) NSData *properties;
@property (nonatomic, readonly) NSArray<__kindof MKShape<MKGeoJSONObject> *> *geometry;
@end
@interface MKGeoJSONDecoder : NSObject
- (nullable NSArray<id<MKGeoJSONObject>> *)geoJSONObjectsWithData:(NSData *)data error:(NSError **)error NS_SWIFT_NAME(decode(_:));
@end
NS_ASSUME_NONNULL_END
#endif
