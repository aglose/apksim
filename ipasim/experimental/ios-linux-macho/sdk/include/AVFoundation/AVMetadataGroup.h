// Metadata that belongs to a part of a film, and the outputs that hand it to an app.
#ifndef APX_AVMETADATAGROUP_H
#define APX_AVMETADATAGROUP_H
#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface AVMetadataGroup : NSObject
@property (nonatomic, readonly, copy) NSArray<AVMetadataItem *> *items;
@property (nonatomic, readonly, nullable) NSString *classifyingLabel;
@property (nonatomic, readonly, nullable) NSString *uniqueID;
@end
@interface AVTimedMetadataGroup : AVMetadataGroup <NSCopying, NSMutableCopying>
- (instancetype)initWithItems:(NSArray<AVMetadataItem *> *)items timeRange:(CMTimeRange)timeRange;
- (nullable instancetype)initWithSampleBuffer:(CMSampleBufferRef)sampleBuffer;
@property (nonatomic, readonly) CMTimeRange timeRange;
@property (nonatomic, readonly, copy) NSArray<AVMetadataItem *> *items;
- (nullable CMFormatDescriptionRef)copyFormatDescription CF_RETURNS_RETAINED;
@end
@interface AVMutableTimedMetadataGroup : AVTimedMetadataGroup
@property (nonatomic, readwrite) CMTimeRange timeRange;
@property (nonatomic, readwrite, copy) NSArray<AVMetadataItem *> *items;
@end
@interface AVDateRangeMetadataGroup : AVMetadataGroup <NSCopying, NSMutableCopying>
- (instancetype)initWithItems:(NSArray<AVMetadataItem *> *)items startDate:(NSDate *)startDate endDate:(nullable NSDate *)endDate;
@property (nonatomic, readonly, copy) NSDate *startDate;
@property (nonatomic, readonly, copy, nullable) NSDate *endDate;
@property (nonatomic, readonly, copy) NSArray<AVMetadataItem *> *items;
@end
@interface AVMutableDateRangeMetadataGroup : AVDateRangeMetadataGroup
@property (nonatomic, readwrite, copy) NSDate *startDate;
@property (nonatomic, readwrite, copy, nullable) NSDate *endDate;
@property (nonatomic, readwrite, copy) NSArray<AVMetadataItem *> *items;
@end
@interface AVMetadataItemFilter : NSObject
+ (AVMetadataItemFilter *)metadataItemFilterForSharing;
@end
@interface AVMetadataItem (ApxFilter)
+ (NSArray<AVMetadataItem *> *)metadataItemsFromArray:(NSArray<AVMetadataItem *> *)metadataItems filteredByMetadataItemFilter:(AVMetadataItemFilter *)metadataItemFilter;
@end
NS_ASSUME_NONNULL_END
#endif
