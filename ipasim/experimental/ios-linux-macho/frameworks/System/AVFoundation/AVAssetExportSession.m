// An asset to a file: the reader on one side, the writer on the other. What is H.264 or AAC already and fits the preset is copied, for the encoders here
// are small ones or none.
#import "MovieFile.h"
#import "VideoComposition_Private.h"
#include "apx.h"

@interface AVAssetWriter ()
- (int64_t)_apxLength;
- (int64_t)_apxTables;
@end

typedef struct {
  CGSize box;     // zero: as large as it is
  double bits;    // for each pixel; 0: the encoder's own choice
  BOOL hevc, sound, copies, real;  // real: it can be made here
} Preset;
// UNDOCUMENTED: how large and how fine the three qualities are.
static BOOL presetOf(NSString *name, Preset *p) {
  *p = (Preset){.real = YES};
  if (!name) return NO;
  if ([name isEqual:AVAssetExportPresetPassthrough]) return p->copies = YES;
  if ([name isEqual:AVAssetExportPresetAppleM4A]) return p->sound = YES;
  if ([name isEqual:AVAssetExportPresetHighestQuality]) return YES;
  if ([name isEqual:AVAssetExportPresetMediumQuality]) return p->box = CGSizeMake(640, 480), p->bits = 0.2, YES;
  if ([name isEqual:AVAssetExportPresetLowQuality]) return p->box = CGSizeMake(480, 360), p->bits = 0.1, YES;
  if ([name isEqual:AVAssetExportPresetAppleProRes422LPCM] || [name isEqual:AVAssetExportPresetAppleProRes4444LPCM]) return p->real = NO, YES;
  p->hevc = [name containsString:@"HEVC"];
  if ([name containsString:@"Alpha"]) p->real = NO;
  if ([name isEqual:AVAssetExportPresetHEVCHighestQuality] || [name isEqual:AVAssetExportPresetHEVCHighestQualityWithAlpha]) return YES;
  int w = 0, h = 0;
  NSUInteger digit = [name rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location;
  if (digit == NSNotFound || ![[AVAssetExportSession allExportPresets] containsObject:name] || sscanf([name substringFromIndex:digit].UTF8String, "%dx%d", &w, &h) != 2) return NO;
  p->box = CGSizeMake(w, h);
  return YES;
}
static CGSize within(CGSize size, CGSize box) {  // no larger than it is, in its shape, lying or standing
  if (size.height > size.width) box = CGSizeMake(box.height, box.width);
  double k = box.width > 0 ? MIN(1, MIN(box.width / size.width, box.height / size.height)) : 1;
  k = MIN(k, 4096 / MAX(size.width, size.height));  // the encoder's limit
  return CGSizeMake(MAX(2, 2 * round(size.width * k / 2)), MAX(2, 2 * round(size.height * k / 2)));
}
static AVAssetTrack *first(AVAsset *a, AVMediaType type) {
  NSArray<AVAssetTrack *> *all = [a tracksWithMediaType:type];
  for (AVAssetTrack *t in all) if (t.enabled) return t;
  return all.firstObject;
}
static NSError *cannot(NSInteger code, NSString *why) { return ApxMediaError(code, @"Cannot Export", why); }

@implementation AVAssetExportSession {
  Preset _preset;
  AVAssetReader *_reader;
  AVAssetWriter *_writer;
  id<AVVideoCompositing> _customVideoCompositor;
  _Atomic BOOL _cancelled;
}
@synthesize status = _status, progress = _progress, error = _error, customVideoCompositor = _customVideoCompositor;
+ (NSArray *)allExportPresets {
  return @[ AVAssetExportPresetLowQuality, AVAssetExportPresetMediumQuality, AVAssetExportPresetHighestQuality, AVAssetExportPresetHEVCHighestQuality, AVAssetExportPresetHEVCHighestQualityWithAlpha,
            AVAssetExportPreset640x480, AVAssetExportPreset960x540, AVAssetExportPreset1280x720, AVAssetExportPreset1920x1080, AVAssetExportPreset3840x2160, AVAssetExportPresetHEVC1920x1080,
            AVAssetExportPresetHEVC1920x1080WithAlpha, AVAssetExportPresetHEVC3840x2160, AVAssetExportPresetHEVC3840x2160WithAlpha, AVAssetExportPresetHEVC7680x4320, AVAssetExportPresetAppleM4A,
            AVAssetExportPresetAppleProRes422LPCM, AVAssetExportPresetAppleProRes4444LPCM ];
}
static BOOL fits(Preset p, AVAsset *a) {
  if (!p.real || !a.exportable) return NO;
  if (p.sound) return first(a, AVMediaTypeAudio) != nil;
  return p.copies || first(a, AVMediaTypeVideo) != nil;
}
+ (NSArray *)exportPresetsCompatibleWithAsset:(AVAsset *)asset {
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *name in self.allExportPresets) {
    Preset p;
    if (presetOf(name, &p) && fits(p, asset)) [all addObject:name];
  }
  return all;
}
static NSArray *typesOf(Preset p, AVAsset *a) {
  if (!fits(p, a)) return @[];
  BOOL seen = first(a, AVMediaTypeVideo) != nil;
  if (p.sound) return @[ AVFileTypeAppleM4A ];
  if (seen) return @[ AVFileTypeQuickTimeMovie, AVFileTypeMPEG4, AVFileTypeAppleM4V ];
  CMFormatDescriptionRef d = (__bridge CMFormatDescriptionRef)first(a, AVMediaTypeAudio).formatDescriptions.firstObject;
  if (d && CMFormatDescriptionGetMediaSubType(d) == kAudioFormatLinearPCM) return @[ AVFileTypeQuickTimeMovie, AVFileTypeWAVE, AVFileTypeAIFF, AVFileTypeAIFC, AVFileTypeCoreAudioFormat ];
  return @[ AVFileTypeAppleM4A, AVFileTypeQuickTimeMovie, AVFileTypeMPEG4 ];
}
+ (void)determineCompatibilityOfExportPreset:(NSString *)name withAsset:(AVAsset *)asset outputFileType:(AVFileType)type completionHandler:(void (^)(BOOL))handler {
  [asset _apxLoad:^{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      Preset p;
      handler(presetOf(name, &p) && fits(p, asset) && (!type || [typesOf(p, asset) containsObject:type]));
    });
  }];
}
+ (instancetype)exportSessionWithAsset:(AVAsset *)asset presetName:(NSString *)name { return [[self alloc] initWithAsset:asset presetName:name]; }
- (instancetype)initWithAsset:(AVAsset *)asset presetName:(NSString *)name {
  if (!asset || !name) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetExportSession initWithAsset:presetName:] needs an asset and a preset"];
  if (!(self = [super init]) || !presetOf(name, &_preset)) return nil;
  if (!_preset.real) {
    apx_gap([NSString stringWithFormat:@"AVFoundation: exporting with %@", name].UTF8String);
    return nil;
  }
  _asset = [asset copy];  // a composition may change while it is written
  _presetName = [name copy];
  _timeRange = CMTimeRangeMake(kCMTimeZero, kCMTimePositiveInfinity);
  _audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmSpectral;
  return self;
}
- (AVAssetExportSessionStatus)status { return __atomic_load_n(&_status, __ATOMIC_ACQUIRE); }
- (void)_apxTurn:(AVAssetExportSessionStatus)status { __atomic_store_n(&_status, status, __ATOMIC_RELEASE); }
- (void)setVideoComposition:(AVVideoComposition *)c {
  _videoComposition = [c copy];
  _customVideoCompositor = _videoComposition._apxCompositor;
  if (_customVideoCompositor) _videoComposition = [_videoComposition _apxWithCompositor:_customVideoCompositor];
}
- (NSArray *)supportedFileTypes { return typesOf(_preset, _asset); }
- (void)determineCompatibleFileTypesWithCompletionHandler:(void (^)(NSArray<AVFileType> *))handler {
  [_asset _apxLoad:^{ dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(self.supportedFileTypes); }); }];
}
- (CMTimeRange)_apxRange {
  CMTimeRange all = CMTimeRangeMake(kCMTimeZero, _asset.duration), r = _timeRange;
  if (!CMTIME_IS_NUMERIC(r.duration)) r = CMTIME_IS_NUMERIC(r.start) ? CMTimeRangeFromTimeToTime(r.start, _asset.duration) : all;
  return CMTimeRangeGetIntersection(r, all);
}
// ---- How long it may be ----
- (double)_apxBytes {  // a second, about
  double bits = 0;
  for (AVAssetTrack *t in _asset.tracks) {
    BOOL seen = [t.mediaType isEqual:AVMediaTypeVideo];
    if (_preset.copies || (!seen && [t.mediaType isEqual:AVMediaTypeAudio])) {
      bits += t.estimatedDataRate;
    } else if (seen && !_preset.sound) {
      CGSize s = within(_videoComposition ? _videoComposition.renderSize : t.naturalSize, _preset.box);
      bits += s.width * s.height * (t.nominalFrameRate > 0 ? t.nominalFrameRate : 30) * (_preset.bits ?: 0.4);
    }
  }
  return bits / 8;
}
- (long long)estimatedOutputFileLength { return (long long)([self _apxBytes] * MAX(0, CMTimeGetSeconds(self._apxRange.duration))); }
- (CMTime)maxDuration {
  double each = [self _apxBytes];
  CMTime all = self._apxRange.duration;
  return _fileLengthLimit > 0 && each > 0 ? CMTimeMinimum(all, CMTimeMakeWithSeconds((double)_fileLengthLimit / each, 600)) : all;
}
- (void)estimateOutputFileLengthWithCompletionHandler:(void (^)(int64_t, NSError *))handler {
  [_asset _apxLoad:^{ dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(self.estimatedOutputFileLength, self->_asset->_error); }); }];
}
- (void)estimateMaximumDurationWithCompletionHandler:(void (^)(CMTime, NSError *))handler {
  [_asset _apxLoad:^{ dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(self.maxDuration, self->_asset->_error); }); }];
}

