// Tracks of metadata: their descriptions, a film with one that is written and read again, and what a player tells of it.
#import "Check.h"

#define S(name) ((__bridge NSString *)(name))
static NSDictionary *wanted(NSString *identifier, CFStringRef type, NSString *tag) {
  NSMutableDictionary *d = [@{S(kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier) : identifier, S(kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType) : S(type)} mutableCopy];
  if (tag) d[S(kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag)] = tag;
  return d;
}
static AVMetadataItem *item(NSString *identifier, CFStringRef type, id value) {
  AVMutableMetadataItem *i = [AVMutableMetadataItem metadataItem];
  i.identifier = identifier;
  i.dataType = S(type);
  i.value = value;
  return i;
}
static AVTimedMetadataGroup *group(NSArray *items, double from, double lasts) {
  return [[AVTimedMetadataGroup alloc] initWithItems:items timeRange:CMTimeRangeMake(CMTimeMakeWithSeconds(from, 600), CMTimeMakeWithSeconds(lasts, 600))];
}
static NSString *const NOTE = @"mdta/dev.apksim.note", *const HEAT = @"mdta/dev.apksim.heat", *const SPOT = @"mdta/dev.apksim.spot", *const OWN = @"mdta/dev.apksim.own";

void check_describes(void) {
  CFStringRef s = NULL;
  CFTypeRef k = NULL;
  CFDataRef d = NULL;
  INT(CMMetadataCreateIdentifierForKeyAndKeySpace(NULL, CFSTR("com.example a"), kCMMetadataKeySpace_QuickTimeMetadata, &s), 0);
  SAME(CFBridgingRelease(s), @"mdta/com.example%20a");
  INT(CMMetadataCreateIdentifierForKeyAndKeySpace(NULL, (__bridge CFTypeRef) @0x54495432, kCMMetadataKeySpace_ID3, &s), 0);
  SAME(CFBridgingRelease(s), @"id3/TIT2");
  INT(CMMetadataCreateIdentifierForKeyAndKeySpace(NULL, CFSTR("TIT"), kCMMetadataKeySpace_ID3, &s), kCMMetadataIdentifierError_BadKeyLength);
  INT(CMMetadataCreateIdentifierForKeyAndKeySpace(NULL, (__bridge CFTypeRef) @5, kCMMetadataKeySpace_QuickTimeMetadata, &s), kCMMetadataIdentifierError_BadKeyType);
  INT(CMMetadataCreateKeyFromIdentifier(NULL, CFSTR("mdta/com.example%20a"), &k), 0);
  SAME(CFBridgingRelease(k), @"com.example a");
  INT(CMMetadataCreateKeyFromIdentifier(NULL, CFSTR("id3/TIT2"), &k), 0);
  SAME(CFBridgingRelease(k), @0x54495432);
  INT(CMMetadataCreateKeyFromIdentifierAsCFData(NULL, CFSTR("itsk/%A9nam"), &d), 0);
  SAME(CFBridgingRelease(d), [NSData dataWithBytes:"\xa9nam" length:4]);
  INT(CMMetadataCreateKeyFromIdentifier(NULL, CFSTR("nothing"), &k), kCMMetadataIdentifierError_BadIdentifier);
  INT(CMMetadataCreateKeySpaceFromIdentifier(NULL, CFSTR("id3/TIT2"), &s), 0);
  SAME(CFBridgingRelease(s), S(kCMMetadataKeySpace_ID3));

  // Kinds of values: one of the app's own stands for one of the base ones.
  CFStringRef own = CFSTR("dev.apksim.percent");
  CHECK(!CMMetadataDataTypeRegistryDataTypeIsRegistered(own));
  INT(CMMetadataDataTypeRegistryRegisterDataType(own, CFSTR("Percent"), (__bridge CFArrayRef) @[]), kCMMetadataDataTypeRegistryError_RequiresConformingBaseType);
  INT(CMMetadataDataTypeRegistryRegisterDataType(own, CFSTR("Percent"), (__bridge CFArrayRef)(@[ S(kCMMetadataBaseDataType_UTF8), S(kCMMetadataBaseDataType_PNG) ])),
      kCMMetadataDataTypeRegistryError_MultipleConformingBaseTypes);
  NSArray *to = @[ S(kCMMetadataBaseDataType_SInt16) ];
  INT(CMMetadataDataTypeRegistryRegisterDataType(own, CFSTR("Percent"), (__bridge CFArrayRef)to), 0);
  INT(CMMetadataDataTypeRegistryRegisterDataType(own, CFSTR("Percent"), (__bridge CFArrayRef)to), 0);
  INT(CMMetadataDataTypeRegistryRegisterDataType(own, CFSTR("Percent"), (__bridge CFArrayRef) @[ S(kCMMetadataBaseDataType_UTF8) ]), kCMMetadataDataTypeRegistryError_DataTypeAlreadyRegistered);
  CHECK(CMMetadataDataTypeRegistryDataTypeConformsToDataType(own, kCMMetadataBaseDataType_SInt16));
  CHECK(!CMMetadataDataTypeRegistryDataTypeConformsToDataType(own, kCMMetadataBaseDataType_UTF8));
  SAME(S(CMMetadataDataTypeRegistryGetBaseDataTypeForConformingDataType(own)), S(kCMMetadataBaseDataType_SInt16));
  SAME(S(CMMetadataDataTypeRegistryGetBaseDataTypeForConformingDataType(kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709)), S(kCMMetadataBaseDataType_UTF8));
  CHECK(CMMetadataDataTypeRegistryDataTypeIsBaseDataType(kCMMetadataBaseDataType_JSON) && !CMMetadataDataTypeRegistryDataTypeIsBaseDataType(own));

  // Descriptions: each kind of value has a short number, and two that are merged keep those of the first.
  CMFormatDescriptionRef a = NULL, b = NULL, both = NULL, again = NULL;
  INT(CMMetadataFormatDescriptionCreateWithMetadataSpecifications(NULL, kCMMetadataFormatType_Boxed, (__bridge CFArrayRef)(@[ wanted(NOTE, kCMMetadataBaseDataType_UTF8, @"de"), wanted(HEAT, kCMMetadataBaseDataType_Float32, nil) ]), &a), 0);
  INT(CMMetadataFormatDescriptionCreateWithMetadataSpecifications(NULL, kCMMetadataFormatType_Boxed, (__bridge CFArrayRef)(@[ wanted(SPOT, own, nil), wanted(HEAT, kCMMetadataBaseDataType_Float32, nil) ]), &b), 0);
  INT(CMFormatDescriptionGetMediaType(a), kCMMediaType_Metadata);
  SAME((__bridge id)CMMetadataFormatDescriptionGetIdentifiers(a), (@[ NOTE, HEAT ]));
  INT(CMMetadataFormatDescriptionCreateByMergingMetadataFormatDescriptions(NULL, a, b, &both), 0);
  SAME((__bridge id)CMMetadataFormatDescriptionGetIdentifiers(both), (@[ NOTE, HEAT, SPOT ]));
  NSDictionary *first = (__bridge id)CMMetadataFormatDescriptionGetKeyWithLocalID(a, 1);
  SAME(first[S(kCMMetadataFormatDescriptionKey_LanguageTag)], @"de");
  SAME(first, (__bridge id)CMMetadataFormatDescriptionGetKeyWithLocalID(both, 1));
  CHECK(!CMMetadataFormatDescriptionGetKeyWithLocalID(a, 3) && CMMetadataFormatDescriptionGetKeyWithLocalID(both, 3));
  CMBlockBufferRef bytes = NULL;
  INT(CMMetadataFormatDescriptionCopyAsBigEndianMetadataDescriptionBlockBuffer(NULL, a, NULL, &bytes), 0);
  INT(CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionBlockBuffer(NULL, bytes, NULL, &again), 0);
  CHECK(CMFormatDescriptionEqual(a, again));
  // Bytes that end too early, anywhere, are no description, or one of fewer kinds.
  size_t n = CMBlockBufferGetDataLength(bytes);
  NSMutableData *all = [NSMutableData dataWithLength:n];
  CMBlockBufferCopyDataBytes(bytes, 0, n, all.mutableBytes);
  for (size_t i = 0; i < n; i++) {
    CMFormatDescriptionRef less = NULL;
    NSData *part = [NSData dataWithBytes:all.bytes length:i];
    CHECK(CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionData(NULL, part.bytes, i, NULL, &less));
    ((uint8_t *)all.mutableBytes)[i] ^= 0x41;
    if (!CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionData(NULL, all.bytes, n, NULL, &less)) CFRelease(less);
    ((uint8_t *)all.mutableBytes)[i] ^= 0x41;
  }
  CFRelease(bytes), CFRelease(a), CFRelease(b), CFRelease(both), CFRelease(again);
}

