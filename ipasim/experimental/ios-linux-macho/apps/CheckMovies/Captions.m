// Captions: as objects, as tracks that are written, read again and shown, and as a file of timed text.
#import "Check.h"

static CMTime at(double seconds) { return CMTimeMakeWithSeconds(seconds, 600); }
static CMTimeRange between(double from, double to) { return CMTimeRangeFromTimeToTime(at(from), at(to)); }
static AVMutableCaption *says(NSString *text, double from, double to) { return [[AVMutableCaption alloc] initWithText:text timeRange:between(from, to)]; }
static NSString *summary(NSArray<AVCaptionGroup *> *groups) {  // "0-1:a,b 1-2:" and so on
  NSMutableArray *all = [NSMutableArray array];
  for (AVCaptionGroup *g in groups)
    [all addObject:F(@"%g-%g:%@", CMTimeGetSeconds(g.timeRange.start), CMTimeGetSeconds(CMTimeRangeGetEnd(g.timeRange)), [[g.captions valueForKey:@"text"] componentsJoinedByString:@","])];
  return [[all componentsJoinedByString:@" "] stringByReplacingOccurrencesOfString:@"\n" withString:@"/"];  // a failure is one line
}
static int rgb(CGColorRef c) {
  if (!c) return -1;
  const CGFloat *v = CGColorGetComponents(c);
  return CGColorGetNumberOfComponents(c) < 4 ? (int)lround(v[0] * 255) * 0x10101 : (int)lround(v[0] * 255) << 16 | (int)lround(v[1] * 255) << 8 | (int)lround(v[2] * 255);
}

