// The decoders of films and sounds: the plugin with the capability media-decoder (PLUGINS.md), opened when a film first needs one.
#include "host.h"
#include "media_decoder.h"
#include "plugin.h"

#include <dlfcn.h>

_Static_assert((int)APX_MEDIA_DECODER_VERSION == (int)APX_API_MEDIA_DECODER, "one number for plugin.h and media_decoder.h");
static const ApxMediaDecoder *table;
static void open_it(void) {
  void *lib = apx_plugin_open(APX_CAP_MEDIA_DECODER, APX_API_MEDIA_DECODER);
  if (!lib) return;
  ApxMediaDecoderEntry entry = (ApxMediaDecoderEntry)dlsym(lib, APX_MEDIA_DECODER_ENTRY);
  const ApxMediaDecoder *t = entry ? entry(APX_MEDIA_DECODER_VERSION) : NULL;
  if (!t || t->version != APX_MEDIA_DECODER_VERSION) {
    apx_gap("decoders for video and sound (the plugin has not the functions of media_decoder.h)");
    return;
  }
  fprintf(stderr, "[apksim] decoders: %s\n", t->about);
  table = t;
}
const ApxMediaDecoder *apx_media_decoder(void) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, open_it);
  return table;
}

// Playback is opt-in. Only the decoder's worker thread touches its ALSA handle.
// Never wait for a stalled sink indefinitely, including during a seek or shutdown.
#include <alsa/asoundlib.h>
void *apx_sound_open(void) {
  snd_pcm_t *pcm = NULL;
  int rc = snd_pcm_open(&pcm, "default", SND_PCM_STREAM_PLAYBACK, SND_PCM_NONBLOCK);
  if (rc >= 0) rc = snd_pcm_set_params(pcm, SND_PCM_FORMAT_S16_LE, SND_PCM_ACCESS_RW_INTERLEAVED, 2, 48000, 1, 60000);
  if (rc >= 0) return pcm;
  if (pcm) snd_pcm_close(pcm);
  fprintf(stderr, "[apksim] audio: %s\n", snd_strerror(rc));
  apx_gap("AVPlayer: cannot open the default ALSA output");
  return NULL;
}
int apx_sound_write(void *pcm, const int16_t *samples, int frames) {
  int written = 0;
  for (int tries = 0; written < frames && tries < 16; tries++) {
    long n = snd_pcm_writei(pcm, samples + 2 * written, frames - written);
    if (n > 0) written += (int)n;
    else if (n == -EAGAIN || !n) snd_pcm_wait(pcm, 10);
    else if (n != -EINTR && (n != -EPIPE || snd_pcm_prepare(pcm) < 0)) break;
  }
  if (written < frames) apx_gap("AVPlayer: ALSA output stopped accepting samples");
  return written == frames;
}
void apx_sound_close(void *pcm, int finished) {
  if (finished) {
    for (int i = 0; i < 10 && snd_pcm_drain(pcm) == -EAGAIN; i++) snd_pcm_wait(pcm, 10);
  } else snd_pcm_drop(pcm);
  snd_pcm_close(pcm);
}
