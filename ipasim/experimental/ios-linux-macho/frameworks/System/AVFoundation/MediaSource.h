// Where the bytes of a film come from. Used by one thread at a time, which it holds up until they are there; `cancel` is for any thread.
#ifndef APX_MEDIASOURCE_H
#define APX_MEDIASOURCE_H
#import <AVFoundation/AVFoundation.h>

// One request that a server or the app has answered, or not.
@interface ApxRequest : NSObject {
 @package
  // What whoever asks says of it.
  uint32_t _kind;    // 'mast', 'list', 'segm', 'mapp', 'keyy'; 0: the asset's own URL, a film or the first playlist
  uint32_t _media;   // 'vide', 'soun', 'sbtl'; 0: more than one, or not known
  NSURL *_index;     // the playlist that names it
  double _seconds, _rate;  // of a segment: how long it is; bits a second of its variant, negative: not known
  BOOL _grows;       // the stream has no end so far
  // What came of it.
  NSURL *_url;
  int64_t _at, _length, _bytes;  // _length 0: all of it
  NSDate *_begun, *_answered, *_over;
  double _from, _took;  // seconds of uptime, as the dates may stand still or be set
  int _status;
  NSError *_error;
  NSDictionary *_headers;
  NSURLSessionTaskMetrics *_metrics;
}
- (ApxRequest *)again;  // with the first part
@end
@interface ApxMediaSource : NSObject {
 @package
  NSURL *_url, *_final;  // _final: where a server has sent us, or nil
  int64_t _length;
  int64_t _most;    // set before `open`: what is longer is refused, whatever a server says of it; 0: all that comes
  NSString *_type;  // the MIME type that a server gave, or nil
  NSError *_error;  // of the read that failed
  BOOL _cancelled;
  BOOL _live;       // a sound without an end; there is nothing to read
  int _requests, _status;  // for the logs of an item
  int64_t _transferred;
  ApxRequest *_about;             // set before `open`, or before what is read next: what the requests are for
  void (^_hears)(ApxRequest *r);  // the same: hears of each when it is over, on the thread that reads
}
- (BOOL)open;  // finds out the length; NO: see _error
- (int64_t)readAt:(int64_t)at into:(void *)to length:(size_t)n;  // as ApxMediaRead
- (NSData *)whole;  // nil: see _error
- (void)cancel;
- (void)close;  // no more reads; what was read is given back
@end
ApxMediaSource *ApxMediaSourceOf(NSURL *url, NSDictionary *options, AVAssetResourceLoader *loader);  // the options of an AVURLAsset, which may have a loader
BOOL ApxMediaAsksLoader(NSURL *url, AVAssetResourceLoader *loader);  // whether the app itself delivers it
NSError *ApxMediaMissing(NSURL *url);  // as for a file that is not there and for a server's 404
#endif
