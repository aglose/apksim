#ifndef APX_UNISTD_H
#define APX_UNISTD_H
#include <sys/cdefs.h>
#include <sys/types.h>
#define STDIN_FILENO 0
#define STDOUT_FILENO 1
#define STDERR_FILENO 2
#define F_OK 0
#define X_OK 1
#define W_OK 2
#define R_OK 4
#ifndef SEEK_SET
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#endif
#define _SC_ARG_MAX 1
#define _SC_CLK_TCK 3
#define _SC_OPEN_MAX 5
#define _PC_PATH_MAX 5
#define _SC_PAGESIZE 29
#define _SC_PAGE_SIZE 29
#define _SC_NPROCESSORS_CONF 57
#define _SC_NPROCESSORS_ONLN 58
#define _SC_GETPW_R_SIZE_MAX 71
#define _SC_PHYS_PAGES 200
#define _CS_DARWIN_USER_DIR 65536
#define _CS_DARWIN_USER_TEMP_DIR 65537
#define _CS_DARWIN_USER_CACHE_DIR 65538
#define _POSIX_THREADS 200112L
#define _POSIX_TIMERS (-1)
__BEGIN_DECLS
int close(int), unlink(const char *), rmdir(const char *), access(const char *, int), usleep(useconds_t), fsync(int), ftruncate(int, off_t), chdir(const char *), isatty(int), gethostname(char *, size_t);
unsigned sleep(unsigned);
ssize_t read(int, void *, size_t), write(int, const void *, size_t), pread(int, void *, size_t, off_t), pwrite(int, const void *, size_t, off_t);
off_t lseek(int, off_t, int);
pid_t getpid(void), getppid(void);
uid_t getuid(void);
char *getcwd(char *, size_t);
void _exit(int) __attribute__((noreturn));
int dup(int), dup2(int, int), pipe(int *), link(const char *, const char *), symlink(const char *, const char *), truncate(const char *, off_t), fchdir(int), chown(const char *, uid_t, gid_t), fchown(int, uid_t, gid_t), lchown(const char *, uid_t, gid_t), unlinkat(int, const char *, int), getpagesize(void), issetugid(void), renamex_np(const char *, const char *, unsigned), renameatx_np(int, const char *, int, const char *, unsigned), execv(const char *, char *const *), execve(const char *, char *const *, char *const *), execvp(const char *, char *const *);
ssize_t readlink(const char *__restrict, char *__restrict, size_t);
long sysconf(int), pathconf(const char *, int);
size_t confstr(int, char *, size_t);
uid_t geteuid(void);
gid_t getgid(void), getegid(void);
pid_t fork(void), getpgrp(void), setsid(void), getsid(pid_t), getpgid(pid_t);
void sync(void);
__END_DECLS
#endif
