// The headers of WAV, AIFF/AIFC, CAF, FLAC, MP3 and AAC (ADTS and MPEG-4) files, by the formats' public descriptions.
#import "AudioFile_Private.h"
#include "MediaBox.h"
#import <AudioToolbox/AudioToolbox.h>

static uint32_t le32(const uint8_t *p) { return __builtin_bswap32(be32(p)); }
static uint32_t le16(const uint8_t *p) { return p[0] | p[1] << 8; }

static void setBitRate(ApxAudioInfo *info, double bits) { info->bitRate = bits > 0 ? (int)MIN(bits, INT32_MAX) : 0; }  // a file may claim anything

static OSStatus wav(Bytes b, ApxAudioInfo *info) {
  size_t frame = 0, at = 12;
  uint32_t bytesPerSecond = 0;
  while (at + 8 <= b.n) {
    const uint8_t *c = b.p + at;
    size_t n = le32(c + 4), left = b.n - at - 8;
    if (!memcmp(c, "fmt ", 4) && n >= 16 && left >= 16) {
      uint32_t tag = le16(c + 8);
      if (tag == 0xfffe && n >= 26 && left >= 26) tag = le16(c + 32);  // extensible: the first bytes of a GUID
      info->channels = le16(c + 10);
      info->rate = le32(c + 12);
      bytesPerSecond = le32(c + 16);
      frame = le16(c + 20);
      info->bits = le16(c + 22);
      info->isFloat = tag == 3;
      info->format = tag == 1 || tag == 3 ? kAudioFormatLinearPCM
                     : tag == 6           ? kAudioFormatALaw
                     : tag == 7           ? kAudioFormatULaw
                     : tag == 0x55        ? kAudioFormatMPEGLayer3
                     : tag == 0x11        ? 'ms\0\x11'
                                          : 0;
      if (!info->format || !info->channels || !frame || info->rate <= 0) return kAudioFileUnsupportedDataFormatError;
    } else if (!memcmp(c, "data", 4)) {
      if (!frame) return kAudioFileInvalidFileError;
      double bytes = MIN(n, left);
      info->seconds = info->format == kAudioFormatLinearPCM ? floor(bytes / frame) / info->rate
          : bytesPerSecond ? bytes / bytesPerSecond : 0;
      info->bytes = bytes;
      setBitRate(info, bytesPerSecond * 8.0);
      return 0;
    }
    at += 8 + n + (n & 1);
  }
  return kAudioFileInvalidFileError;
}
static double extended(const uint8_t *p) {  // 80 bits, as AIFF writes the sample rate
  int exponent = be16(p) & 0x7fff;
  return ldexp((double)be64(p + 2), exponent - 16383 - 63);
}
static OSStatus aiff(Bytes b, ApxAudioInfo *info) {
  BOOL compressed = !memcmp(b.p + 8, "AIFC", 4);
  for (size_t at = 12; at + 8 <= b.n;) {
    const uint8_t *c = b.p + at;
    size_t n = be32(c + 4);
    if (!memcmp(c, "COMM", 4) && n >= 18 && b.n - at - 8 >= (compressed ? 22 : 18)) {
      info->channels = be16(c + 8);
      info->bits = be16(c + 14);
      info->rate = extended(c + 16);
      info->format = kAudioFormatLinearPCM;
      info->bigEndian = YES;
      double perPacket = 1;
      if (compressed) {
        uint32_t kind = be32(c + 26);
        if (kind == 'sowt') info->bigEndian = NO;
        else if (kind == 'fl32' || kind == 'FL32' || kind == 'fl64') info->isFloat = YES;
        else if (kind != 'NONE' && kind != 'twos') info->format = kind;
        if (kind == 'ima4') perPacket = 64;
      }
      if (info->rate <= 0 || !info->channels) return kAudioFileUnsupportedDataFormatError;
      info->seconds = be32(c + 10) * perPacket / info->rate;
      info->bytes = info->format == kAudioFormatLinearPCM ? (double)be32(c + 10) * info->channels * ((info->bits + 7) / 8) : 0;
      return 0;
    }
    at += 8 + n + (n & 1);
  }
  return kAudioFileInvalidFileError;
}
static OSStatus caf(Bytes b, ApxAudioInfo *info) {
  uint32_t bytesPerPacket = 0, framesPerPacket = 0;
  for (size_t at = 8; at + 12 <= b.n;) {
    const uint8_t *c = b.p + at;
    uint64_t n = be64(c + 4), left = b.n - at - 12;
    if (!memcmp(c, "desc", 4) && left >= 32) {
      uint64_t rate = be64(c + 12);
      memcpy(&info->rate, &rate, 8);
      info->format = be32(c + 20);
      info->isFloat = be32(c + 24) & 1;
      info->bigEndian = !(be32(c + 24) & 2);
      bytesPerPacket = be32(c + 28);
      framesPerPacket = be32(c + 32);
      info->channels = be32(c + 36);
      info->bits = be32(c + 40);
      if (!(info->rate > 0) || !info->channels) return kAudioFileUnsupportedDataFormatError;
    } else if (!memcmp(c, "pakt", 4) && left >= 24 && info->rate > 0) {
      int64_t valid = (int64_t)be64(c + 20);  // the frames that count
      if (valid < 0) return kAudioFileInvalidFileError;
      info->seconds = valid / info->rate;
      return 0;
    } else if (!memcmp(c, "data", 4) && info->rate > 0) {
      if (n > left) n = left;  // -1: up to the end of the file
      if (n >= 4) info->bytes = n - 4;
      if (bytesPerPacket && n >= 4) {
        info->seconds = (double)((n - 4) / bytesPerPacket) * framesPerPacket / info->rate;
        return 0;
      }
    }
    if (n > left) break;
    at += 12 + n;
  }
  return info->rate > 0 && !bytesPerPacket ? 0 : kAudioFileInvalidFileError;
}
static size_t id3(Bytes b) {
  if (b.n < 10 || memcmp(b.p, "ID3", 3)) return 0;
  size_t footer = b.p[3] == 4 && (b.p[5] & 0x10) ? 10 : 0;  // which the size leaves out
  return 10 + footer + ((b.p[6] & 0x7f) << 21 | (b.p[7] & 0x7f) << 14 | (b.p[8] & 0x7f) << 7 | (b.p[9] & 0x7f));
}
static BOOL keep(ApxSamples *s, size_t at, size_t bytes, uint32_t frames) {
  if ((int)s->count == s->reorder) {  // the room that there is, while they are gathered
    int room = s->reorder ? s->reorder * 2 : 256;
    ApxSample *more = room > 2 << 20 ? NULL : realloc(s->sample, (size_t)room * sizeof *more);
    if (!more) return NO;
    s->sample = more;
    s->reorder = room;
  }
  const ApxSample *last = s->count ? s->sample + s->count - 1 : NULL;
  s->sample[s->count++] = (ApxSample){.at = (int64_t)at, .ticks = last ? last->ticks + last->length : 0, .size = (uint32_t)bytes, .length = frames, .count = 1, .key = 1};
  return YES;
}
static OSStatus mpeg(Bytes b, size_t at, ApxAudioInfo *info, ApxSamples *all) {  // MP3 and ADTS: adds up the frames, and gathers them
  static const int rates[] = {44100, 48000, 32000};
  static const int aac[] = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350};
  static const int kilobits[2][15] = {{0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320},
                                      {0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160}};
  int frames = 0;
  double bytes = 0;
  while (at + 7 <= b.n) {
    const uint8_t *p = b.p + at;
    size_t length = 0;
    uint32_t sound = 0;  // frames in it
    if (p[0] == 0xff && (p[1] & 0xf6) == 0xf0) {  // ADTS
      int rate = p[2] >> 2 & 15;
      if (rate > 12) break;
      length = (p[3] & 3) << 11 | p[4] << 3 | p[5] >> 5;
      info->format = kAudioFormatMPEG4AAC;
      info->rate = aac[rate];
      info->channels = (p[2] & 1) << 2 | p[3] >> 6;
      info->seconds += 1024 / info->rate;
      sound = 1024;
    } else if (p[0] == 0xff && (p[1] & 0xe6) == 0xe2) {  // layer 3
      int version = p[1] >> 3 & 3, rate = p[2] >> 2 & 3, speed = p[2] >> 4;
      if (version == 1 || rate == 3 || speed == 0 || speed == 15) break;
      BOOL one = version == 3;
      info->format = kAudioFormatMPEGLayer3;
      info->rate = rates[rate] / (one ? 1 : version == 2 ? 2 : 4);
      info->channels = p[3] >> 6 == 3 ? 1 : 2;
      length = (one ? 144000 : 72000) * kilobits[!one][speed] / (int)info->rate + (p[2] >> 1 & 1);
      // A first frame with "Xing", "Info" or "VBRI" only describes the others.
      size_t side = one ? (info->channels == 1 ? 17 : 32) : (info->channels == 1 ? 9 : 17);
      BOOL about = !frames && at + 4 + side + 4 <= b.n &&
                   (!memcmp(p + 4 + side, "Xing", 4) || !memcmp(p + 4 + side, "Info", 4) ||
                    (at + 40 <= b.n && !memcmp(p + 36, "VBRI", 4)));
      if (!about) sound = one ? 1152 : 576;
      info->seconds += sound / info->rate;
    }
    if (length < 7) break;
    if (all && sound && length <= b.n - at && !keep(all, at, length, sound)) break;
    frames++;
    bytes += length;
    at += length;
  }
  if (!frames || (frames < 2 && at < b.n)) return kAudioFileUnsupportedFileTypeError;
  info->bytes = bytes;
  if (info->seconds > 0) setBitRate(info, bytes * 8 / info->seconds);
  return 0;
}
static OSStatus flac(Bytes b, size_t at, ApxAudioInfo *info) {  // RFC 9639: the first block is about the stream
  const uint8_t *p = b.p + at + 8;
  if (b.n - at < 42 || (b.p[at + 4] & 0x7f)) return kAudioFileInvalidFileError;
  uint64_t v = be64(p + 10);  // 20 bits of rate, 3 of channels, 5 of bits, 36 of samples
  info->format = kAudioFormatFLAC;
  info->rate = v >> 44;
  info->channels = (v >> 41 & 7) + 1;
  info->bits = (v >> 36 & 31) + 1;
  if (!info->rate) return kAudioFileUnsupportedDataFormatError;
  info->seconds = (v & 0xfffffffff) / info->rate;
  info->bytes = b.n - at;
  if (info->seconds > 0) setBitRate(info, b.n * 8.0 / info->seconds);
  return 0;
}
static int64_t fromMemory(void *context, int64_t at, void *to, size_t n) {
  Bytes *b = context;
  if (at < 0 || (size_t)at >= b->n) return 0;
  n = MIN(n, b->n - (size_t)at);
  memcpy(to, b->p + at, n);
  return n;
}
UInt32 ApxAudioFormatOf(const ApxMediaTrack *t) {
  switch (t->codec) {
    case 'mp4a':
      return t->object == 0x69 || t->object == 0x6b ? kAudioFormatMPEGLayer3
             : !t->object || t->object == 0x40 || (t->object >= 0x66 && t->object <= 0x68) ? kAudioFormatMPEG4AAC : t->codec;
    case '.mp3': case 'ms\0\x55': return kAudioFormatMPEGLayer3;
    case 'fLaC': return kAudioFormatFLAC;
    case 'lpcm': case 'sowt': case 'twos': case 'raw ': case 'in24': case 'in32': case 'fl32': case 'fl64': case 'ipcm': case 'fpcm':
      return kAudioFormatLinearPCM;
    default: return t->codec;
  }
}
static OSStatus mp4(Bytes b, ApxAudioInfo *info) {
  ApxMedia *m;
  if (ApxMediaOpen(fromMemory, &b, b.n, &m)) return kAudioFileInvalidFileError;
  ApxMediaTrack *sound = NULL;
  for (int i = 0; i < m->count && !sound; i++) {
    if (m->tracks[i].kind == 'soun') sound = m->tracks + i;
  }
  OSStatus status = sound && sound->rate > 0 && sound->channels && !sound->encrypted ? 0 : kAudioFileUnsupportedDataFormatError;
  if (!status) {
    info->seconds = (double)m->ticks / m->timescale;
    info->format = ApxAudioFormatOf(sound);
    info->rate = sound->rate;
    info->channels = sound->channels;
    info->bytes = sound->bytes;
    if (sound->bytes && info->seconds > 0) setBitRate(info, sound->bytes * 8.0 / info->seconds);
    if (info->format == kAudioFormatLinearPCM) {
      info->bits = sound->bits;
      info->isFloat = sound->isFloat;
      info->bigEndian = sound->bigEndian;
    }
  }
  ApxMediaClose(m);
  return status;
}
static OSStatus readAny(NSData *file, ApxAudioInfo *info) {
  Bytes b = {file.bytes, file.length};
  memset(info, 0, sizeof *info);
  if (b.n < 12) return kAudioFileUnsupportedFileTypeError;
  if (!memcmp(b.p, "RIFF", 4) && !memcmp(b.p + 8, "WAVE", 4)) return wav(b, info);
  if (!memcmp(b.p, "FORM", 4) && !memcmp(b.p + 8, "AIF", 3)) return aiff(b, info);
  if (!memcmp(b.p, "caff", 4)) return caf(b, info);
  if (!memcmp(b.p + 4, "ftyp", 4) || !memcmp(b.p + 4, "moov", 4)) return mp4(b, info);
  size_t start = id3(b);
  if (start < b.n && b.n - start >= 8 && !memcmp(b.p + start, "fLaC", 4)) return flac(b, start, info);
  return start < b.n ? mpeg(b, start, info, NULL) : kAudioFileUnsupportedFileTypeError;
}
OSStatus ApxAudioRead(NSData *file, ApxAudioInfo *info) {
  OSStatus status = readAny(file, info);
  if (status) return status;
  // Rates and lengths that no sound has. What is left fits a CMTime.
  BOOL sane = info->rate >= 1 && info->rate <= 1e7 && info->seconds >= 0 && info->seconds <= 1e9;
  return sane ? 0 : kAudioFileInvalidFileError;
}