static NSURL *noted(NSString *name, AVFileType type) {  // four seconds of pictures; notes from 0.5 to 1.5, from 1.5 to 2, and from 3 to 3.5
  NSURL *u = place(name);
  AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:u fileType:type error:NULL];
  CMMetadataDataTypeRegistryRegisterDataType(CFSTR("dev.apksim.percent"), CFSTR("Percent"), (__bridge CFArrayRef) @[ S(kCMMetadataBaseDataType_SInt16) ]);
  NSArray *rich = @[ item(NOTE, kCMMetadataBaseDataType_UTF8, @"Grüße"), item(HEAT, kCMMetadataBaseDataType_Float32, @21.5),
                     item(SPOT, kCMMetadataBaseDataType_PointF32, CFBridgingRelease(CGPointCreateDictionaryRepresentation(CGPointMake(0.25, 0.5)))), item(OWN, CFSTR("dev.apksim.percent"), @-7) ];
  CMFormatDescriptionRef f = [group(rich, 0, 1) copyFormatDescription];
  AVAssetWriterInput *v = pictures(), *m = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeMetadata outputSettings:nil sourceFormatHint:f];
  CFRelease(f);
  AVAssetWriterInputPixelBufferAdaptor *p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  AVAssetWriterInputMetadataAdaptor *notes = [AVAssetWriterInputMetadataAdaptor assetWriterInputMetadataAdaptorWithAssetWriterInput:m];
  CHECK(thrown(^{ (void)[[AVAssetWriterInputMetadataAdaptor alloc] initWithAssetWriterInput:v]; }));
  CHECK([w canAddInput:m]);
  [w addInput:v];
  [w addInput:m];
  CHECK([m canAddTrackAssociationWithTrackOfInput:v type:AVTrackAssociationTypeMetadataReferent] && ![v canAddTrackAssociationWithTrackOfInput:m type:AVTrackAssociationTypeMetadataReferent]);
  [m addTrackAssociationWithTrackOfInput:v type:AVTrackAssociationTypeMetadataReferent];
  CHECK([w startWriting]);
  [w startSessionAtSourceTime:kCMTimeZero];
  for (int i = 0; i < 16; i++) {
    CVPixelBufferRef b = shade(i * 15);
    CHECK([p appendPixelBuffer:b withPresentationTime:CMTimeMake(i, 4)]);
    CVPixelBufferRelease(b);
  }
  CHECK([notes appendTimedMetadataGroup:group(rich, 0.5, 1)]);
  CHECK(![notes appendTimedMetadataGroup:group(rich, 0.2, 1)]);                                                    // before the last one
  CHECK(![notes appendTimedMetadataGroup:group(@[ item(@"mdta/dev.apksim.other", kCMMetadataBaseDataType_UTF8, @"x") ], 1.5, 1)]);  // not described
  CHECK(![notes appendTimedMetadataGroup:group(@[ item(OWN, CFSTR("dev.apksim.percent"), @40000) ], 1.5, 1)]);     // no such number of 16 bits
  CHECK([notes appendTimedMetadataGroup:group(@[ item(NOTE, kCMMetadataBaseDataType_UTF8, @"second") ], 1.5, 0.5)]);
  CHECK([notes appendTimedMetadataGroup:group(@[ item(NOTE, kCMMetadataBaseDataType_UTF8, @"third"), item(NOTE, kCMMetadataBaseDataType_UTF8, @"fourth") ], 3, 0.5)]);
  [w endSessionAtSourceTime:CMTimeMake(4, 1)];
  __block BOOL done = NO;
  [w finishWritingWithCompletionHandler:^{ dispatch_async(dispatch_get_main_queue(), ^{ done = YES; }); }];
  WAIT(done);
  INT(w.status, AVAssetWriterStatusCompleted);
  return u;
}
static NSArray<AVTimedMetadataGroup *> *groups(AVAsset *asset) {
  AVAssetTrack *t = [asset tracksWithMediaType:AVMediaTypeMetadata].firstObject;
  AVAssetReader *r = [[AVAssetReader alloc] initWithAsset:asset error:NULL];
  if (!t || !r) return nil;
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
  [r addOutput:o];
  AVAssetReaderOutputMetadataAdaptor *a = [AVAssetReaderOutputMetadataAdaptor assetReaderOutputMetadataAdaptorWithAssetReaderTrackOutput:o];
  CHECK(thrown(^{ (void)[[AVAssetReaderOutputMetadataAdaptor alloc] initWithAssetReaderTrackOutput:o]; }));
  CHECK([r startReading]);
  CHECK(thrown(^{ (void)[o copyNextSampleBuffer]; }));
  NSMutableArray *all = [NSMutableArray array];
  for (AVTimedMetadataGroup *g; (g = [a nextTimedMetadataGroup]);) [all addObject:g];
  INT(r.status, AVAssetReaderStatusCompleted);
  return all;
}
static void look(AVAsset *asset) {
  NSArray<AVTimedMetadataGroup *> *all = groups(asset);
  INT(all.count, 4);
  if (all.count != 4) return;
  double at[] = {0.5, 1.5, 2, 3}, lasts[] = {1, 0.5, 1, 0.5};
  int items[] = {4, 1, 0, 2};
  for (int i = 0; i < 4; i++) {
    NEAR(CMTimeGetSeconds(all[i].timeRange.start), at[i], 1e-6);
    NEAR(CMTimeGetSeconds(all[i].timeRange.duration), lasts[i], 1e-6);
    INT(all[i].items.count, items[i]);
  }
  NSArray<AVMetadataItem *> *rich = all[0].items;
  SAME(rich[0].identifier, NOTE);
  SAME(rich[0].stringValue, @"Grüße");
  SAME(rich[0].dataType, S(kCMMetadataBaseDataType_UTF8));
  SAME(rich[1].numberValue, @21.5);
  CGPoint p = CGPointZero;
  CHECK([(id)rich[2].value isKindOfClass:NSDictionary.class] && CGPointMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)rich[2].value, &p));
  CHECK(p.x == 0.25 && p.y == 0.5);
  SAME(rich[3].numberValue, @-7);
  SAME(rich[3].dataType, @"dev.apksim.percent");
  NEAR(CMTimeGetSeconds(rich[3].time), 0.5, 1e-6);
  SAME([all[3].items valueForKey:@"stringValue"], (@[ @"third", @"fourth" ]));
}

