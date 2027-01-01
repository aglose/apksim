// The numbers of pictures in JPEG 2000, by OpenJPEG: a file with boxes (JP2) or the bare code stream, as PDFs hold them.
#include "apx.h"

#include <openjpeg.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

typedef struct { const uint8_t *p; size_t n, at; } Bytes;
static OPJ_SIZE_T take(void *into, OPJ_SIZE_T n, void *of) {
  Bytes *b = of;
  if (b->at >= b->n) return (OPJ_SIZE_T)-1;
  if (n > b->n - b->at) n = b->n - b->at;
  memcpy(into, b->p + b->at, n);
  b->at += n;
  return n;
}
static OPJ_OFF_T skip(OPJ_OFF_T n, void *of) {
  Bytes *b = of;
  if (n < 0) return -1;
  size_t by = (size_t)n > b->n - b->at ? b->n - b->at : (size_t)n;
  b->at += by;
  return (OPJ_OFF_T)by;
}
static OPJ_BOOL seek(OPJ_OFF_T n, void *of) {
  Bytes *b = of;
  if (n < 0 || (size_t)n > b->n) return OPJ_FALSE;
  b->at = (size_t)n;
  return OPJ_TRUE;
}
static opj_image_t *decoded(const uint8_t *bytes, size_t len, size_t most, bool indexes) {
  Bytes from = {bytes, len, 0};
  bool boxes = len > 12 && !memcmp(bytes + 4, "jP  ", 4);
  opj_stream_t *s = opj_stream_default_create(OPJ_TRUE);
  opj_codec_t *c = opj_create_decompress(boxes ? OPJ_CODEC_JP2 : OPJ_CODEC_J2K);
  opj_image_t *image = NULL;
  opj_dparameters_t how;
  opj_set_default_decoder_parameters(&how);
  if (indexes) how.flags |= OPJ_DPARAMETERS_IGNORE_PCLR_CMAP_CDEF_FLAG;
  bool done = false;
  if (s && c) {
    opj_stream_set_user_data(s, &from, NULL);
    opj_stream_set_user_data_length(s, len);
    opj_stream_set_read_function(s, take);
    opj_stream_set_skip_function(s, skip);
    opj_stream_set_seek_function(s, seek);
    opj_decoder_set_strict_mode(c, OPJ_FALSE);  // a file that is cut off shows what it has
    if (opj_setup_decoder(c, &how) && opj_read_header(s, c, &image) && image && image->numcomps && image->x1 > image->x0 && image->y1 > image->y0) {
      uint64_t w = image->x1 - image->x0, h = image->y1 - image->y0;
      unsigned halves = 0;
      while ((w >> halves) * (h >> halves) > most || w >> halves > 32767 || h >> halves > 32767) halves++;
      // One with fewer resolutions than that fails here, and is not shown
      done = (!halves || opj_set_decoded_resolution_factor(c, halves)) && opj_decode(c, s, image);
    }
  }
  if (c) opj_destroy_codec(c);
  if (s) opj_stream_destroy(s);
  if (done) return image;
  if (image) opj_image_destroy(image);
  return NULL;
}
static int number(const opj_image_comp_t *c, uint32_t x, uint32_t y, uint32_t w, uint32_t h, int bits) {  // of a pixel of the whole, for components may have fewer
  uint32_t cx = c->w == w ? x : (uint32_t)((uint64_t)x * c->w / w), cy = c->h == h ? y : (uint32_t)((uint64_t)y * c->h / h);
  int64_t v = c->data[(size_t)cy * c->w + cx], top = ((int64_t)1 << c->prec) - 1;
  if (c->sgnd) v += (int64_t)1 << (c->prec - 1);
  v = v < 0 ? 0 : v > top ? top : v;
  if ((int)c->prec == bits) return (int)v;
  return (int)((v * ((1 << bits) - 1) + top / 2) / top);
}
#define MOST(a, b) ((a) < (b) ? (a) : (b))
static uint8_t byte(double v) { return (uint8_t)(v < 0 ? 0 : v > 255 ? 255 : v + .5); }
uint8_t *apx_jp2_numbers(const uint8_t *bytes, size_t len, size_t most, int indexes, int size[2], int *each, int *bits, uint8_t **alpha) {
  *alpha = NULL;
  opj_image_t *i = decoded(bytes, len, most, indexes);
  if (!i) return NULL;
  const opj_image_comp_t *of[32], *clear = NULL;
  int n = 0, want = *each;
  uint32_t w = 0, h = 0;
  bool good = true;
  for (uint32_t k = 0; k < i->numcomps; k++) {
    const opj_image_comp_t *c = &i->comps[k];
    if (!c->data || !c->w || !c->h || !c->prec || c->prec > 31) { good = false; break; }
    if (c->w > w) w = c->w;
    if (c->h > h) h = c->h;
    // One more than is wanted, or two or four of gray or RGB by the colours that the file names, and no word of what the last is: the alpha
    bool last = !c->alpha && k && k + 1 == i->numcomps;
    if (want) last &= (int)k == want;
    else last &= ((i->color_space == OPJ_CLRSPC_GRAY && k == 1) || ((i->color_space == OPJ_CLRSPC_SRGB || i->color_space == OPJ_CLRSPC_SYCC) && k == 3));
    if (c->alpha || last) clear = c;
    else if (n < (want ? MOST(want, 32) : 4)) of[n++] = c;
  }
  if (n == 2 && want != 2) n = 1;
  uint8_t *all = good && n ? malloc((size_t)w * h * (size_t)n) : NULL;
  if (all) {
    *bits = of[0]->prec < 8 && i->color_space != OPJ_CLRSPC_SYCC ? (int)of[0]->prec : 8;
    for (uint32_t y = 0; y < h; y++)
      for (uint32_t x = 0; x < w; x++) {
        uint8_t *to = all + ((size_t)y * w + x) * (size_t)n;
        for (int k = 0; k < n; k++) to[k] = (uint8_t)number(of[k], x, y, w, h, *bits);
        if (i->color_space == OPJ_CLRSPC_SYCC && n == 3) {
          double l = to[0], b = to[1] - 128., r = to[2] - 128.;
          to[0] = byte(l + 1.402 * r), to[1] = byte(l - .344136 * b - .714136 * r), to[2] = byte(l + 1.772 * b);
        }
      }
    if (clear && (*alpha = malloc((size_t)w * h)))
      for (uint32_t y = 0; y < h; y++)
        for (uint32_t x = 0; x < w; x++) (*alpha)[(size_t)y * w + x] = (uint8_t)number(clear, x, y, w, h, 8);
    size[0] = (int)w, size[1] = (int)h, *each = n;
  }
  opj_image_destroy(i);
  return all;
}
