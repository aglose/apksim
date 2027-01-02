#ifndef APX_SYS_STAT_H
#define APX_SYS_STAT_H
#include <sys/_s_ifmt.h>
#include <time.h>
struct stat {
  dev_t st_dev; mode_t st_mode; uint16_t st_nlink; ino_t st_ino; uid_t st_uid; gid_t st_gid; dev_t st_rdev;
  struct timespec st_atimespec, st_mtimespec, st_ctimespec, st_birthtimespec;
  off_t st_size; int64_t st_blocks; int32_t st_blksize; uint32_t st_flags, st_gen; int32_t st_lspare; int64_t st_qspare[2];
};
#define st_mtime st_mtimespec.tv_sec
#define S_ISDIR(m) (((m) & S_IFMT) == S_IFDIR)
#define S_ISREG(m) (((m) & S_IFMT) == S_IFREG)
#define S_ISLNK(m) (((m) & S_IFMT) == S_IFLNK)
#define st_atime st_atimespec.tv_sec
#define st_ctime st_ctimespec.tv_sec
#define st_birthtime st_birthtimespec.tv_sec
#define S_ISFIFO(m) (((m) & S_IFMT) == S_IFIFO)
#define S_ISCHR(m) (((m) & S_IFMT) == S_IFCHR)
#define S_ISSOCK(m) (((m) & S_IFMT) == S_IFSOCK)
#define S_ISBLK(m) (((m) & S_IFMT) == S_IFBLK)
#define UTIME_NOW (-1)
#define UTIME_OMIT (-2)
__BEGIN_DECLS
int stat(const char *__restrict, struct stat *__restrict), lstat(const char *__restrict, struct stat *__restrict), fstat(int, struct stat *);
int mkdir(const char *, mode_t), chmod(const char *, mode_t);
int fstatat(int, const char *, struct stat *, int), fchmod(int, mode_t), fchmodat(int, const char *, mode_t, int), mkdirat(int, const char *, mode_t), futimens(int, const struct timespec *), utimensat(int, const char *, const struct timespec *, int), chflags(const char *, unsigned);
mode_t umask(mode_t);
__END_DECLS
#endif
