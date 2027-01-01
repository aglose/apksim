// Between Movies.m, which edits films, and Fragments.m, which looks at files that grow.
#ifndef APX_MOVIES_H
#define APX_MOVIES_H
#import "AudioFile_Private.h"
#import "MovieFile.h"

// The first `limit` bytes of a file, some of which are read as others, with more behind them.
@interface ApxHeadedSource : ApxMediaSource
- (instancetype)initWithSource:(ApxMediaSource *)file limit:(int64_t)limit over:(NSArray<NSArray *> *)over tail:(NSData *)tail;  // over: [where, NSData] each, in order; no source: only `tail`
@end
// A film as its file is when this is made: a header that is written into the file later changes nothing here.
@interface ApxMovieAsset : AVURLAsset
- (instancetype)initWithFile:(NSURL *)url limit:(int64_t)limit header:(NSData *)moov;  // for the samples in the file, which need not have a header
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options;
@end
AVAsset *ApxSteady(AVAsset *asset);  // the same film as such an asset, when it is one of a file; else what was given
ApxMovieTrack *ApxMovieTrackLike(AVAssetTrack *track, ApxComposedSamples *samples, BOOL movie);  // what a header says of it; movie: in a QuickTime file

@interface AVMediaDataStorage ()
- (NSError *)_apxWrite:(NSError * (^)(int file, int64_t *place))block;  // which writes from `place` on, the end of the file, and moves it on
@end
@interface AVMovie () {
 @package
  NSURL *_URL;
  NSData *_data;
  AVURLAsset *_home;  // the file, or the bytes
}
- (AVURLAsset *)_apxHomeAt:(NSURL *)url options:(NSDictionary *)options;
- (Class)_apxKind;
- (void)_apxLike:(AVAsset *)home;
- (void)_apxSaved;  // its header was written
@end
@interface AVMovieTrack () {
 @package
  AVAsset *_home;
}
- (AVAssetTrack *)_apxOrigin;
- (void)_apxRanges:(CMTimeRange *)shown decoded:(CMTimeRange *)decoded;
@end
@interface AVMutableMovie ()
- (instancetype)_initApxLike:(AVMovie *)other error:(NSError **)error __attribute__((objc_method_family(init)));
@end
@interface AVMutableMovieTrack ()
- (instancetype)_initApxLine:(AVMutableCompositionTrack *)line in:(AVMutableMovie *)movie like:(AVAssetTrack *)other __attribute__((objc_method_family(init)));
- (AVMutableCompositionTrack *)_apxLine;
- (void)_apxOrigin:(AVAssetTrack *)track;
- (void)_apxFollow;
@end
#endif
