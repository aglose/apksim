// The texts of a film: a track of its file (3GPP timed text, or WebVTT in MPEG-4), or WebVTT files that a stream names.
#ifndef APX_SUBTITLES_H
#define APX_SUBTITLES_H
#import "Stream.h"

@interface ApxCue : NSObject {
 @package
  double _from, _until;  // seconds of the film
  NSString *_text;
  NSArray *_styles;      // @[range, @(APX_CUE_... flags), a colour or NSNull]
  double _line;          // where its first line lies, of the film's height; NAN: at the bottom
  double _lines;         // or in lines, negative ones from the bottom; NAN: not said
  NSTextAlignment _align;
  BOOL _above;           // `_line` is where its last line ends
  NSString *_how;        // its settings, as they were written
  NSArray<NSString *> *_skipped;  // marks and settings that are not in the above; nil: none
}
@end
enum { APX_CUE_BOLD = 1, APX_CUE_ITALIC = 2, APX_CUE_UNDERLINE = 4 };

NSArray<ApxCue *> *ApxCuesOfVTT(NSString *text, double *local, double *clock);  // local, clock: of X-TIMESTAMP-MAP in seconds, or unchanged. nil: it is none

ApxCue *ApxCueWith(NSString *marked, NSString *settings);            // without times
NSArray<ApxCue *> *ApxCuesOfSample(uint32_t codec, NSData *sample);  // the same

@interface ApxTexts : NSObject
- (instancetype)initWithAsset:(AVAsset *)asset track:(AVAssetTrack *)track changed:(dispatch_block_t)changed;  // which runs on a thread of its own
- (instancetype)initWithRendition:(ApxStream *)texts of:(ApxStream *)film asset:(AVAsset *)asset changed:(dispatch_block_t)changed;
- (NSArray<ApxCue *> *)cuesAt:(double)seconds;  // never waits. The same object as long as they are the same; nil: there are none, or not yet
- (BOOL)works;                                  // what `cuesAt` was asked for last is on its way
- (void)stop;
@end
// Draws them into a film that is shown in `film`, of which `part` can be seen. The present graphics context is UIKit's.
void ApxCuesDraw(NSArray<ApxCue *> *cues, CGRect film, CGRect part, double alpha);
#endif
