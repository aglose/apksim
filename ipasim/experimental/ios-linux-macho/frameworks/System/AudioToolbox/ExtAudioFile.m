// ExtAudioFile: a sound file as PCM in the app's format. Reading goes through AVFoundation's tracks, so it knows the same files; written are
// WAVE, AIFF, AIFC and CAF, by the formats' public descriptions.
#import <AudioToolbox/AudioToolbox.h>
#import "SoundReader.h"
#import "AudioFile_Private.h"
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

typedef AudioStreamBasicDescription Format;
@interface ApxExtFile : NSObject {
 @package
  Format _file, _client;
  BOOL _set, _writes;  // the client's format was set
  UInt32 _manufacturer, _buffer;
  // Reading
  AVURLAsset *_asset;
  AVAssetTrack *_track;
  ApxTrackSamples *_samples;
  ApxSoundLine *_line;
  int64_t _length;     // frames of the file, as all that follows
  int64_t _begins;     // where _line does
  uint64_t _given;     // frames of the client's since then
  // Writing
  int _fd;
  AudioFileTypeID _type;
  uint64_t _head;      // the header's bytes
  uint64_t _written;   // of sound
  uint64_t _place;     // where the next bytes of it go: _written, but behind a seek
  ApxMix _mix;
  OSStatus _failed;
}
@end
@implementation ApxExtFile
- (void)dealloc {
  ApxMixEnd(&_mix);
  if (_writes && _fd >= 0) close(_fd);
}
@end
static ApxExtFile *file(ExtAudioFileRef f) { return (__bridge ApxExtFile *)f; }

static OSStatus codeOf(NSError *e) {
  if (e.code == AVErrorDecoderNotFound || e.code == AVErrorDecodeFailed) return kAudioFileUnsupportedDataFormatError;
  if (e.code == AVErrorOutOfMemory) return kAudio_MemFullError;
  return kAudioFileUnspecifiedError;
}

static OSStatus flush(ApxExtFile *f);

