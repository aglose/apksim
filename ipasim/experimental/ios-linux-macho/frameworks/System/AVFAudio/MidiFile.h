// Standard MIDI Files (the MIDI Association's "Standard MIDI Files 1.0"). Plain C over bytes, so that tests/resources.py can run it alone with damaged ones.
#ifndef APX_MIDIFILE_H
#define APX_MIDIFILE_H
#include <stddef.h>
#include <stdint.h>
typedef struct {
  uint32_t tick;       // from the beginning of the track
  uint32_t track;      // number of the chunk
  uint8_t status;      // 0x80 to 0xEF; 0xF0 and 0xF7: system exclusive; 0xFF: meta, whose type is `a`
  uint8_t a, b;
  const uint8_t *data; // of the last two kinds, in the file
  uint32_t size;
} ApxMidiEvent;
typedef struct {
  int format, tracks;
  int division;        // ticks of a quarter note; 0: time does not depend on the tempo
  double ticks;        // then so many in a second
  ApxMidiEvent *events;
  size_t count;
} ApxMidiFile;
int ApxMidiRead(const uint8_t *bytes, size_t size, ApxMidiFile *out);  // 0: fine; 1: it is none, or is damaged from the beginning; 2: no memory
void ApxMidiEnd(ApxMidiFile *f);
#endif