void check_captions(void) {
  AVMutableCaption *c = says(@"Good evening", 1, 3);
  NSRange r;
  [c setFontWeight:AVCaptionFontWeightBold inRange:NSMakeRange(0, 4)];
  [c setTextColor:UIColor.redColor.CGColor inRange:NSMakeRange(5, 7)];
  [c setDecoration:AVCaptionDecorationUnderline | AVCaptionDecorationOverline inRange:NSMakeRange(5, 4)];
  [c setRuby:[[AVCaptionRuby alloc] initWithText:@"gud"] inRange:NSMakeRange(0, 4)];
  INT([c fontWeightAtIndex:2 range:&r], AVCaptionFontWeightBold);
  SAME(NSStringFromRange(r), @"{0, 4}");
  INT([c fontWeightAtIndex:4 range:&r], AVCaptionFontWeightUnknown);
  SAME(NSStringFromRange(r), @"{4, 8}");
  INT(rgb([c textColorAtIndex:11 range:&r]), 0xff0000);
  SAME(NSStringFromRange(r), @"{5, 7}");
  SAME([c rubyAtIndex:0 range:NULL].text, @"gud");
  SAME(thrown(^{ [c fontWeightAtIndex:12 range:NULL]; }), NSRangeException);
  SAME(thrown(^{ [c setFontWeight:AVCaptionFontWeightBold inRange:NSMakeRange(10, 5)]; }), NSRangeException);
  c.region = AVCaptionRegion.appleITTTopRegion;
  AVCaption *fixed = [c copy];
  [c removeTextColorInRange:NSMakeRange(0, 12)];
  CHECK(![c textColorAtIndex:6 range:NULL] && [fixed textColorAtIndex:6 range:NULL]);
  CHECK(![fixed isEqual:c] && [fixed isEqual:[fixed mutableCopy]]);
  NSError *e = nil;
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:fixed requiringSecureCoding:YES error:&e];
  AVCaption *back = d ? [NSKeyedUnarchiver unarchivedObjectOfClass:AVCaption.class fromData:d error:&e] : nil;
  SAME(back.text, fixed.text);
  CHECK(CMTimeRangeEqual(back.timeRange, fixed.timeRange));
  SAME(back.region, AVCaptionRegion.appleITTTopRegion);
  INT(rgb([back textColorAtIndex:6 range:NULL]), 0xff0000);
  SAME([back rubyAtIndex:0 range:NULL].text, @"gud");

  // Those that are there at the same time are one group.
  AVCaptionGrouper *g = [AVCaptionGrouper new];
  [g addCaption:says(@"a", 0, 2)];
  [g addCaption:says(@"b", 1, 3)];
  [g addCaption:says(@"c", 4, 6)];
  SAME(summary([g flushAddedCaptionsIntoGroupsUpToTime:at(5)]), @"0-1:a 1-2:a,b 2-3:b 3-4: 4-5:c");
  [g addCaption:says(@"d", 6, 7)];
  SAME(summary([g flushAddedCaptionsIntoGroupsUpToTime:kCMTimePositiveInfinity]), @"5-6:c 6-7:d");
  INT([g flushAddedCaptionsIntoGroupsUpToTime:at(9)].count, 0);

  // What formats keep.
  AVCaptionFormatConformer *old = [[AVCaptionFormatConformer alloc] initWithConversionSettings:@{AVCaptionMediaTypeKey : AVMediaTypeClosedCaption, AVCaptionMediaSubTypeKey : @(kCMClosedCaptionFormatType_CEA608)}];
  AVCaption *less = [old conformedCaptionForCaption:fixed error:&e];
  SAME(less.text, fixed.text);
  CHECK(![less rubyAtIndex:0 range:NULL] && [less fontWeightAtIndex:0 range:NULL] == AVCaptionFontWeightUnknown);
  INT([less decorationAtIndex:5 range:NULL], AVCaptionDecorationUnderline);
  CHECK(![old conformedCaptionForCaption:says(@"This line has more than the thirty-two columns", 0, 2) error:&e]);
  CHECK(e != nil);
  CHECK(![old conformedCaptionForCaption:says(@"1\n2\n3\n4\n5", 0, 2) error:&e]);
  AVCaptionFormatConformer *web = [AVCaptionFormatConformer captionFormatConformerWithConversionSettings:@{AVCaptionMediaTypeKey : AVMediaTypeText, AVCaptionMediaSubTypeKey : @(kCMSubtitleFormatType_WebVTT)}];
  AVMutableCaption *pale = says(@"pale", 0, 1);
  [pale setTextColor:[UIColor colorWithRed:0.9 green:0.1 blue:0.8 alpha:1].CGColor inRange:NSMakeRange(0, 4)];
  INT(rgb([[web conformedCaptionForCaption:pale error:NULL] textColorAtIndex:0 range:NULL]), 0xff00ff);

  // Two characters in each frame: a caption that follows another at once comes too late.
  NSArray *fast = @[ says(@"first of them all", 1, 1.1), says(@"and the second one right behind", 1.1, 3), says(@"later", 5, 6) ];
  AVCaptionConversionValidator *v = [[AVCaptionConversionValidator alloc] initWithCaptions:fast timeRange:between(0, 10)
    conversionSettings:@{AVCaptionMediaTypeKey : AVMediaTypeClosedCaption, AVCaptionMediaSubTypeKey : @(kCMClosedCaptionFormatType_CEA608)}];
  __block BOOL ended = NO;
  [v validateCaptionConversionWithWarningHandler:^(AVCaptionConversionWarning *w) {
    if (!w) dispatch_async(dispatch_get_main_queue(), ^{ ended = YES; });
  }];
  WAIT(ended);
  INT(v.status, AVCaptionConversionValidatorStatusCompleted);
  INT(v.warnings.count, 1);
  SAME(NSStringFromRange(v.warnings.firstObject.rangeOfCaptions), @"{1, 1}");
  AVCaptionConversionTimeRangeAdjustment *a = (id)v.warnings.firstObject.adjustment;
  CHECK([a isKindOfClass:AVCaptionConversionTimeRangeAdjustment.class] && CMTimeGetSeconds(a.startTimeOffset) > 0.3 && CMTimeGetSeconds(a.startTimeOffset) < 1);
}

