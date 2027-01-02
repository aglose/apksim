// What a film or a sound in an MPEG-4 or QuickTime file says about itself: its tracks, lengths and texts. No sample is looked at.
// Plain C over a read callback, so that a file on a server needs only its headers, and so that tests/resources.py can run it alone.
#ifndef APX_MEDIAFILE_H
#define APX_MEDIAFILE_H
#include <stddef.h>
#include <stdint.h>

// Bytes from `at` on: as many as there are, at most n; -1 when they cannot be had.
typedef int64_t (*ApxMediaRead)(void *context, int64_t at, void *to, size_t n);
enum { ApxMediaFine, ApxMediaUnknown, ApxMediaDamaged, ApxMediaUnread, ApxMediaNoMemory, ApxMediaEmpty };  // the last one: of a track that says that it has no samples

typedef struct {
  uint32_t id, kind, codec;  // kind: 'vide', 'soun', 'text', ...; codec: the sample entry's, behind an encryption the one it had before
  int enabled, encrypted, reorders;
  uint32_t group;      // tracks of one number, unless it is 0, are alternatives to each other
  char language[4];    // ISO 639-2, "" when it is not known
  char *tag;           // BCP 47, or NULL
  double volume, width, height;  // width and height as they are shown, before the matrix
  int codedWidth, codedHeight;
  double matrix[6];    // a b c d tx ty
  uint32_t timescale;
  int64_t ticks;       // of the samples, in the track's timescale
  double start, seconds;  // in the film: what the edit list leaves empty before it, and how long it is with that
  uint64_t samples, bytes;
  uint32_t shortest;   // sample, in ticks
  uint32_t usualTicks, usualBytes, usualFlags;  // of a sample in a fragment that does not say it
  int64_t from;        // where in the samples the film begins, in the track's timescale: the edit list's
  double ends;         // in the film: where the edit list lets the samples end, though there may be more; 0: it does not say it
  int parts;           // of the samples that the edit list puts one after the other; 0 without one
  int speeds;          // one of them is to run faster or slower
  const uint8_t *edits;  // the elst box, and its size
  size_t editsSize;
  int clean[4];        // x y w h of a picture that counts, of the coded size; w 0: all of it
  int primaries, transfer, colours, fullRange;  // of pictures, by the file: numbers of ITU-T H.273, 0 when it does not say it
  double rate;         // of sound: samples a second
  int channels, bits, isFloat, bigEndian;
  uint32_t object;     // of 'mp4a': the object type of its decoder, 0x40 for AAC
  uint32_t configKind; // 'avcC', 'hvcC', 'esds', 'alac', ... with its bytes, or 0
  const uint8_t *config;
  size_t configSize;
  struct { uint32_t type, id; } to[16];  // tracks that this one refers to, and as what: 'cdsc', 'chap', ...
  int refers;
  double aperture[6];     // QuickTime's 'tapt': the sizes of the clean, the production and the encoded picture; 0: it does not say them
  char *elsewhere;        // a URL: the samples are in that file, or NULL
  const uint8_t *entry;   // the first sample description, as it is in the file
  size_t entrySize;
  const uint8_t *table;  // the stbl box, for ApxMediaSamples
  size_t tableSize;
} ApxMediaTrack;

typedef struct {
  uint32_t key;      // '\251nam' and so on; 0: `name` says it
  char *name;        // "com.apple.quicktime.title", or "mean/name" of a ---- item
  uint32_t type;     // 1 UTF-8, 13 JPEG, 14 PNG, 0 binary, 21 signed and 22 unsigned number
  const uint8_t *bytes;
  size_t size;
  char *info;        // of a tag's text or bytes that have a name or an owner beside the key, or NULL
} ApxMediaText;

typedef struct {
  uint32_t timescale;
  int64_t ticks;    // 0: the file does not say how long it is
  int fragmented;
  int pieces;       // there is at least one fragment
  double rate, volume, matrix[6];  // as the film is to be played
  int64_t created;  // seconds since 1904, 0 when not known
  int count, texts;
  ApxMediaTrack *tracks;
  ApxMediaText *text;
  uint8_t *moov;    // the bytes that the others point into
} ApxMedia;

int ApxMediaOpen(ApxMediaRead read, void *context, int64_t size, ApxMedia **out);
// What a sound says in ID3 tags (`key`: 'TIT2', ...) or FLAC's comments (`name`: "TITLE"): only `text`, there are no tracks. MediaTags.c
int ApxMediaTags(const uint8_t *file, size_t size, ApxMedia **out);
void ApxMediaClose(ApxMedia *m);
const uint8_t *ApxMediaDecoderConfig(const uint8_t *esds, size_t size, size_t *length);  // what of an 'esds' is for the decoder, or NULL

// ---- The samples of a track, for whoever decodes them: MediaSamples.c ----
typedef struct {
  int64_t at;       // in the file
  int64_t ticks;    // when it is decoded, in the track's timescale and as the file counts: ApxMediaTrack.from is not taken off
  int32_t shift;    // from there to when it is shown
  uint32_t size, length;
  uint32_t count;   // of PCM: how many frames, one after the other; else 1
  int key;          // it needs no other one
} ApxSample;
typedef struct {
  uint32_t count;
  ApxSample *sample;  // in the order of the file, which is that of decoding
  uint32_t *shown;    // the numbers of the samples in the order in which they are shown
  int reorder;        // how many samples come before one that is shown earlier, at most
  int whole;          // 0: there are more, which the limits left out
  int edited;         // 1: put together from several parts of an edit list
} ApxSamples;
// Those that lie in the file, of its beginning. With several parts in the edit list, and no fragments, they come as if the file had been
// recorded in that order; those that are only there for others to be decoded are shown before ApxMediaTrack.from. As ApxMediaOpen: a value of the enum above.
int ApxMediaSamples(ApxMediaRead read, void *context, int64_t size, const ApxMedia *m, int track, ApxSamples **out);
void ApxMediaSamplesClose(ApxSamples *s);
static inline int64_t ApxSampleShown(const ApxSample *s) { return s->ticks + s->shift; }
#endif