// ---- Reading ----
OSStatus ExtAudioFileOpenURL(CFURLRef where, ExtAudioFileRef *out) {
  if (!where || !out) return kAudio_ParamError;
  *out = NULL;
  NSURL *url = (__bridge NSURL *)where;
  if (!url.isFileURL) return kAudio_ParamError;
  BOOL folder;
  if (![NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&folder] || folder) return kAudio_FileNotFoundError;
  ApxExtFile *f = [ApxExtFile new];
  f->_fd = -1;
  f->_asset = [AVURLAsset URLAssetWithURL:url options:nil];
  f->_track = [f->_asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
  if (!f->_track) return kAudioFileUnsupportedFileTypeError;
  if (f->_track._apxMedia->encrypted) return kAudioFileUnsupportedDataFormatError;
  const ApxMediaTrack *t = f->_track._apxMedia;
  const Format *a = CMAudioFormatDescriptionGetStreamBasicDescription((__bridge CMAudioFormatDescriptionRef)f->_track.formatDescriptions.firstObject);
  if (!a || !(a->mSampleRate >= 1) || !a->mChannelsPerFrame) return kAudioFileUnsupportedDataFormatError;
  f->_file = *a;
  f->_length = llround(MIN(t->seconds * a->mSampleRate, 1e15));
  *out = (ExtAudioFileRef)CFBridgingRetain(f);
  return 0;
}
OSStatus ExtAudioFileRead(ExtAudioFileRef ref, UInt32 *frames, AudioBufferList *list) {
  if (!ref || !frames || !list) return kAudio_ParamError;
  ApxExtFile *f = file(ref);
  UInt32 want = *frames;
  *frames = 0;
  if (f->_writes) return kExtAudioFileError_InvalidOperationOrder;
  if (!f->_set) {  // PCM comes as it is in the file
    if (!ApxPCMKnown(&f->_file)) return kExtAudioFileError_NonPCMClientFormat;
    f->_client = f->_file;
  }
  want = MIN(want, ApxPCMFrames(&f->_client, list));
  if (!f->_line) {
    if (!f->_samples) f->_samples = [[ApxTrackSamples alloc] initWithAsset:f->_asset track:f->_track];
    if (![f->_samples open] && !f->_samples->_empty) return codeOf(f->_samples->_error);
    if (!f->_samples->_empty) f->_line = [[ApxSoundLine alloc] initWithSamples:f->_samples from:(double)f->_begins / f->_file.mSampleRate
                                                                         until:(double)f->_length / f->_file.mSampleRate format:&f->_client];
  }
  UInt32 n = f->_begins < f->_length ? [f->_line give:want to:list at:0] : 0;
  f->_given += n;
  for (UInt32 i = 0; i < list->mNumberBuffers; i++) list->mBuffers[i].mDataByteSize = n * f->_client.mBytesPerFrame;
  *frames = n;
  return n < want && f->_line && f->_line->_error && !n ? codeOf(f->_line->_error) : 0;  // what there was before it goes out first
}
OSStatus ExtAudioFileTell(ExtAudioFileRef ref, SInt64 *out) {
  if (!ref || !out) return kAudio_ParamError;
  ApxExtFile *f = file(ref);
  if (f->_writes) *out = (SInt64)(f->_place / f->_file.mBytesPerFrame);
  else *out = f->_given ? MIN(f->_length, f->_begins + llround((double)f->_given * (f->_file.mSampleRate / f->_client.mSampleRate))) : f->_begins;
  return 0;
}
OSStatus ExtAudioFileSeek(ExtAudioFileRef ref, SInt64 to) {
  if (!ref) return kAudio_ParamError;
  ApxExtFile *f = file(ref);
  if (f->_writes) {  // the documentation leaves open what it does. Here what is written next goes over what is there.
    if (f->_failed) return f->_failed;
    if (f->_mix.in) {
      f->_mix.ended = true;
      f->_failed = flush(f);
      ApxMixEnd(&f->_mix);
      f->_mix = (ApxMix){0};  // the next sound begins anew
      if (f->_failed) return f->_failed;
    }
    if (to < 0 || (uint64_t)to > f->_written / f->_file.mBytesPerFrame) return kExtAudioFileError_InvalidSeek;
    f->_place = (uint64_t)to * f->_file.mBytesPerFrame;
    return 0;
  }
  if (to < 0 || to > f->_length) return kExtAudioFileError_InvalidSeek;
  f->_line = nil;
  f->_begins = to;
  f->_given = 0;
  return 0;
}

// ---- Writing ----
static BOOL put(int fd, const void *bytes, size_t n, uint64_t at) {
  for (size_t done = 0; done < n;) {
    ssize_t some = pwrite(fd, (const uint8_t *)bytes + done, n - done, (off_t)(at + done));
    if (some < 0 && errno == EINTR) continue;
    if (some <= 0) return NO;
    done += (size_t)some;
  }
  return YES;
}
typedef struct { uint8_t b[128]; size_t n; } Head;
static void text(Head *h, const char *four) { memcpy(h->b + h->n, four, 4); h->n += 4; }
static void number(Head *h, uint64_t v, int bytes, BOOL big) {
  for (int i = 0; i < bytes; i++) h->b[h->n++] = (uint8_t)(v >> 8 * (big ? bytes - 1 - i : i));
}
static Head headOf(ApxExtFile *f) {  // for as much sound as there is now
  const Format *a = &f->_file;
  Head h = {.n = 0};
  uint64_t bytes = f->_written, padded = bytes + (bytes & 1), frames = bytes / a->mBytesPerFrame;
  UInt32 channels = a->mChannelsPerFrame, bits = a->mBitsPerChannel;
  BOOL real = (a->mFormatFlags & kAudioFormatFlagIsFloat) != 0, big = (a->mFormatFlags & kAudioFormatFlagIsBigEndian) != 0;
  switch (f->_type) {
    case kAudioFileWAVEType:
      text(&h, "RIFF"); number(&h, padded + (real ? 50 : 36), 4, NO); text(&h, "WAVE");
      text(&h, "fmt "); number(&h, real ? 18 : 16, 4, NO);
      number(&h, real ? 3 : 1, 2, NO); number(&h, channels, 2, NO); number(&h, (uint64_t)llround(a->mSampleRate), 4, NO);
      number(&h, (uint64_t)llround(a->mSampleRate * a->mBytesPerFrame), 4, NO); number(&h, a->mBytesPerFrame, 2, NO); number(&h, bits, 2, NO);
      if (real) { number(&h, 0, 2, NO); text(&h, "fact"); number(&h, 4, 4, NO); number(&h, frames, 4, NO); }
      text(&h, "data"); number(&h, bytes, 4, NO);
      break;
    case kAudioFileAIFFType: case kAudioFileAIFCType: {
      BOOL compressed = f->_type == kAudioFileAIFCType;
      text(&h, "FORM"); number(&h, padded + (compressed ? 64 : 46), 4, YES); text(&h, compressed ? "AIFC" : "AIFF");
      if (compressed) { text(&h, "FVER"); number(&h, 4, 4, YES); number(&h, 0xA2805140, 4, YES); }
      text(&h, "COMM"); number(&h, compressed ? 24 : 18, 4, YES); number(&h, channels, 2, YES); number(&h, frames, 4, YES); number(&h, bits, 2, YES);
      int exponent;  // the rate as a float of 80 bits
      double part = frexp(a->mSampleRate, &exponent);
      number(&h, (uint64_t)(exponent - 1 + 16383), 2, YES); number(&h, (uint64_t)ldexp(part, 64), 8, YES);
      if (compressed) { text(&h, real ? bits == 64 ? "fl64" : "fl32" : big ? "NONE" : "sowt"); number(&h, 0, 2, YES); }  // an empty name
      text(&h, "SSND"); number(&h, bytes + 8, 4, YES); number(&h, 0, 8, YES);
      break;
    }
    default: {  // CAF
      uint64_t rate;
      memcpy(&rate, &a->mSampleRate, 8);
      text(&h, "caff"); number(&h, 0x00010000, 4, YES);
      text(&h, "desc"); number(&h, 32, 8, YES); number(&h, rate, 8, YES); text(&h, "lpcm"); number(&h, (real ? 1 : 0) | (big ? 0 : 2), 4, YES);
      number(&h, a->mBytesPerFrame, 4, YES); number(&h, 1, 4, YES); number(&h, channels, 4, YES); number(&h, bits, 4, YES);
      text(&h, "data"); number(&h, bytes + 4, 8, YES); number(&h, 0, 4, YES);
    }
  }
  return h;
}
static OSStatus canWrite(AudioFileTypeID type, const Format *a) {
  if (type != kAudioFileWAVEType && type != kAudioFileAIFFType && type != kAudioFileAIFCType && type != kAudioFileCAFType) {
    apx_gap([NSString stringWithFormat:@"AudioToolbox: writing sound files of the type '%@' (WAVE, AIFF, AIFC and CAF are written)", ApxMediaCode(type)].UTF8String);
    return kAudioFileUnsupportedFileTypeError;
  }
  if (a->mFormatID != kAudioFormatLinearPCM) {
    apx_gap("AudioToolbox: encoding sound (AudioConverter, AVAudioConverter and AVAudioFile make only PCM)");
    return kAudioFileUnsupportedDataFormatError;
  }
  UInt32 flags = a->mFormatFlags, bits = a->mBitsPerChannel;
  BOOL big = (flags & kAudioFormatFlagIsBigEndian) != 0, real = (flags & kAudioFormatFlagIsFloat) != 0, sign = real || (flags & kAudioFormatFlagIsSignedInteger);
  if (!ApxPCMKnown(a) || bits % 8 || ApxPCMBytes(a) * 8 != bits || (flags & kAudioFormatFlagIsNonInterleaved && a->mChannelsPerFrame > 1)) return kAudioFileUnsupportedDataFormatError;
  if (type == kAudioFileWAVEType) return (!big || bits == 8) && sign == (bits != 8) ? 0 : kAudioFileUnsupportedDataFormatError;
  if (!sign) return kAudioFileUnsupportedDataFormatError;
  if (type == kAudioFileAIFFType) return !real && (big || bits == 8) ? 0 : kAudioFileUnsupportedDataFormatError;
  if (type == kAudioFileAIFCType) return big || (!real && bits == 16) ? 0 : kAudioFileUnsupportedDataFormatError;
  return 0;
}
OSStatus ExtAudioFileCreateWithURL(CFURLRef where, AudioFileTypeID type, const Format *a, const struct AudioChannelLayout *layout, UInt32 flags, ExtAudioFileRef *out) {
  if (!where || !a || !out) return kAudio_ParamError;
  *out = NULL;
  NSURL *url = (__bridge NSURL *)where;
  if (!url.isFileURL) return kAudio_ParamError;
  OSStatus status = canWrite(type, a);  // before anything is made or erased
  if (status) return status;
  int fd = open(url.fileSystemRepresentation, O_WRONLY | O_CREAT | O_CLOEXEC | (flags & kAudioFileFlags_EraseFile ? O_TRUNC : O_EXCL), 0644);
  if (fd < 0) return errno == ENOENT ? kAudio_FileNotFoundError : kAudioFilePermissionsError;  // UNDOCUMENTED: also when there is one that is not to be erased
  ApxExtFile *f = [ApxExtFile new];
  f->_writes = YES;
  f->_fd = fd;
  f->_type = type;
  f->_file = f->_client = *a;
  Head h = headOf(f);
  f->_head = h.n;
  if (!put(fd, h.b, h.n, 0)) return kAudioFileUnspecifiedError;
  *out = (ExtAudioFileRef)CFBridgingRetain(f);
  return 0;
}
static OSStatus flush(ApxExtFile *f) {  // what the mix has ready
  uint8_t bytes[1 << 14];
  UInt32 each = f->_file.mBytesPerFrame, room = (UInt32)sizeof bytes / each;
  for (;;) {
    AudioBufferList list = {1, {{f->_file.mChannelsPerFrame, room * each, bytes}}};
    UInt32 n = ApxMixGive(&f->_mix, &f->_file, &list, 0, room);
    if (!n) return 0;
    if (f->_type != kAudioFileCAFType && f->_place + (uint64_t)n * each > UINT32_MAX - 128) return kAudioFileDoesNotAllow64BitDataSizeError;
    if (!put(f->_fd, bytes, (size_t)n * each, f->_head + f->_place)) return kAudioFileUnspecifiedError;
    f->_place += (uint64_t)n * each;
    f->_written = MAX(f->_written, f->_place);
  }
}
OSStatus ExtAudioFileWrite(ExtAudioFileRef ref, UInt32 frames, const AudioBufferList *list) {
  if (!ref || (frames && !list)) return kAudio_ParamError;
  ApxExtFile *f = file(ref);
  if (!f->_writes) return kExtAudioFileError_InvalidOperationOrder;
  if (f->_failed) return f->_failed;
  const Format *a = &f->_client;
  if (frames > (frames ? ApxPCMFrames(a, list) : 0)) return kAudio_ParamError;
  if (!f->_mix.in && !ApxMixBegin(&f->_mix, (int)a->mChannelsPerFrame, a->mSampleRate, (int)f->_file.mChannelsPerFrame, f->_file.mSampleRate, 16, APX_MIX_NORMAL))
    return kAudioFileUnsupportedDataFormatError;
  BOOL apart = (a->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
  UInt32 channels = a->mChannelsPerFrame;
  for (UInt32 at = 0; at < frames && !f->_failed;) {
    UInt32 n = MIN(frames - at, 4096);
    double *to = ApxMixRoom(&f->_mix, n);
    if (!to) return kAudio_MemFullError;
    for (UInt32 c = 0; c < channels; c++) {
      const uint8_t *p = (const uint8_t *)list->mBuffers[apart ? c : 0].mData + (apart ? 0 : c * ApxPCMBytes(a));
      for (UInt32 i = 0; i < n; i++) to[(size_t)i * channels + c] = ApxPCMLoad(p + (size_t)(at + i) * a->mBytesPerFrame, a);
    }
    ApxMixAdd(&f->_mix, n);
    at += n;
    f->_failed = flush(f);
  }
  return f->_failed;
}
OSStatus ApxExtAudioFileCut(ExtAudioFileRef ref, SInt64 frames) {
  ApxExtFile *f = file(ref);
  OSStatus status = f->_writes ? ExtAudioFileSeek(ref, (SInt64)(f->_place / f->_file.mBytesPerFrame)) : kExtAudioFileError_InvalidOperationOrder;  // what the mix has goes out
  if (status || frames < 0 || (uint64_t)frames >= f->_written / f->_file.mBytesPerFrame) return status;
  f->_written = f->_place = (uint64_t)frames * f->_file.mBytesPerFrame;
  return ftruncate(f->_fd, (off_t)(f->_head + f->_written)) ? kAudioFileUnspecifiedError : 0;
}
OSStatus ExtAudioFileWriteAsync(ExtAudioFileRef f, UInt32 frames, const AudioBufferList *list) { return ExtAudioFileWrite(f, frames, list); }  // no thread here hears a delay
OSStatus ExtAudioFileDispose(ExtAudioFileRef ref) {
  if (!ref) return kAudio_ParamError;
  ApxExtFile *f = CFBridgingRelease(ref);
  if (!f->_writes) return 0;
  OSStatus status = f->_failed;
  if (f->_mix.in && !status) {
    f->_mix.ended = true;
    status = flush(f);
  }
  Head h = headOf(f);
  BOOL odd = f->_type != kAudioFileCAFType && (f->_written & 1);
  if ((odd && !put(f->_fd, "", 1, f->_head + f->_written)) || !put(f->_fd, h.b, h.n, 0)) status = status ?: kAudioFileUnspecifiedError;
  if (close(f->_fd)) status = status ?: kAudioFileUnspecifiedError;
  f->_fd = -1;
  return status;
}

// ---- Properties ----
static OSStatus describe(ApxExtFile *f, ExtAudioFilePropertyID id, UInt32 *size, BOOL *writable) {
  *writable = NO;
  switch (id) {
    case kExtAudioFileProperty_FileDataFormat: *size = sizeof(Format); return 0;
    case kExtAudioFileProperty_ClientDataFormat:
      *writable = YES;
      *size = sizeof(Format);
      return 0;
    case kExtAudioFileProperty_FileLengthFrames: *size = 8; return 0;
    case kExtAudioFileProperty_CodecManufacturer: case kExtAudioFileProperty_IOBufferSizeBytes: *writable = YES;  // fall through
    case kExtAudioFileProperty_FileMaxPacketSize: case kExtAudioFileProperty_ClientMaxPacketSize: *size = 4; return 0;
    default:
      apx_gap([NSString stringWithFormat:@"AudioToolbox: ExtAudioFile's property '%@'", ApxMediaCode(id)].UTF8String);
      return kExtAudioFileError_InvalidProperty;
  }
}
OSStatus ExtAudioFileGetPropertyInfo(ExtAudioFileRef ref, ExtAudioFilePropertyID id, UInt32 *size, Boolean *writable) {
  if (!ref) return kAudio_ParamError;
  UInt32 n;
  BOOL w;
  OSStatus status = describe(file(ref), id, &n, &w);
  if (status) return status;
  if (size) *size = n;
  if (writable) *writable = w;
  return 0;
}
OSStatus ExtAudioFileGetProperty(ExtAudioFileRef ref, ExtAudioFilePropertyID id, UInt32 *size, void *out) {
  if (!ref || !size || !out) return kAudio_ParamError;
  ApxExtFile *f = file(ref);
  UInt32 n, one = 0;
  BOOL w;
  OSStatus status = describe(f, id, &n, &w);
  if (status) return status;
  if (*size < n) return kExtAudioFileError_InvalidPropertySize;
  int64_t frames = f->_writes ? (int64_t)(f->_written / f->_file.mBytesPerFrame) : f->_length;
  const void *from = &one;
  switch (id) {
    case kExtAudioFileProperty_FileDataFormat: from = &f->_file; break;
    case kExtAudioFileProperty_ClientDataFormat: from = f->_set ? &f->_client : &f->_file; break;  // UNDOCUMENTED: the file's, as long as none is set
    case kExtAudioFileProperty_FileLengthFrames: from = &frames; break;
    case kExtAudioFileProperty_CodecManufacturer: one = f->_manufacturer; break;
    case kExtAudioFileProperty_IOBufferSizeBytes: one = f->_buffer ?: 1 << 15; break;
    case kExtAudioFileProperty_ClientMaxPacketSize: one = f->_set ? f->_client.mBytesPerPacket : f->_file.mBytesPerPacket; break;
    case kExtAudioFileProperty_FileMaxPacketSize:
      one = f->_file.mBytesPerPacket;
      if (one || f->_writes) break;
      if (!f->_samples) f->_samples = [[ApxTrackSamples alloc] initWithAsset:f->_asset track:f->_track];
      if (![f->_samples open]) return kExtAudioFileError_MaxPacketSizeUnknown;
      for (uint32_t i = 0; i < f->_samples->_samples->count; i++) one = MAX(one, f->_samples->_samples->sample[i].size);
      break;
  }
  memcpy(out, from, n);
  *size = n;
  return 0;
}
OSStatus ExtAudioFileSetProperty(ExtAudioFileRef ref, ExtAudioFilePropertyID id, UInt32 size, const void *data) {
  if (!ref || (!data && size)) return kAudio_ParamError;
  ApxExtFile *f = file(ref);
  if (id == kExtAudioFileProperty_ConverterConfig) return 0;  // of the converter there is nothing to set
  UInt32 n;
  BOOL w;
  OSStatus status = describe(f, id, &n, &w);
  if (status) return status;
  if (!w) return kAudioFileOperationNotSupportedError;
  if (size != n) return kExtAudioFileError_InvalidPropertySize;
  if (id == kExtAudioFileProperty_CodecManufacturer) memcpy(&f->_manufacturer, data, 4);
  if (id == kExtAudioFileProperty_IOBufferSizeBytes) memcpy(&f->_buffer, data, 4);
  if (id != kExtAudioFileProperty_ClientDataFormat) return 0;
  Format a;
  memcpy(&a, data, sizeof a);
  if (a.mFormatID != kAudioFormatLinearPCM) return kExtAudioFileError_NonPCMClientFormat;
  double ratio = f->_file.mSampleRate / a.mSampleRate;
  if (!ApxPCMKnown(&a) || ratio > 4096 || ratio < 1 / 4096.0) return kExtAudioFileError_InvalidDataFormat;
  if (!f->_writes && !ApxSoundCanDecode(f->_track._apxMedia)) return kAudioFileUnsupportedDataFormatError;
  if (f->_writes && f->_mix.in) {
    if (!memcmp(&a, &f->_client, sizeof a)) return 0;
    return kExtAudioFileError_InvalidOperationOrder;  // UNDOCUMENTED: that it cannot change once sound was written
  }
  SInt64 at;
  ExtAudioFileTell(ref, &at);
  f->_client = a;
  f->_set = YES;
  if (!f->_writes) ExtAudioFileSeek(ref, at);
  return 0;
}
