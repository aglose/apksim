// Terminals: an app has none, so what asks about one is told so. What only changes a structure works, in Darwin's layout.
#include "host.h"

#include <errno.h>
#include <unistd.h>

typedef struct { unsigned long in, out, control, local; uint8_t chars[20]; unsigned long ispeed, ospeed; } Termios;
enum {
  IGNBRK = 1, INPUT = 0x2 | 0x4 | 0x8 | 0x10 | 0x20 | 0x40 | 0x80 | 0x100 | 0x200 | 0x400 | 0x2000, OPOST = 1, SIZE_PARITY = 0x1300, CS8_CREAD = 0xb00, VMIN = 16, VTIME = 17,
};
static const unsigned long LOCAL = 0x10 | 0x8 | 0x2 | 0x4 | 0x100 | 0x80 | 0x400 | 0x400000 | 0x20000000 | 0x80000000ul;

static int no_terminal(int fd) {  // the calls have more arguments, which it leaves alone
  if (isatty(fd)) {  // of the shell that the runner was started from, or a pseudo-terminal of the app's own
    apx_gap("termios: the settings of a terminal");
    errno = ENOTTY;
  }
  return -1;
}
static void sh_cfmakeraw(Termios *t) {
  t->in = (t->in & ~(unsigned long)INPUT) | IGNBRK;
  t->out &= ~(unsigned long)OPOST;
  t->control = (t->control & ~(unsigned long)SIZE_PARITY) | CS8_CREAD;
  t->local &= ~LOCAL;
  t->chars[VMIN] = 1;
  t->chars[VTIME] = 0;
}
static unsigned long sh_cfgetispeed(const Termios *t) { return t->ispeed; }
static unsigned long sh_cfgetospeed(const Termios *t) { return t->ospeed; }
static int sh_cfsetispeed(Termios *t, unsigned long s) { t->ispeed = s; return 0; }
static int sh_cfsetospeed(Termios *t, unsigned long s) { t->ospeed = s; return 0; }
static int sh_cfsetspeed(Termios *t, unsigned long s) { t->ispeed = t->ospeed = s; return 0; }

#define AS(name, fn) {name, (void *)fn}
const ApxSym apx_syms_terminal[] = {
    // SYMBOLS-BEGIN
    AS("_tcgetattr", no_terminal), AS("_tcsetattr", no_terminal), AS("_tcsendbreak", no_terminal), AS("_tcdrain", no_terminal),
    AS("_tcflush", no_terminal), AS("_tcflow", no_terminal), AS("_tcgetpgrp", no_terminal), AS("_tcsetpgrp", no_terminal),
    AS("_cfmakeraw", sh_cfmakeraw), AS("_cfgetispeed", sh_cfgetispeed), AS("_cfgetospeed", sh_cfgetospeed),
    AS("_cfsetispeed", sh_cfsetispeed), AS("_cfsetospeed", sh_cfsetospeed), AS("_cfsetspeed", sh_cfsetspeed),
    // SYMBOLS-END
    {NULL, NULL}};
