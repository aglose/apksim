#import "SoundReader.h"
#import "AudioFile_Private.h"

BOOL ApxSoundCanDecode(const ApxMediaTrack *t) {
  if (ApxAudioFormatOf(t) == kAudioFormatLinearPCM) return YES;
  const ApxMediaDecoder *table = apx_media_decoder();
  if (!table) return NO;
  if (table->can(ApxDecoderCodec(t))) return YES;
  apx_gap([NSString stringWithFormat:@"AVFoundation: sound of the kind '%@' (the plugin \"video\" was built without: AUDIO_DECODERS)", ApxMediaCode(t->codec)].UTF8String);
  return NO;
}
@implementation ApxSoundReader {
  ApxTrackSamples *_file;
  const ApxMediaDecoder *_table;
  ApxDecoder *_decoder;
  AudioStreamBasicDescription _pcm;  // of what needs no decoder
  uint32_t _next, _end;
  BOOL _drained;
}
- (instancetype)initWithSamples:(ApxTrackSamples *)file from:(double)start {
  if ([file isKindOfClass:ApxComposedSamples.class] && self.class == ApxSoundReader.class) return (id)[[ApxComposedSound alloc] initWithSamples:file from:start];
  if (!(self = [super init])) return nil;
  _file = file;
  const ApxMediaTrack *t = file->_t;
  uint32_t rank = [file rankAt:start];
  _end = file->_samples->count;
  if (ApxAudioFormatOf(t) == kAudioFormatLinearPCM) {
    UInt32 bytes = (UInt32)(t->bits + 7) / 8, channels = (UInt32)MAX(0, t->channels);
    _pcm = (AudioStreamBasicDescription){.mSampleRate = t->rate, .mFormatID = kAudioFormatLinearPCM, .mBytesPerPacket = bytes * channels, .mFramesPerPacket = 1,
                                         .mBytesPerFrame = bytes * channels, .mChannelsPerFrame = channels, .mBitsPerChannel = bytes * 8};
    if (t->isFloat) _pcm.mFormatFlags |= kAudioFormatFlagIsFloat;
    else if (bytes > 1 || t->codec != 'raw ') _pcm.mFormatFlags |= kAudioFormatFlagIsSignedInteger;
    if (t->bigEndian) _pcm.mFormatFlags |= kAudioFormatFlagIsBigEndian;
    _next = rank;
    return self;
  }
  _next = rank > 2 ? rank - 2 : 0;  // a packet needs the one before it; two for MP3, whose bytes may lie further back
  uint32_t codec = ApxDecoderCodec(t);
  if (!ApxSoundCanDecode(t)) {
    _error = ApxNoDecoder();
    return self;
  }
  _table = apx_media_decoder();
  NSData *atom = file->_track._apxConfig;
  ApxDecoderSetup s = {.codec = codec, .rate = (int)MIN(t->rate, 1e6), .channels = t->channels};
  if (codec == 'mp4a' && atom) s.config = ApxMediaDecoderConfig(atom.bytes, atom.length, &s.configSize);
  _decoder = _table->open(&s);
  if (!_decoder) _error = ApxUndecodable();
  return self;
}
- (void)dealloc {
  if (_decoder) _table->close(_decoder);
}
- (NSData *)next {
  const ApxMediaTrack *t = _file->_t;
  if (_error) return nil;
  if (!_decoder) {
    if (!ApxPCMKnown(&_pcm)) {
      _error = ApxUndecodable();
      return nil;
    }
    if (_next >= _end) return nil;
    NSData *d = [_file bytesOf:_next];
    if (!d) {
      _error = _file->_error;
      return nil;
    }
    NSUInteger bytes = ApxPCMBytes(&_pcm), n = d.length / _pcm.mBytesPerFrame * _pcm.mChannelsPerFrame;
    NSMutableData *out = [NSMutableData dataWithLength:n * sizeof(float)];
    float *to = out.mutableBytes;
    for (NSUInteger i = 0; i < n; i++) to[i] = (float)ApxPCMLoad((const uint8_t *)d.bytes + i * bytes, &_pcm);
    _rate = t->rate;
    _channels = t->channels;
    _time = CMTimeGetSeconds([_file timeOf:_next++]);
    return out;
  }
  for (;;) {
    ApxSound s;
    if (_table->sound(_decoder, &s)) {
      _rate = s.rate;
      _channels = s.channels;
      _time = CMTimeGetSeconds([_file timeOf:(uint32_t)s.tag]);
      return [NSData dataWithBytes:s.samples length:(size_t)s.frames * (size_t)s.channels * sizeof(float)];
    }
    if (_drained) return nil;
    if (_next >= _end) {
      _drained = YES;
      _table->send(_decoder, NULL, 0, 0, 0);
      continue;
    }
    NSData *d = [_file bytesOf:_next];
    if (!d) {
      _error = _file->_error;
      return nil;
    }
    if (d.length) _table->send(_decoder, d.bytes, d.length, _next, 0);  // a damaged one is left out
    _next++;
  }
}
@end

