#ifndef APX_AUDIOCONVERTER_PRIVATE_H
#define APX_AUDIOCONVERTER_PRIVATE_H
#include <AudioToolbox/AudioConverter.h>
#include <stdbool.h>
void ApxConverterSetMean(AudioConverterRef c, bool mean);  // AVAudioConverter's downmix
#endif
