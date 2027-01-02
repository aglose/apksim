// Metadata for a part of a film: apps make it themselves, and it comes from tracks of files and from streams.
#import "AVPlayer_Private.h"
#include "apx.h"

@implementation AVMetadataGroup
- (NSArray *)items { return @[]; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, items=%@>", self.class, self, self.items]; }
@end
@implementation AVTimedMetadataGroup {
 @package
  NSArray *_items;
  CMTimeRange _timeRange;
}
- (instancetype)init { return [self initWithItems:@[] timeRange:kCMTimeRangeInvalid]; }
- (instancetype)initWithItems:(NSArray *)items timeRange:(CMTimeRange)range {
  if ((self = [super init])) _items = [items copy] ?: @[], _timeRange = range;
  return self;
}
- (instancetype)initWithSampleBuffer:(CMSampleBufferRef)sample {
  CMFormatDescriptionRef f = sample ? CMSampleBufferGetFormatDescription(sample) : NULL;
  CMBlockBufferRef block = sample ? CMSampleBufferGetDataBuffer(sample) : NULL;
  if (!f || CMFormatDescriptionGetMediaType(f) != kCMMediaType_Metadata) return nil;
  if (CMFormatDescriptionGetMediaSubType(f) != kCMMetadataFormatType_Boxed) {
    apx_gap("AVFoundation: a group of metadata from a sample that is not boxed");
    return nil;
  }
  NSMutableData *d = [NSMutableData dataWithLength:block ? CMBlockBufferGetDataLength(block) : 0];
  if (d.length && CMBlockBufferCopyDataBytes(block, 0, d.length, d.mutableBytes)) return nil;
  CMTimeRange range = CMTimeRangeMake(CMSampleBufferGetPresentationTimeStamp(sample), CMSampleBufferGetDuration(sample));
  return [self initWithItems:ApxMetadataOfSample(d, f, range) timeRange:range];
}
- (NSArray *)items { return _items; }
- (CMTimeRange)timeRange { return _timeRange; }
- (CMFormatDescriptionRef)copyFormatDescription { return ApxMetadataFormatOf(_items); }
- (id)copyWithZone:(NSZone *)zone { return self.class == AVTimedMetadataGroup.class ? self : [[AVTimedMetadataGroup alloc] initWithItems:_items timeRange:_timeRange]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [[AVMutableTimedMetadataGroup alloc] initWithItems:_items timeRange:_timeRange]; }
@end
@implementation AVMutableTimedMetadataGroup
@dynamic items, timeRange;
- (void)setItems:(NSArray *)items { _items = [items copy] ?: @[]; }
- (void)setTimeRange:(CMTimeRange)range { _timeRange = range; }
@end
@implementation AVDateRangeMetadataGroup {
 @package
  NSArray *_items;
  NSDate *_startDate, *_endDate;
}
- (instancetype)initWithItems:(NSArray *)items startDate:(NSDate *)start endDate:(NSDate *)end {
  if ((self = [super init])) _items = [items copy] ?: @[], _startDate = [start copy], _endDate = [end copy];
  return self;
}
- (NSArray *)items { return _items; }
- (NSDate *)startDate { return _startDate; }
- (NSDate *)endDate { return _endDate; }
- (id)_apxCopyAs:(Class)kind {
  AVDateRangeMetadataGroup *g = [[kind alloc] initWithItems:_items startDate:_startDate endDate:_endDate];
  g.uniqueID = self.uniqueID;
  g.classifyingLabel = self.classifyingLabel;
  return g;
}
- (id)copyWithZone:(NSZone *)zone { return self.class == AVDateRangeMetadataGroup.class ? self : [self _apxCopyAs:AVDateRangeMetadataGroup.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxCopyAs:AVMutableDateRangeMetadataGroup.class]; }
@end
@implementation AVMutableDateRangeMetadataGroup
@dynamic items, startDate, endDate;
- (void)setItems:(NSArray *)items { _items = [items copy] ?: @[]; }
- (void)setStartDate:(NSDate *)date { _startDate = [date copy]; }
- (void)setEndDate:(NSDate *)date { _endDate = [date copy]; }
@end

// What says who made it, where, or with what. UNDOCUMENTED: which names those are.
@implementation AVMetadataItemFilter
+ (AVMetadataItemFilter *)metadataItemFilterForSharing {
  static AVMetadataItemFilter *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [self new]; });
  return one;
}
@end
@implementation AVMetadataItem (ApxFilter)
+ (NSArray *)metadataItemsFromArray:(NSArray<AVMetadataItem *> *)items filteredByMetadataItemFilter:(AVMetadataItemFilter *)filter {
  if (!filter) return items;
  NSSet *common = [NSSet setWithObjects:AVMetadataCommonKeyLocation, AVMetadataCommonKeyMake, AVMetadataCommonKeyModel, AVMetadataCommonKeyCreationDate, AVMetadataCommonKeyLastModifiedDate,
                                        AVMetadataCommonKeyIdentifier, nil];
  return [items objectsAtIndexes:[items indexesOfObjectsPassingTest:^BOOL(AVMetadataItem *i, NSUInteger n, BOOL *stop) {
    NSString *key = [(id)i.key isKindOfClass:NSString.class] ? [(NSString *)i.key lowercaseString] : @"";
    return !(i.commonKey && [common containsObject:i.commonKey]) && ![key containsString:@"location"] && ![key containsString:@"identifier"] && ![key isEqual:@"\u00a9xyz"];
  }]];
}
@end
