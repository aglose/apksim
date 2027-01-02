// A film or a sound that is written: a QuickTime or MPEG-4 file (ISO/IEC 14496-12, and Apple's QuickTime File Format), as MediaFile.c reads them, and
// the pictures for it from the encoder that is there.
#ifndef APX_MOVIEFILE_H
#define APX_MOVIEFILE_H
#import "Film.h"
#include "H264Encoder.h"

// ---- Pictures, one after the other, to H.264 ----
@interface ApxFilmEncoder : NSObject {
 @package
  int _width, _height;
}
- (instancetype)initWithWidth:(int)width height:(int)height rate:(double)rate bits:(double)bits keys:(int)keys;  // zero: what looks fine; nil: too large
// mode: one of AVVideoScalingMode, for a picture that is not as large; nil: Resize. NULL: it is of a format that nothing here reads.
- (NSData *)encode:(CVPixelBufferRef)picture mode:(NSString *)mode key:(BOOL)key isKey:(BOOL *)isKey;
- (CMFormatDescriptionRef)format;  // borrowed
@end

// ---- The file ----
typedef struct { int64_t lasts, from; } ApxEdit;  // in the film's timescale, and where in the samples it begins in the track's; -1: nothing is there
@interface ApxMovieTrack : NSObject {
 @package
  // Set before the first sample.
  uint32_t _kind;  // 'vide', 'soun', 'meta', or 'sbtl' or 'text' for captions
  uint32_t _number;  // in the file, once that is written
  // What a film that is only described says beside that.
  uint32_t _id;            // 0: its place in the file
  int _layer;
  double _aperture[6];     // as ApxMediaTrack's
  NSString *_elsewhere;    // the samples are in the file of this URL
  NSData *_entry;          // the sample description to be written as it is
  NSMutableData *_edits;   // ApxEdit, for its parts of the film; nil: one part
  NSArray<NSArray *> *_beside;  // [an ApxMovieTrack, the four letters that say what it is for this one] each
  CMTimeScale _scale;  // 0: that of the first sample, or a multiple
  CGAffineTransform _turn;
  CGSize _size;  // zero: that of the pictures
  float _volume;
  BOOL _enabled;
  int _group;
  NSString *_language, *_tag;
  NSArray<AVMetadataItem *> *_metadata;
  // What came so far.
  CMFormatDescriptionRef _format;
  uint32_t _count;
  CMTime _first, _end;  // the earliest sample, and the end of the one that is the latest
  BOOL _ended;  // nothing more comes
}
- (void)first:(CMTime *)decoded shown:(CMTime *)shown of:(CMSampleBufferRef)last;  // of the samples that came last, counted from the first one of all
- (CMTimeRange)media:(BOOL)shown;  // of all, the same way: when they are shown, or decoded
@end
@interface ApxMovieFile : NSObject {
 @package
  // A file in fragments, as players can read it while it grows: set before the first sample. A new one begins with a picture that needs no other, as soon as
  // `_next` is there and all tracks have come so far; its samples are kept until then.
  BOOL _pieced;
  CMTime _next, _every;  // not numeric: only when it is asked for
  CMTime _start;         // of the session, which is where a film begins
  uint32_t _number;      // of the next one
  NSArray<ApxMovieTrack *> *_expected;
  NSArray<AVMetadataItem *> *_metadata;  // these are written before the first fragment
  CMTimeScale _scale;
  double _rate, _loud;  // of a film that is only described: how it is to be played
  CGAffineTransform _turn;
}
// The pieces go to `give` and to no file, and keep the times that the samples have. The first one is the description, without reports.
- (instancetype)initWithProfile:(NSString *)profile give:(void (^)(NSData *piece, NSArray<AVAssetSegmentTrackReport *> *reports))give;
- (NSError *)cut;      // here
- (NSError *)cutIfDue;  // where a piece is complete
- (BOOL)wantsKeyAt:(CMTime)time;  // a piece could begin there
// error: it cannot be made; there is a file already.
- (instancetype)initWithURL:(NSURL *)url type:(AVFileType)type error:(NSError **)error;
- (NSError *)add:(ApxMovieTrack *)track sample:(CMSampleBufferRef)buffer;  // with one sample or several, in the order of decoding, in the format of the file
- (NSError *)closeFrom:(CMTime)start to:(CMTime)end scale:(CMTimeScale)scale metadata:(NSArray<AVMetadataItem *> *)items first:(BOOL)first;  // first: its description comes before the samples
- (int64_t)length;  // bytes so far
- (int64_t)tables:(NSArray<AVMetadataItem *> *)items;  // about how many the description would add now
- (void)drop;  // and the file is gone
// ---- Descriptions of samples that are in other files, or that go to the place in a file that is given ----
- (instancetype)initOfType:(AVFileType)type;  // there is no file
- (NSError *)add:(ApxMovieTrack *)track sample:(CMSampleBufferRef)buffer to:(int)file at:(uint64_t)place;
// All samples of what is put together, and its parts as an edit list. places: where each is; NULL: where it is now.
- (NSError *)refer:(ApxMovieTrack *)track to:(ApxComposedSamples *)samples places:(const int64_t *)places scale:(CMTimeScale)scale;
- (NSMutableData *)description:(NSArray<AVMetadataItem *> *)items scale:(CMTimeScale)scale;  // the box 'moov'
- (NSMutableData *)beginning;  // the box 'ftyp'
@end
@interface AVAssetSegmentReportSampleInformation ()
- (instancetype)_initApxAt:(CMTime)time offset:(NSInteger)offset length:(NSInteger)length key:(BOOL)key __attribute__((objc_method_family(init)));
@end
@interface AVAssetSegmentTrackReport ()
- (instancetype)_initApx:(CMPersistentTrackID)number type:(AVMediaType)type from:(CMTime)from lasts:(CMTime)lasts first:(AVAssetSegmentReportSampleInformation *)first __attribute__((objc_method_family(init)));
@end
NSArray<NSArray *> *ApxMetadataForFile(NSArray<AVMetadataItem *> *items, BOOL movie);  // [name of the key, its bytes, its type] each: AVMetadata.m
CMSampleBufferRef ApxSampleOf(const void *bytes, size_t length, CMFormatDescriptionRef format, CMItemCount count, CMSampleTimingInfo time, size_t each) CF_RETURNS_RETAINED;
#endif
