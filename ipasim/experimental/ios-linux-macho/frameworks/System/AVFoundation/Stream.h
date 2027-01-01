// HTTP Live Streaming (RFC 8216): a playlist with its segments, their pictures and their sound. A phone goes from one variant to another as the network
// allows; here the first one that can be read is played to its end, or the first one within the limits that an app has set.
#ifndef APX_STREAM_H
#define APX_STREAM_H
#import "Film.h"
#include "Playlist.h"
#import "MediaSource.h"

@interface ApxStreamSegment : NSObject {
 @package
  int64_t _number, _turn;  // _turn: times go on only among those of one number
  double _start, _seconds;  // in the film
  double _date;             // when it begins, in seconds since 1970; NAN: nobody says it
  NSURL *_url, *_map, *_key, *_mapKey;  // _map: what comes before it, or nil; the keys are nil for what is not locked
  int64_t _at, _length, _mapAt, _mapLength;
  NSData *_iv, *_mapIV;
  BOOL _missing;
}
@end

// EXT-X-DATERANGE: all tags of one ID.
@interface ApxStreamDates : NSObject {
 @package
  NSString *_id, *_label;  // _label: its class, or nil
  double _from, _until, _planned;  // seconds since 1970, _until NAN: not known; _planned: seconds, NAN
  BOOL _onNext;            // it ends with the next one of its class
  NSMutableDictionary<NSString *, id> *_says;  // every attribute: NSString, NSNumber or NSData
}
@end
// A tag of timed metadata.
@interface ApxStreamNote : NSObject {
 @package
  double _place;  // in the film
  double _length;  // seconds, NAN: until the next one
  NSData *_tag;   // ID3
}
@end
@class ApxStream;
// EXT-X-MEDIA: another sound, or a text, for the same time.
@interface ApxRendition : NSObject {
 @package
  uint32_t _kind;  // 'soun', 'sbtl', 'clcp'
  NSString *_group, *_name, *_language;
  NSArray<NSString *> *_characteristics;
  BOOL _preferred, _automatic, _forced;
  ApxStream *_stream;  // of its own; nil: it is in the variant, or cannot be read
}
@end

static const int64_t ApxStreamMostKey = 4096, ApxStreamMostMap = 16 << 20, ApxStreamMostSegment = 512 << 20;
static const int64_t ApxStreamMostText = 64 << 20;  // bytes: what is longer is no playlist
@interface ApxStream : NSObject {
 @package
  NSURL *_url;      // of the playlist with the segments
  double _target;
  double _peak, _average;  // bits a second, negative: unknown
  NSArray<AVAssetVariant *> *_variants;
  BOOL _locked;     // by keys that only an app or FairPlay has
  NSString *_lockedBy;  // the URI of such a key
  CGSize _size;     // of the variant's pictures, as the playlist has it; zero: it does not say it
  void (^_hears)(ApxRequest *r);  // of every request, for it and its renditions. Set before `open`
  double _zero;     // what the clock of its segments shows where the film begins; NAN: not known so far
}
- (instancetype)initWithURL:(NSURL *)url source:(ApxMediaSource *(^)(NSURL *))source;  // of the first playlist; source: where the bytes of a place come from
- (NSError *)open:(NSData *)playlist;    // nil: fine
- (BOOL)within:(double)peak size:(CGSize)size;  // the variant to play from now on: 0 is no limit. After `open` it waits for the other playlist; YES: it is another one
- (NSArray<ApxRendition *> *)renditionsOf:(uint32_t)kind;  // that go with the variant
- (BOOL)ready;                           // of a rendition: opens it when that was not done. NO: it cannot be read
- (void)renew;                           // of a rendition: `refresh`, when it is time for it
- (BOOL)refresh;                         // looks whether there are more segments; NO: it could not be read
- (BOOL)ended;                           // no more will come
- (double)from;                          // the times that there are segments for
- (double)until;
- (double)begin;                         // where to play from when nobody says it
- (double)live;                          // the place nearest to the end from which what still grows can be played
- (ApxStreamSegment *)segmentAt:(double)seconds;  // the nearest one; nil: there are none
- (ApxStreamSegment *)behind:(int64_t)number;     // the next one that is not left out; nil: there is none so far
- (ApxStreamSegment *)before:(int64_t)number;
- (NSArray<ApxStreamDates *> *)dates;             // the date ranges, in the order of the playlist
- (double)dateAt:(double)seconds;                 // of a place in the film, since 1970; NAN: the stream has no dates
- (double)placeOf:(double)date;                   // NAN: nothing that is there now is of that time
- (int)requests:(int64_t *)bytes;
- (void)cancel;                          // what `open` and `refresh` wait for
// For a download, which has a stream of its own. `ready` opens it.
- (const ApxPlaylist *)master;           // NULL: it has no variants
- (int)variant;
- (AVAssetVariant *)present;             // the one that is played, or nil. Any thread
- (BOOL)plays:(int)variant;              // as far as the variant's codecs say it
- (NSError *)takeVariant:(int)i afresh:(BOOL)afresh;
- (NSArray<ApxRendition *> *)renditions; // of all variants
- (NSArray<ApxStreamSegment *> *)segments;
@end

