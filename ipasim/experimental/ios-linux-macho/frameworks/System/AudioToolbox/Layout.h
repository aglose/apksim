// The channel layouts of Core Audio's data types, as far as other files need them.
#ifndef APX_LAYOUT_H
#define APX_LAYOUT_H
#include <CoreAudioTypes/CoreAudioTypes.h>
#include <stddef.h>
enum { APX_LAYOUT_HEAD = offsetof(AudioChannelLayout, mChannelDescriptions) };  // a layout without descriptions
static inline size_t ApxLayoutSize(const AudioChannelLayout *l) {  // its bytes; NULL: none
  return !l ? 0 : APX_LAYOUT_HEAD + (l->mNumberChannelDescriptions ? (size_t)l->mNumberChannelDescriptions : 1) * sizeof(AudioChannelDescription);
}
static inline UInt32 ApxLayoutChannels(const AudioChannelLayout *l) {
  if (!l) return 0;
  if (l->mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelDescriptions) return l->mNumberChannelDescriptions;
  if (l->mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelBitmap) return (UInt32)__builtin_popcount(l->mChannelBitmap);
  return AudioChannelLayoutTag_GetNumberOfChannels(l->mChannelLayoutTag);
}
#endif
