#ifndef APX_GLOB_H
#define APX_GLOB_H
#include <sys/types.h>
#include <sys/cdefs.h>
struct dirent;
struct stat;
typedef struct {
  size_t gl_pathc; int gl_matchc; size_t gl_offs; int gl_flags; char **gl_pathv;
  int (*gl_errfunc)(const char *, int);
  void (*gl_closedir)(void *);
  struct dirent *(*gl_readdir)(void *);
  void *(*gl_opendir)(const char *);
  int (*gl_lstat)(const char *, struct stat *), (*gl_stat)(const char *, struct stat *);
} glob_t;
#define GLOB_APPEND 0x1
#define GLOB_DOOFFS 0x2
#define GLOB_ERR 0x4
#define GLOB_MARK 0x8
#define GLOB_NOCHECK 0x10
#define GLOB_NOSORT 0x20
#define GLOB_ALTDIRFUNC 0x40
#define GLOB_BRACE 0x80
#define GLOB_TILDE 0x800
#define GLOB_NOSPACE (-1)
#define GLOB_ABORTED (-2)
#define GLOB_NOMATCH (-3)
__BEGIN_DECLS
int glob(const char *, int, int (*)(const char *, int), glob_t *);
void globfree(glob_t *);
__END_DECLS
#endif