// ---- Where the sound itself is ----
static Bytes chunk(Bytes b, const char *name, BOOL big) {  // of RIFF and AIFF
  for (size_t at = 12; at + 8 <= b.n;) {
    size_t n = big ? be32(b.p + at + 4) : le32(b.p + at + 4), left = b.n - at - 8;
    if (!memcmp(b.p + at, name, 4)) return (Bytes){b.p + at + 8, MIN(n, left)};
    at += 8 + n + (n & 1);
  }
  return (Bytes){NULL, 0};
}
BOOL ApxAudioSamples(NSData *file, ApxSamples **out) {
  Bytes b = {file.bytes, file.length}, sound = {NULL, 0};
  ApxAudioInfo info;
  *out = NULL;
  if (ApxAudioRead(file, &info)) return NO;
  ApxSamples *s = calloc(1, sizeof *s);
  if (!s) return NO;
  s->whole = 1;
  if (info.format == kAudioFormatLinearPCM) {
    if (!memcmp(b.p, "RIFF", 4)) {
      sound = chunk(b, "data", NO);
    } else if (!memcmp(b.p, "FORM", 4)) {
      sound = chunk(b, "SSND", YES);
      uint32_t before = at32(sound, 0);
      if (sound.n < 8 || before > sound.n - 8) sound.n = 0;
      else sound = (Bytes){sound.p + 8 + before, sound.n - 8 - before};
    } else if (!memcmp(b.p, "caff", 4)) {
      for (size_t at = 8; at + 12 <= b.n && !sound.p;) {
        uint64_t n = be64(b.p + at + 4), left = b.n - at - 12;
        if (n > left) n = left;
        if (!memcmp(b.p + at, "data", 4) && n >= 4) sound = (Bytes){b.p + at + 16, (size_t)n - 4};
        at += 12 + n;
      }
    }
    size_t each = (size_t)info.channels * (size_t)((info.bits + 7) / 8), frames = each ? sound.n / each : 0;
    for (size_t i = 0; i < frames; i += 4096) {
      size_t some = MIN(4096, frames - i);
      if (!keep(s, (size_t)(sound.p - b.p) + i * each, some * each, (uint32_t)some)) break;
      s->sample[s->count - 1].count = (uint32_t)some;
    }
  } else if (info.format == kAudioFormatMPEG4AAC || info.format == kAudioFormatMPEGLayer3) {
    ApxAudioInfo again = {0};
    mpeg(b, id3(b), &again, s);
  }
  s->reorder = 0;
  s->shown = s->count ? malloc(s->count * sizeof *s->shown) : NULL;
  if (!s->shown) {
    ApxMediaSamplesClose(s);
    return NO;
  }
  for (uint32_t i = 0; i < s->count; i++) s->shown[i] = i;
  *out = s;
  return YES;
}
