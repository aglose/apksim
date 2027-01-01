#ifndef APX_SYS_FILE_H
#define APX_SYS_FILE_H
#include <sys/cdefs.h>
#include <sys/types.h>
#include <fcntl.h>
#define LOCK_SH 1
#define LOCK_EX 2
#define LOCK_NB 4
#define LOCK_UN 8
__BEGIN_DECLS
int flock(int, int);
__END_DECLS
#endif