void check_tracks(void) {
  for (AVFileType type in @[ AVFileTypeQuickTimeMovie, AVFileTypeMPEG4 ]) {
    AVAsset *asset = [AVURLAsset URLAssetWithURL:noted(@"noted.mov", type) options:nil];
    INT(asset.tracks.count, 2);
    AVAssetTrack *m = [asset tracksWithMediaType:AVMediaTypeMetadata].firstObject, *v = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    CMFormatDescriptionRef f = (__bridge CMFormatDescriptionRef)m.formatDescriptions.firstObject;
    SAME(f ? (__bridge id)CMMetadataFormatDescriptionGetIdentifiers(f) : nil, (@[ NOTE, HEAT, SPOT, OWN ]));
    SAME(m.availableTrackAssociationTypes, @[ AVTrackAssociationTypeMetadataReferent ]);
    SAME([m associatedTracksOfType:AVTrackAssociationTypeMetadataReferent], @[ v ]);
    SAME(v.availableTrackAssociationTypes, @[]);
    look(asset);
    double first, last;
    INT(samples(asset, v, &first, &last), 16);
    // A second of it behind a second of nothing: the note comes at its new place.
    AVMutableComposition *c = [AVMutableComposition composition];
    CHECK([c insertTimeRange:CMTimeRangeMake(CMTimeMake(3, 2), CMTimeMake(1, 1)) ofAsset:asset atTime:kCMTimeZero error:NULL]);
    NSArray<AVTimedMetadataGroup *> *some = groups(c);
    INT(some.count, 2);
    NEAR(CMTimeGetSeconds(some.firstObject.timeRange.start), 0, 1e-6);
    SAME(some.firstObject.items.firstObject.stringValue, @"second");
  }
  // One that never gets a sample has no track, and what refers to it neither.
  AVAssetWriterInput *none = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeMetadata outputSettings:nil];
  AVAssetWriter *sounds = [AVAssetWriter assetWriterWithURL:place(@"x.wav") fileType:AVFileTypeWAVE error:NULL];
  CHECK(![sounds canAddInput:none]);
}

