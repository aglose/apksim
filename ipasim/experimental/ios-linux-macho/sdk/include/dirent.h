#ifndef APX_DIRENT_H
#define APX_DIRENT_H
#include <sys/cdefs.h>
#include <sys/types.h>
#define DT_FIFO 1
#define DT_CHR 2
#define DT_DIR 4
#define DT_BLK 6
#define DT_REG 8
#define DT_LNK 10
#define DT_SOCK 12
struct dirent { ino_t d_ino; uint64_t d_seekoff; uint16_t d_reclen, d_namlen; uint8_t d_type; char d_name[1024]; };
typedef struct __apx_DIR DIR;
#define DT_UNKNOWN 0
#define MAXNAMLEN 255
__BEGIN_DECLS
DIR *opendir(const char *);
struct dirent *readdir(DIR *);
int closedir(DIR *);
DIR *fdopendir(int);
int readdir_r(DIR *, struct dirent *, struct dirent **), dirfd(DIR *), scandir(const char *, struct dirent ***, int (*)(const struct dirent *), int (*)(const struct dirent **, const struct dirent **)), alphasort(const struct dirent **, const struct dirent **);
void rewinddir(DIR *), seekdir(DIR *, long);
long telldir(DIR *);
__END_DECLS
#endif