// Draws at a time and tells where there is something: 0 nothing, 1 only in the upper half, 2 only in the lower one, 3 in both; and whether any of it is red.
static int drawn(AVCaptionRenderer *r, double time, BOOL *red) {
  uint8_t *p = calloc(200 * 100, 4);
  CGColorSpaceRef s = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(p, 200, 100, 8, 800, s, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  [r renderInContext:c forTime:at(time)];
  int found = 0;
  *red = NO;
  for (int i = 0; i < 200 * 100; i++) {
    if (p[i * 4 + 3]) found |= i / 200 < 50 ? 1 : 2;
    if (p[i * 4] > 150 && p[i * 4 + 1] < 80) *red = YES;
  }
  CGContextRelease(c);
  CGColorSpaceRelease(s);
  free(p);
  return found;
}
void check_draws(void) {
  AVCaptionRenderer *r = [AVCaptionRenderer new];
  r.bounds = CGRectMake(0, 0, 200, 100);
  AVMutableCaption *up = says(@"UP", 1, 2), *down = says(@"DOWN", 1.5, 3);
  up.region = AVCaptionRegion.appleITTTopRegion;
  down.region = AVCaptionRegion.appleITTBottomRegion;
  [up setTextColor:UIColor.redColor.CGColor inRange:NSMakeRange(0, 2)];
  r.captions = @[ up, down ];
  BOOL red;
  INT(drawn(r, 0.5, &red), 0);
  INT(drawn(r, 1.2, &red), 1);
  CHECK(red);
  INT(drawn(r, 1.7, &red), 3);
  INT(drawn(r, 2.5, &red), 2);
  CHECK(!red);
  NSArray<AVCaptionRendererScene *> *scenes = [r captionSceneChangesInRange:between(0, 4)];
  INT(scenes.count, 5);
  CHECK(!scenes[0].hasActiveCaptions && scenes[1].hasActiveCaptions && !scenes[4].hasActiveCaptions);
  NEAR(CMTimeGetSeconds(scenes[2].timeRange.start), 1.5, 1e-6);
}

static AVAssetReaderOutputCaptionAdaptor *reads(NSURL *url, AVMediaType type, AVAssetReader **reader) {
  AVURLAsset *asset = [AVURLAsset assetWithURL:url];
  AVAssetTrack *t = [asset tracksWithMediaType:type].firstObject;
  CHECK(t != nil);
  *reader = [AVAssetReader assetReaderWithAsset:asset error:NULL];
  if (!t || !*reader) return nil;
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
  AVAssetReaderOutputCaptionAdaptor *a = [AVAssetReaderOutputCaptionAdaptor assetReaderOutputCaptionAdaptorWithAssetReaderTrackOutput:o];
  [*reader addOutput:o];
  CHECK([*reader startReading]);
  return a;
}
static NSArray<AVCaptionGroup *> *groups(AVAssetReaderOutputCaptionAdaptor *a) {
  NSMutableArray *all = [NSMutableArray array];
  for (AVCaptionGroup *g; all.count < 100 && (g = [a nextCaptionGroup]);) [all addObject:g];
  return all;
}
static NSURL *track(NSString *name, AVFileType file, AVMediaType type, FourCharCode format) {
  NSURL *url = place(name);
  NSError *e = nil;
  AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:file error:&e];
  AVAssetWriterInput *p = pictures(), *t = [AVAssetWriterInput assetWriterInputWithMediaType:type outputSettings:@{AVCaptionMediaTypeKey : type, AVCaptionMediaSubTypeKey : @(format)}];
  AVAssetWriterInputPixelBufferAdaptor *films = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:p sourcePixelBufferAttributes:nil];
  t.languageCode = @"ger";
  t.extendedLanguageTag = @"de";
  AVAssetWriterInputCaptionAdaptor *a = [AVAssetWriterInputCaptionAdaptor assetWriterInputCaptionAdaptorWithAssetWriterInput:t];
  CHECK([w canAddInput:t]);
  [w addInput:p];
  [w addInput:t];
  CHECK([w startWriting]);
  [w startSessionAtSourceTime:kCMTimeZero];
  for (int i = 0; i < 8; i++) {
    CVPixelBufferRef b = shade(i * 8);
    CHECK([films appendPixelBuffer:b withPresentationTime:at(i * 0.5)]);
    CVPixelBufferRelease(b);
  }
  AVMutableCaption *one = says(@"Gr\u00fc\u00dfe \U0001F600 <an> alle", 0.5, 2), *two = says(@"zwei\nZeilen", 1, 1.5), *three = says(@"Ende", 3, 3.5);
  [one setFontWeight:AVCaptionFontWeightBold inRange:NSMakeRange(6, 2)];
  [one setTextColor:UIColor.redColor.CGColor inRange:NSMakeRange(9, 4)];
  two.region = AVCaptionRegion.appleITTTopRegion;
  two.textAlignment = AVCaptionTextAlignmentLeft;
  CHECK([a appendCaption:one] && [a appendCaption:two]);
  CHECK(![a appendCaption:says(@"early", 0.6, 0.9)]);
  CHECK([a appendCaption:three]);
  CHECK([w finishWriting]);
  SAME(w.error, nil);
  return url;
}
void check_subtitles(void) {
  AVAssetReader *reader;
  // Whoever appends the captions may be gone when the file ends.
  NSURL *left = place(@"left.mov");
  AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:left fileType:AVFileTypeQuickTimeMovie error:NULL];
  AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeSubtitle outputSettings:@{AVCaptionMediaTypeKey : AVMediaTypeSubtitle, AVCaptionMediaSubTypeKey : @(kCMSubtitleFormatType_3GText)}];
  AVAssetWriterInput *film = pictures();
  AVAssetWriterInputPixelBufferAdaptor *put = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:film sourcePixelBufferAttributes:nil];
  [w addInput:film];
  __weak id gone, input;
  @autoreleasepool {
    AVAssetWriterInputCaptionAdaptor *brief = [AVAssetWriterInputCaptionAdaptor assetWriterInputCaptionAdaptorWithAssetWriterInput:in];
    gone = brief;
    [w addInput:in];
    [w startWriting];
    [w startSessionAtSourceTime:kCMTimeZero];
    CVPixelBufferRef b = shade(9);
    CHECK([put appendPixelBuffer:b withPresentationTime:kCMTimeZero]);
    CVPixelBufferRelease(b);
    CHECK([brief appendCaption:says(@"one", 0, 1)] && [brief appendCaption:says(@"two", 1, 2)]);
    brief = nil;
  }
  CHECK(!gone);
  @autoreleasepool {
    CHECK([w finishWriting]);
  }
  SAME(summary(groups(reads(left, AVMediaTypeSubtitle, &reader))), @"0-1:one 1-2:two");
  @autoreleasepool {
    AVAssetWriterInput *alone = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeSubtitle outputSettings:nil];
    input = alone;
    (void)[AVAssetWriterInputCaptionAdaptor assetWriterInputCaptionAdaptorWithAssetWriterInput:alone];
  }
  CHECK(!input);  // they do not hold each other

  // 3GPP timed text: all that is there at a time is one text.
  NSURL *url = track(@"plain.mov", AVFileTypeQuickTimeMovie, AVMediaTypeSubtitle, kCMSubtitleFormatType_3GText);
  NSArray<AVCaptionGroup *> *all = groups(reads(url, AVMediaTypeSubtitle, &reader));
  NSString *one = @"Gr\u00fc\u00dfe \U0001F600 <an> alle";
  SAME(summary(all), F(@"0.5-1:%@ 1-1.5:%@/zwei/Zeilen 1.5-2:%@ 2-3: 3-3.5:Ende", one, one, one));
  AVCaption *c = all.count > 1 ? all[0].captions.firstObject : nil;
  if (c) {
    NSRange r;
    INT([c fontWeightAtIndex:6 range:&r], AVCaptionFontWeightBold);  // counted by characters in the file, and the face is two halves here
    SAME(NSStringFromRange(r), @"{6, 2}");
    INT(rgb([c textColorAtIndex:9 range:&r]), 0xff0000);
    SAME(NSStringFromRange(r), @"{9, 4}");
  }
  AVURLAsset *asset = [AVURLAsset assetWithURL:url];
  AVAssetTrack *t = [asset tracksWithMediaType:AVMediaTypeSubtitle].firstObject;
  SAME(t.extendedLanguageTag, @"de");
  INT(CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)t.formatDescriptions.firstObject), kCMSubtitleFormatType_3GText);
  AVMediaSelectionGroup *legible = [asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicLegible];
  INT(legible.options.count, 1);

  // WebVTT: each has its own place, and one that goes on is one caption in all its groups.
  url = track(@"web.mp4", AVFileTypeMPEG4, AVMediaTypeText, kCMSubtitleFormatType_WebVTT);
  AVAssetReaderOutputCaptionAdaptor *a = reads(url, AVMediaTypeText, &reader);
  all = groups(a);
  SAME(summary(all), F(@"0.5-1:%@ 1-1.5:%@,zwei/Zeilen 1.5-2:%@ 2-3: 3-3.5:Ende", one, one, one));
  if (all.count == 5) {
    AVCaption *first = all[0].captions[0], *second = all[1].captions[1];
    CHECK(first == all[1].captions[0] && first == all[2].captions[0]);
    NEAR(CMTimeGetSeconds(first.timeRange.duration), 1.5, 1e-6);
    SAME([a captionsNotPresentInPreviousGroupsInCaptionGroup:all[1]], @[ second ]);
    INT([first fontWeightAtIndex:7 range:NULL], AVCaptionFontWeightBold);
    INT(rgb([first textColorAtIndex:10 range:NULL]), 0xff0000);
    INT(second.textAlignment, AVCaptionTextAlignmentLeft);
    INT(second.region.displayAlignment, AVCaptionRegionDisplayAlignmentBefore);
    NEAR(second.region.origin.y.value, AVCaptionRegion.appleITTTopRegion.origin.y.value, 0.01);
  }
  // A track that is made anew keeps what the file says.
  AVMutableComposition *m = [AVMutableComposition composition];
  asset = [AVURLAsset assetWithURL:url];
  t = [asset tracksWithMediaType:AVMediaTypeText].firstObject;
  CHECK([[m addMutableTrackWithMediaType:AVMediaTypeText preferredTrackID:0] insertTimeRange:between(1, 2) ofTrack:t atTime:kCMTimeZero error:NULL]);
}
void check_timedtext(void) {
  NSURL *url = place(@"texts.itt");
  AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeAppleiTT error:NULL];
  AVAssetWriterInput *t = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeText outputSettings:@{AVCaptionTimeCodeFrameDurationKey : [NSValue valueWithCMTime:CMTimeMake(1, 25)]}];
  t.extendedLanguageTag = @"en-GB";
  CHECK([w canAddInput:t] && ![w canAddInput:pictures()]);
  [w addInput:t];
  AVAssetWriterInputCaptionAdaptor *a = [AVAssetWriterInputCaptionAdaptor assetWriterInputCaptionAdaptorWithAssetWriterInput:t];
  CHECK([w startWriting]);
  [w startSessionAtSourceTime:at(10)];
  AVMutableCaption *c = says(@"Tea & <cake>\nat \"five\"", 11.2, 13);
  [c setFontStyle:AVCaptionFontStyleItalic inRange:NSMakeRange(0, 3)];
  c.region = AVCaptionRegion.appleITTTopRegion;
  CHECK([a appendCaption:c] && [a appendCaption:says(@"after an hour", 3671, 3672)]);
  CHECK([w finishWriting]);
  NSString *x = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL];
  CHECK([x containsString:@"begin=\"00:00:01:05\" end=\"00:00:03:00\""]);
  CHECK([x containsString:@"begin=\"01:01:01:00\" end=\"01:01:02:00\""]);
  CHECK([x containsString:@"<span tts:fontStyle=\"italic\">Tea</span> &amp; &lt;cake&gt;<br/>at &quot;five&quot;</p>"]);
  CHECK([x containsString:@"xml:lang=\"en-GB\""] && [x containsString:@"ttp:frameRate=\"25\""]);
  // Bold on the first half of a face means the whole of it.
  url = place(@"face.itt");
  w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeAppleiTT error:NULL];
  t = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeText outputSettings:nil];
  [w addInput:t];
  a = [AVAssetWriterInputCaptionAdaptor assetWriterInputCaptionAdaptorWithAssetWriterInput:t];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  c = says(@"\U0001F600!", 0, 1);
  [c setFontWeight:AVCaptionFontWeightBold inRange:NSMakeRange(0, 1)];
  CHECK([a appendCaption:c] && [w finishWriting]);
  SAME(w.error, nil);
  CHECK([[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL] containsString:@">\U0001F600</span>!"]);
  @autoreleasepool {
    NSXMLParser *p = [[NSXMLParser alloc] initWithData:[x dataUsingEncoding:NSUTF8StringEncoding]];
    CHECK([p parse]);
  }
}
