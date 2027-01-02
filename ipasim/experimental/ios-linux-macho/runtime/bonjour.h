// Services that apps publish on this machine: a file for each in STATE/bonjour, which only runners with the same --state read. Nothing goes
// to the network. The runner that made a file holds a lock on it, so what is left of one that crashed is known, and removed by the next.
#ifndef APX_BONJOUR_H
#define APX_BONJOUR_H
#include <stddef.h>
// type as in "_chat._tcp". name: up to 63 bytes, changed to "name (2)" and so on when it is taken and `rename` says so; `actual` gets it.
// A handle above 0; -1: the name is taken; -2: it cannot be written, or a bad name or type.
int apx_bonjour_publish(const char *name, const char *type, int port, const void *txt, size_t txt_len, int rename, char actual[256]);
void apx_bonjour_set_txt(int handle, const void *txt, size_t txt_len);
void apx_bonjour_unpublish(int handle);
// A line for each live service of the type (NULL: of all), sorted: name, type and TXT record in hexadecimal, and the port, with tabs between. free() it.
char *apx_bonjour_list(const char *type);
// A descriptor that can be read when the list may have changed: drain it and look again. -1: it cannot be watched. The end of a runner is told
// a moment before its lock is gone, so look a tenth of a second later.
int apx_bonjour_watch(void);
#endif
