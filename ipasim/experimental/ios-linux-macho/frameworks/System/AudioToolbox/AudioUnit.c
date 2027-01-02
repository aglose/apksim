#include <AudioToolbox/AudioToolbox.h>
#include "apx.h"

AudioComponent AudioComponentFindNext(AudioComponent after, const AudioComponentDescription *wanted) {
  apx_gap("AudioToolbox: audio units");
  return NULL;
}
// Nothing below gets anything that AudioComponentFindNext gave out.
OSStatus AudioComponentInstanceNew(AudioComponent component, AudioComponentInstance *out) {
  if (out) *out = NULL;
  return kAudio_ParamError;
}
OSStatus AudioComponentInstanceDispose(AudioComponentInstance u) { return kAudio_ParamError; }
OSStatus AudioUnitInitialize(AudioUnit u) { return kAudio_ParamError; }
OSStatus AudioUnitUninitialize(AudioUnit u) { return kAudio_ParamError; }
OSStatus AudioUnitGetProperty(AudioUnit u, AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, void *data, UInt32 *size) { return kAudio_ParamError; }
OSStatus AudioUnitSetProperty(AudioUnit u, AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, const void *data, UInt32 size) { return kAudio_ParamError; }
OSStatus AudioUnitRender(AudioUnit u, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *data) { return kAudio_ParamError; }
OSStatus AudioOutputUnitStart(AudioUnit u) { return kAudio_ParamError; }
OSStatus AudioOutputUnitStop(AudioUnit u) { return kAudio_ParamError; }