@interface Heard : NSObject <AVPlayerItemMetadataOutputPushDelegate> {
 @public
  NSMutableArray<AVTimedMetadataGroup *> *all;
  AVPlayerItemTrack *track;
  int flushed;
}
@end
@implementation Heard
- (void)metadataOutput:(AVPlayerItemMetadataOutput *)output didOutputTimedMetadataGroups:(NSArray *)groups fromPlayerItemTrack:(AVPlayerItemTrack *)from {
  [all addObjectsFromArray:groups];
  track = from;
}
- (void)outputSequenceWasFlushed:(AVPlayerItemOutput *)output { flushed++; }
- (NSString *)said {
  NSMutableArray *a = [NSMutableArray array];
  for (AVTimedMetadataGroup *g in all) [a addObject:[[g.items valueForKey:@"stringValue"] componentsJoinedByString:@"+"]];
  return [a componentsJoinedByString:@","];
}
@end
void check_plays(void) {
  AVPlayerItem *i = [AVPlayerItem playerItemWithURL:noted(@"played.mov", AVFileTypeQuickTimeMovie)];
  AVPlayerItemMetadataOutput *o = [[AVPlayerItemMetadataOutput alloc] initWithIdentifiers:@[ NOTE ]];
  Heard *h = [Heard new];
  h->all = [NSMutableArray array];
  [o setDelegate:h queue:dispatch_get_main_queue()];
  [i addOutput:o];
  AVPlayer *p = [AVPlayer playerWithPlayerItem:i];
  p.volume = 0;
  CHECK(!i.timedMetadata.count);  // it is told from the first question on
  p.rate = 4;
  WAIT([h.said isEqual:@"Grüße,second,,third+fourth"]);
  SAME(h.said, @"Grüße,second,,third+fourth");
  SAME(h->track.assetTrack.mediaType, AVMediaTypeMetadata);
  WAIT([i.timedMetadata.lastObject.stringValue isEqual:@"fourth"]);  // from an output of its own, which may come later
  [p pause];
  // A jump tells what is in force at its end.
  [h->all removeAllObjects];
  __block BOOL there = NO;
  [i seekToTime:CMTimeMake(1, 1) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL yes) { there = yes; }];
  WAIT(there && h->all.count);
  SAME(h.said, @"Grüße");
  CHECK(h->flushed > 0);
}
