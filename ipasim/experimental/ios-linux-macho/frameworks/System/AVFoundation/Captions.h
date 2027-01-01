// Between Captions.m and CaptionTrack.m.
#ifndef APX_CAPTIONS_H
#define APX_CAPTIONS_H
#import "Subtitles.h"
@interface AVCaption () {
 @package
  NSMutableAttributedString *_rich;  // with the attributes below
  CMTimeRange _range;
  AVCaptionRegion *_region;
  AVCaptionTextAlignment _align;
  AVCaptionAnimation _animation;
  NSArray<NSString *> *_skipped;  // of one that was read: what of its source is not in it
}
- (BOOL)_apxSays:(AVCaption *)other;  // the same, whenever
@end
extern NSString *const ApxCaptionWeight, *const ApxCaptionStyle, *const ApxCaptionDecoration, *const ApxCaptionColor, *const ApxCaptionBack, *const ApxCaptionRuby, *const ApxCaptionCombine;
uint32_t ApxCaptionFormat(NSDictionary *settings);  // 'tx3g', 'wvtt', 'c608', ... that they name, or 0
double ApxCaptionFrame(NSDictionary *settings);     // seconds
BOOL ApxCaptionColour(CGColorRef c, uint8_t to[4]);  // red, green, blue, alpha
NSString *ApxTTML(NSArray<AVCaption *> *captions, NSDictionary *settings, NSString *language);
ApxCue *ApxCueOfCaption(AVCaption *c);
AVCaption *ApxCaptionOfCue(ApxCue *c, CMTimeRange range);
@interface AVAssetWriterInput (ApxCaptions)
@property (nonatomic, copy) void (^_apxAtEnd)(AVAssetWriterInput *input);  // before it is marked as finished: what an adaptor holds back
- (BOOL)_apxMay:(SEL)what;           // it takes samples; raises where that would be a mistake
- (BOOL)_apxText;                    // the file is one of timed text
- (BOOL)_apxCaption:(AVCaption *)c;  // for that
- (NSArray<AVCaption *> *)_apxTexts;
@end
NSData *ApxTextEntry(uint32_t codec);  // the description of a track's samples; nil: of none that can be written
NSString *ApxVTTOfCaption(AVCaption *c, NSString **settings);  // the text of a cue, with its marks
#endif