// ---- What is copied ----
static uint32_t codecOf(AVAssetTrack *t) {
  CMFormatDescriptionRef d = (__bridge CMFormatDescriptionRef)t.formatDescriptions.firstObject;
  return d ? CMFormatDescriptionGetMediaSubType(d) : 0;
}
- (BOOL)_apxCopies:(AVAssetTrack *)t {
  if (t.formatDescriptions.count != 1) return NO;
  BOOL seen = [t.mediaType isEqual:AVMediaTypeVideo];
  uint32_t codec = codecOf(t);
  if (seen ? _videoComposition != nil : _audioMix != nil) return NO;
  if (t._apxComposed) {
    // Pieces that begin between two key pictures need pictures that nobody is to see, and those of a sound packets that lie over each other.
    NSArray<ApxPart *> *parts = [_asset _apxPartsOf:t];
    int real = 0;
    for (ApxPart *p in parts) {
      if (!p->_track) continue;
      if (real++ && !seen) return NO;
      if (!seen && fabs(p->_shown - p->_length) > 1e-6) return NO;
    }
    if (seen && real > 1) {
      ApxComposedSamples *s = [[ApxComposedSamples alloc] initWithAsset:_asset track:t];
      if (![s open]) return NO;
      BOOL begun = NO;
      for (uint32_t i = 0; i < s->_samples->count; i++) {
        if (![s hides:i]) begun = YES;
        else if (begun) return NO;
      }
    }
  } else if (seen && t._apxMedia && t._apxMedia->parts > 1) {
    // The same of a film whose own edit list has such pieces: the file that is written could not say that some pictures are not to be seen.
    // Without a decoder they are seen, which is better than no file.
    ApxTrackSamples *s = [[ApxTrackSamples alloc] initWithAsset:_asset track:t];
    if ([s open] && s->_samples->edited) {
      BOOL begun = NO;
      for (uint32_t i = 0; i < s->_samples->count; i++) {
        if (ApxSampleShown(s->_samples->sample + i) >= s->_t->from) begun = YES;
        else if (begun && apx_media_decoder()) return NO;
      }
    }
  }
  if (_preset.copies) return YES;
  if (!seen) return codec == kAudioFormatMPEG4AAC;
  CGSize own = t.naturalSize, most = within(own, _preset.box);
  return (codec == 'avc1' || (_preset.hevc && codec == 'hvc1')) && most.width >= own.width - 1 && most.height >= own.height - 1;
}
- (AVAssetReaderOutput *)_apxOutput:(AVAssetTrack *)t sounds:(NSArray<AVAssetTrack *> *)sounds input:(AVAssetWriterInput **)input {
  AVMediaType type = t.mediaType;
  BOOL seen = [type isEqual:AVMediaTypeVideo], movie = [@[ AVFileTypeQuickTimeMovie, AVFileTypeMPEG4, AVFileTypeAppleM4V, AVFileTypeAppleM4A ] containsObject:_outputFileType];
  AVAssetReaderOutput *o;
  if (movie && [self _apxCopies:t]) {
    o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
    *input = [AVAssetWriterInput assetWriterInputWithMediaType:type outputSettings:nil sourceFormatHint:(__bridge CMFormatDescriptionRef)t.formatDescriptions.firstObject];
    if (_preset.copies) (*input).marksOutputTrackAsEnabled = t.enabled;
  } else if (seen) {
    NSDictionary *planes = @{(__bridge id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)};
    CGSize size = t.naturalSize;
    double rate = t.nominalFrameRate;
    if (_videoComposition) {
      AVAssetReaderVideoCompositionOutput *drawn = [AVAssetReaderVideoCompositionOutput assetReaderVideoCompositionOutputWithVideoTracks:[_asset tracksWithMediaType:type] videoSettings:planes];
      drawn.videoComposition = _videoComposition;
      o = drawn;
      size = ApxRenderedSize(_videoComposition, _asset);
      rate = 1 / CMTimeGetSeconds(_videoComposition.frameDuration);
    } else {
      o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:planes];
    }
    if (!(rate > 0 && rate < 1000)) rate = 30;
    if (!(size.width >= 1 && size.height >= 1)) return nil;
    size = within(size, _preset.box);
    NSMutableDictionary *how = [@{AVVideoExpectedSourceFrameRateKey : @(rate)} mutableCopy];
    if (_preset.bits > 0) how[AVVideoAverageBitRateKey] = @(size.width * size.height * rate * _preset.bits);
    *input = [AVAssetWriterInput assetWriterInputWithMediaType:type outputSettings:@{AVVideoCodecKey : _preset.hevc ? AVVideoCodecTypeHEVC : AVVideoCodecTypeH264, AVVideoWidthKey : @(size.width),
                                                               AVVideoHeightKey : @(size.height), AVVideoCompressionPropertiesKey : how}];
    if (!_videoComposition) {  // the moves of the turn are in pixels of the old size
      CGSize own = t.naturalSize;
      CGAffineTransform turn = t.preferredTransform;
      BOOL lies = fabs(turn.b) > 0.5 && fabs(turn.a) < 0.5;
      turn.tx *= lies ? size.height / own.height : size.width / own.width;
      turn.ty *= lies ? size.width / own.width : size.height / own.height;
      (*input).transform = turn;
    }
  } else {
    BOOL big = [_outputFileType isEqual:AVFileTypeAIFF] || [_outputFileType isEqual:AVFileTypeAIFC];
    NSDictionary *pcm = @{AVFormatIDKey : @(kAudioFormatLinearPCM), AVLinearPCMBitDepthKey : @16, AVLinearPCMIsBigEndianKey : @(big)};
    AVAssetReaderAudioMixOutput *mixed = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:sounds audioSettings:nil];
    mixed.audioMix = _audioMix;
    mixed.audioTimePitchAlgorithm = _audioTimePitchAlgorithm;
    o = mixed;
    BOOL plain = !movie || (_preset.copies && codecOf(t) == kAudioFormatLinearPCM && [_outputFileType isEqual:AVFileTypeQuickTimeMovie]);
    *input = [AVAssetWriterInput assetWriterInputWithMediaType:type outputSettings:plain ? pcm : @{AVFormatIDKey : @(kAudioFormatMPEG4AAC)}];
  }
  if (!seen || !_videoComposition) {
    if (CGAffineTransformIsIdentity((*input).transform) && seen) (*input).transform = t.preferredTransform;
    (*input).languageCode = t.languageCode;
    (*input).extendedLanguageTag = t.extendedLanguageTag;
    (*input).preferredVolume = seen ? 1 : t.preferredVolume;
  }
  return o;
}