// A segment with its pictures.
@interface ApxStreamPart : NSObject {
 @package
  ApxStreamSegment *_segment;
  NSArray<AVAssetTrack *> *_tracks;
  AVAssetTrack *_picture;  // of _tracks, or nil
  struct ApxStreamUnit { double shown, length; size_t at, size; int key; } *_units;  // `shown` by the stream's own clock, in seconds
  uint32_t _count;
  double _first, _last;    // the earliest of them, and the end of the latest
  double _moved, _end;     // from that clock to the film's, and where its last picture ends there; ApxStreamFilm's
  double _wraps;           // after so many seconds its clock begins anew; 0: never
  NSData *_bytes;
  BOOL _startCodes;        // and the decoder's config is in the stream
  ApxSamples *_sound;      // the packets of the first sound, or NULL; they lie in _soundBytes
  NSData *_soundBytes;
  AVAssetTrack *_soundTrack;  // of _tracks
  NSArray<ApxStreamNote *> *_notes;  // or nil
  double _soundFirst;      // when the first packet is heard, by the stream's clock; NAN: it does not say it
}
@end
@interface ApxStreamLoader : NSObject
- (instancetype)initWithStream:(ApxStream *)stream asset:(AVAsset *)asset;
- (ApxStreamPart *)part:(ApxStreamSegment *)segment error:(NSError **)error;  // waits for it
- (void)asks:(uint32_t)kind for:(ApxStreamSegment *)segment;  // what `bytesOf` reads next: ApxRequest's _kind
- (NSData *)raw:(ApxStreamSegment *)segment error:(NSError **)error;  // its bytes, in the open. Only for who asks nothing else of it
- (NSData *)bytesOf:(NSURL *)url at:(int64_t)at length:(int64_t)n most:(int64_t)most error:(NSError **)error;  // as they are; length 0: to the end. The same
- (void)ahead:(ApxStreamSegment *)segment;  // it will be wanted soon
- (void)cancel;
@end
// The sound of a stream from a time of the film on, as --audio on sends it out: stereo S16 at 48 kHz. It loads segments of its own.
@interface ApxStreamSound : NSObject
- (instancetype)initWithStream:(ApxStream *)stream asset:(AVAsset *)asset from:(double)from until:(double)until speed:(double)speed;
- (UInt32)give:(int16_t *)out most:(UInt32)most failed:(BOOL *)failed;  // waits for segments; 0: the end. One thread at a time
- (void)cancel;                                                          // any thread
@end
@interface ApxStreamFilm : NSObject <ApxPictures>
- (instancetype)initWithStream:(ApxStream *)stream asset:(AVAsset *)asset track:(AVAssetTrack *)track;  // as ApxFilm's
@end
#endif
