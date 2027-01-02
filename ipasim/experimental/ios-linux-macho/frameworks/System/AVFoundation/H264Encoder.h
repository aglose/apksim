// A small encoder for H.264 (ITU-T H.264, 08/2021): what the film writer has when an app hands it pictures. The constrained baseline profile, one slice
// a picture, no pictures that need a later one. A picture is made of 16x16 predictions, of itself or of the last one moved by whole pixels, so its
// files are larger than those of a real encoder at the same quality. Plain C, without anything of the frameworks.
#ifndef APX_H264ENCODER_H
#define APX_H264ENCODER_H
#include <stddef.h>
#include <stdint.h>

typedef struct ApxH264 ApxH264;
typedef struct {
  int width, height;   // 2 to 4096 each, and even
  double rate;         // pictures a second, about
  double bits;         // a second; 0: what looks fine
  int keys;            // so many pictures from one key picture to the next, at most; 0: 60
  int matrix;          // 1: ITU-R BT.709, 6: BT.601, the colours that the picture says it has
} ApxH264Setup;
ApxH264 *ApxH264New(const ApxH264Setup *s);  // NULL: too large, an odd size (4:2:0 cannot be cut to one), or no memory
void ApxH264Free(ApxH264 *e);
// One picture: luma, and the two colours in pairs at half the size, 16 to 235 (as '420v'). It gives the bytes for a file: the length in four bytes
// before each unit. They stay until the next call.
const uint8_t *ApxH264Encode(ApxH264 *e, const uint8_t *luma, size_t row, const uint8_t *pairs, size_t pairRow, int key, size_t *size, int *isKey);
size_t ApxH264Config(const ApxH264 *e, uint8_t *to, size_t room);  // the contents of the box avcC
#endif