// ---- The work ----
- (NSError *)_apxExport {
  if (![_asset _apxWait]) return _asset->_error ?: cannot(AVErrorUnknown, @"The media could not be read.");
  if (![self.supportedFileTypes containsObject:_outputFileType]) return cannot(AVErrorOperationNotSupportedForAsset, @"The asset cannot be written to a file of this type with this preset.");
  CMTimeRange range = self._apxRange;
  if (!CMTIMERANGE_IS_VALID(range) || CMTimeCompare(range.duration, kCMTimeZero) <= 0) return cannot(AVErrorUnknown, @"There is nothing in the time range.");
  NSError *e = nil;
  AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:_asset error:&e];
  AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:_outputURL fileType:_outputFileType error:&e];
  if (!reader || !writer) return e ?: cannot(AVErrorUnknown, @"The media could not be read.");
  reader.timeRange = range;
  writer.shouldOptimizeForNetworkUse = _shouldOptimizeForNetworkUse;
  writer.metadata = [AVMetadataItem metadataItemsFromArray:_metadata ?: _asset.metadata filteredByMetadataItemFilter:_metadataItemFilter];

  // A film has one picture and one sound; only what is copied as it is keeps all its tracks.
  NSMutableArray<AVAssetTrack *> *tracks = [NSMutableArray array];
  NSArray<AVAssetTrack *> *sounds = [_asset tracksWithMediaType:AVMediaTypeAudio], *films = _preset.sound ? @[] : [_asset tracksWithMediaType:AVMediaTypeVideo];
  if (!_preset.copies || _videoComposition) films = films.count ? @[ first(_asset, AVMediaTypeVideo) ] : @[];
  [tracks addObjectsFromArray:films];
  BOOL each = _preset.copies;
  for (AVAssetTrack *t in sounds) each = each && [self _apxCopies:t];
  if (!each && sounds.count) {  // one sound of all that are to be heard
    NSArray *on = [sounds filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(AVAssetTrack *t, NSDictionary *bindings) { return t.enabled; }]];
    sounds = on.count ? on : @[ sounds.firstObject ];
    if (sounds.count > 1 && !_audioMix) _audioMix = [AVMutableAudioMix audioMix];  // none is copied
  }
  if (sounds.count) [tracks addObjectsFromArray:each ? sounds : @[ sounds.firstObject ]];
  NSMutableArray<AVAssetReaderOutput *> *outputs = [NSMutableArray array];
  NSMutableArray<AVAssetWriterInput *> *inputs = [NSMutableArray array];
  for (AVAssetTrack *t in tracks) {
    AVAssetWriterInput *input = nil;
    AVAssetReaderOutput *output = [self _apxOutput:t sounds:sounds input:&input];
    if (!output || ![reader canAddOutput:output] || ![writer canAddInput:input]) return cannot(AVErrorOperationNotSupportedForAsset, @"A track of the asset cannot be written.");
    output.alwaysCopiesSampleData = NO;
    [reader addOutput:output];
    [writer addInput:input];
    [outputs addObject:output];
    [inputs addObject:input];
  }
  if (!tracks.count) return cannot(AVErrorNoSourceTrack, @"The asset has no track to write.");
  @synchronized(self) { _reader = reader, _writer = writer; }
  if (![reader startReading]) return _cancelled ? cannot(AVErrorOperationCancelled, @"The export was cancelled.") : reader.error ?: cannot(AVErrorUnknown, @"The media could not be read.");
  if (![writer startWriting]) {
    [reader cancelReading];
    return writer.error ?: cannot(AVErrorUnknown, @"The file could not be written.");
  }
  [writer startSessionAtSourceTime:range.start];
  double begin = CMTimeGetSeconds(range.start), lasts = CMTimeGetSeconds(range.duration);
  NSUInteger n = outputs.count;
  NSMutableArray<NSNumber *> *places = [NSMutableArray array];
  for (NSUInteger i = 0; i < n; i++) [places addObject:@(-INFINITY)];
  CMTime end = CMTimeRangeGetEnd(range);
  int64_t most = 0;  // that a piece added to the file: how large a picture becomes is not known before
  for (;;) @autoreleasepool {  // always the track that is least far, so that they lie beside each other in the file
    NSUInteger next = NSNotFound;
    for (NSUInteger i = 0; i < n; i++)
      if (places[i].doubleValue < INFINITY && (next == NSNotFound || places[i].doubleValue < places[next].doubleValue)) next = i;
    if (next == NSNotFound || _cancelled) break;
    CMSampleBufferRef b = [outputs[next] copyNextSampleBuffer];
    if (!b) {
      if (reader.status == AVAssetReaderStatusFailed) break;
      places[next] = @(INFINITY);
      continue;
    }
    CMTime at = CMSampleBufferGetPresentationTimeStamp(b);
    if (_fileLengthLimit > 0 && writer._apxLength + writer._apxTables + MAX(most, (int64_t)CMSampleBufferGetTotalSampleSize(b)) + 1024 > _fileLengthLimit) {
      end = CMTimeMaximum(range.start, at);
      CFRelease(b);
      break;
    }
    int64_t before = writer._apxLength;
    BOOL fine = [inputs[next] appendSampleBuffer:b];
    CFRelease(b);
    most = MAX(most, writer._apxLength - before);
    if (!fine) break;
    places[next] = @(MAX(places[next].doubleValue, CMTimeGetSeconds(at)));
    double least = INFINITY;
    for (NSNumber *p in places) least = MIN(least, p.doubleValue);
    if (least < INFINITY) __atomic_store_n((uint32_t *)&_progress, ((union { float f; uint32_t u; }){.f = (float)MAX(_progress, MIN(0.99, (least - begin) / lasts))}).u, __ATOMIC_RELAXED);
  }
  if (_cancelled || reader.status == AVAssetReaderStatusFailed) {
    e = _cancelled ? cannot(AVErrorOperationCancelled, @"The export was cancelled.") : reader.error;
    [reader cancelReading];
    if (writer.status == AVAssetWriterStatusWriting) [writer cancelWriting];
    return e;
  }
  [reader cancelReading];
  if (writer.status != AVAssetWriterStatusWriting) return writer.error;
  [writer endSessionAtSourceTime:end];
  return [writer finishWriting] ? nil : writer.error;
}
- (void)exportAsynchronouslyWithCompletionHandler:(void (^)(void))handler {
  if (!_outputURL || !_outputFileType) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetExportSession exportAsynchronouslyWithCompletionHandler:] No output %@ was specified", _outputURL ? @"file type" : @"URL"];
  if (self.status != AVAssetExportSessionStatusUnknown) [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetExportSession exportAsynchronouslyWithCompletionHandler:] a session exports only once"];
  [self _apxTurn:AVAssetExportSessionStatusWaiting];
  [_asset _apxLoad:^{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      if (!self->_cancelled) [self _apxTurn:AVAssetExportSessionStatusExporting];
      NSError *e = self->_cancelled ? cannot(AVErrorOperationCancelled, @"The export was cancelled.") : [self _apxExport];
      @synchronized(self) { self->_reader = nil, self->_writer = nil; }
      if (!e) self->_progress = 1;
      self->_error = e;
      [self _apxTurn:!e ? AVAssetExportSessionStatusCompleted : self->_cancelled ? AVAssetExportSessionStatusCancelled : AVAssetExportSessionStatusFailed];
      if (handler) handler();
    });
  }];
}
- (void)cancelExport {
  AVAssetExportSessionStatus s = self.status;
  if (s != AVAssetExportSessionStatusWaiting && s != AVAssetExportSessionStatusExporting) return;
  _cancelled = YES;
  AVAssetReader *r;
  @synchronized(self) { r = _reader; }
  [r cancelReading];
}
@end