// ---- One line ----
@implementation ApxSoundLine {
  ApxTrackSamples *_file;
  ApxSoundReader *_reader;
  AudioStreamBasicDescription _format;
  double _start, _end;
  NSData *_waits;     // a packet behind a hole
  int64_t _skip;      // so many of its frames are not wanted
  int64_t _silence;   // frames before it
  double _next;       // where the next packet is to begin, in seconds
  BOOL _ended;
}
- (instancetype)initWithSamples:(ApxTrackSamples *)file from:(double)start until:(double)end format:(const AudioStreamBasicDescription *)a {
  if ((self = [super init])) {
    _file = file;
    _reader = [[ApxSoundReader alloc] initWithSamples:file from:start];
    _format = *a;
    _start = start;
    _next = -1;
    _end = end;
    _error = _reader->_error;
  }
  return self;
}
- (void)dealloc { ApxMixEnd(&_mix); }
- (void)put:(const float *)from frames:(int64_t)n {  // NULL: silence
  int channels = _reader->_channels;
  if (!_mix.in || _mix.in != channels || _mix.from != _reader->_rate) {  // that it changes on the way is rare: the few frames that the filter still holds are lost
    ApxMixEnd(&_mix);
    if (!ApxMixBegin(&_mix, channels, _reader->_rate, (int)_format.mChannelsPerFrame, _format.mSampleRate, 16, APX_MIX_NORMAL)) {
      _error = ApxUndecodable();
      return;
    }
    _mix.mean = _mean && channels != (int)_format.mChannelsPerFrame && channels > 1;
  }
  double *to = ApxMixRoom(&_mix, n);
  if (!to) {
    _error = ApxMediaError(AVErrorOutOfMemory, @"Cannot Decode", @"There is not enough memory.");
    return;
  }
  for (int64_t i = 0; i < n * channels; i++) to[i] = from ? from[i] : 0;
  ApxMixAdd(&_mix, n);
}
- (void)more {
  if (_silence > 0) {
    int64_t n = MIN(_silence, 1 << 14);
    [self put:NULL frames:n];
    _silence -= n;
    return;
  }
  if (_waits) {
    int channels = _reader->_channels;
    int64_t n = (int64_t)(_waits.length / sizeof(float)) / channels - _skip;
    if (n > 0) [self put:(const float *)_waits.bytes + _skip * channels frames:n];
    _waits = nil;
    return;
  }
  NSData *d = [_reader next];
  if (!d) {
    _error = _reader->_error;
    _mix.ended = _ended = YES;
    return;
  }
  double rate = _reader->_rate, begins = _reader->_time;
  int channels = _reader->_channels;
  if (channels < 1 || channels > APX_MOST_CHANNELS || !(rate >= 1 && rate <= 1e7)) return;
  int64_t frames = (int64_t)(d.length / sizeof(float)) / channels;
  // Times that are only rounded are no hole. The first packet lies where the file says.
  BOOL first = _next < 0;
  double wanted = first ? _start : _next, off = (begins - wanted) * rate;
  if (!first && fabs(begins - wanted) < MAX(0.002, MIN(0.02, (double)frames / rate / 2))) off = 0;
  off = MAX(-1e15, MIN(1e15, rint(off)));
  _skip = off < 0 ? MIN(frames, (int64_t)-off) : 0;
  int64_t left = isfinite(_end) ? llround((_end - wanted) * rate) : INT64_MAX;  // from where the line is now
  if (_skip >= frames) return;
  _silence = MIN(left, off > 0 ? (int64_t)off : 0);
  left -= _silence;
  int64_t n = MIN(frames - _skip, left);
  if (n <= 0) {
    _ended = !_silence;  // what is behind the end is not wanted
    if (_ended) _mix.ended = YES;
    else _next = _end;
    return;
  }
  _waits = n + _skip < frames ? [d subdataWithRange:NSMakeRange(0, (NSUInteger)((n + _skip) * channels) * sizeof(float))] : d;
  _next = wanted + (double)(_silence + n) / rate;
}
- (UInt32)give:(UInt32)most to:(AudioBufferList *)list at:(UInt32)frame {
  UInt32 n = 0;
  while (n < most) @autoreleasepool {
    if (_mix.in) n += ApxMixGive(&_mix, &_format, list, frame + n, most - n);
    if (n == most || _ended || _error) break;
    [self more];
    if (_ended && _mix.in) n += ApxMixGive(&_mix, &_format, list, frame + n, most - n);
  }
  return n;
}
@end
