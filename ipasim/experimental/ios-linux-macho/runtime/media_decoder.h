// What the plugin "video" (capability media-decoder, PLUGINS.md) is to the runner: a table of functions of plain C, for pictures and for sound.
// It is ours, not that of the library behind it (plugins/video/media_decoder.c has FFmpeg's), so that another one can take its place.
//
// The plugin exports one function, APX_MEDIA_DECODER_ENTRY. It gets the version of this header and returns the table, or NULL when it does
// not have that one. The version is APX_API_MEDIA_DECODER of plugin.h, `api` in the plugin's descriptor: another number for any change here.
//
// A decoder is used by one thread at a time. A picture is finished: any thread may have it, keep it and convert it.
// The rules of apx.h hold as well: no variadic functions, and int for what is returned.
#ifndef APX_MEDIA_DECODER_H
#define APX_MEDIA_DECODER_H
#include <stddef.h>
#include <stdint.h>

enum { APX_MEDIA_DECODER_VERSION = 1 };
#define APX_MEDIA_DECODER_ENTRY "apx_media_decoder_table"

typedef struct ApxDecoder ApxDecoder;
typedef struct ApxPicture ApxPicture;

typedef struct {
  uint32_t codec;         // as in a file: 'avc1', 'hvc1', 'vp09', 'mp4a' (AAC), '.mp3'
  const uint8_t *config;  // what the file has for the decoder: the contents of avcC or hvcC, for AAC the AudioSpecificConfig. NULL: it is in the
  size_t configSize;      // stream, and pictures come with start codes (Annex B)
  int reorder;            // how many pictures come before one that is shown earlier; 0 when it is not known
  int rate, channels;     // of sound, when there is no config
} ApxDecoderSetup;

typedef struct {
  int64_t tag;         // of the bytes that it came from
  int width, height;   // without what the stream itself cuts off
  int bits;            // of a component
  int full;            // 1: 0 to 255, 0: 16 to 235; -1: the stream does not say it
  int primaries, transfer, matrix;  // the numbers of ISO/IEC 23091-2 (ITU-T H.273); 2: the stream does not say it
} ApxPictureInfo;

typedef struct {
  uint32_t format;     // 'BGRA' (alpha 255), '420v', '420f' (two planes; full range), 'x420' (two planes of 10 bits in 16, at the top)
  int x, y, w, h;      // the part of the picture; w 0: all of it
  int width, height;   // of what it becomes, scaled
  uint8_t *plane[2];
  size_t row[2];       // bytes from one line to the next
  int matrix, full;    // of the picture, when the stream does not say it: from the file, or a guess of the caller's
} ApxPictureTarget;

typedef struct {
  int64_t tag;
  int rate, channels, frames;
  const float *samples;  // channel by channel for each frame; until the next call for this decoder
} ApxSound;

typedef struct ApxMediaDecoder {
  int version;
  const char *about;                      // "FFmpeg 7.1.5: h264, aac, mp3float"
  int (*can)(uint32_t codec);
  ApxDecoder *(*open)(const ApxDecoderSetup *);  // NULL: it cannot, or the config is damaged
  void (*close)(ApxDecoder *);
  void (*reset)(ApxDecoder *);            // forgets everything: what comes next begins with a key picture
  // One picture's bytes, or one packet of sound; n 0: there are no more, `reset` begins anew. spare: it is not to be shown, and may be left out if
  // no other needs it. 0; -1 when the bytes are damaged: the next ones may be fine again.
  int (*send)(ApxDecoder *, const uint8_t *bytes, size_t n, int64_t tag, int spare);
  // What is finished, to be called until there is nothing more: in the order in which it is shown, so later than what it came from.
  ApxPicture *(*picture)(ApxDecoder *, ApxPictureInfo *);  // NULL: none for now
  int (*sound)(ApxDecoder *, ApxSound *);                  // 0: none for now
  void (*drop)(ApxPicture *);
  int (*convert)(ApxPicture *, const ApxPictureTarget *);  // 0: failed
} ApxMediaDecoder;
typedef const ApxMediaDecoder *(*ApxMediaDecoderEntry)(int version);
#endif
