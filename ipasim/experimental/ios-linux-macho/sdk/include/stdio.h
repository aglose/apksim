#ifndef APX_STDIO_H
#define APX_STDIO_H
#include <stdarg.h>
#include <sys/cdefs.h>
#include <sys/types.h>
// Of the size that it has on iOS. Only the C library looks inside.
typedef struct __sFILE { void *apx_opaque[19]; } FILE;
typedef long long fpos_t;
#define EOF (-1)
#define BUFSIZ 1024
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define _IOFBF 0
#define _IOLBF 1
#define _IONBF 2
#define FILENAME_MAX 1024
#define FOPEN_MAX 20
#define L_tmpnam 1024
#define TMP_MAX 308915776
__BEGIN_DECLS
extern FILE *__stdinp, *__stdoutp, *__stderrp;
#define stdin __stdinp
#define stdout __stdoutp
#define stderr __stderrp
int printf(const char *__restrict, ...) __attribute__((format(printf, 1, 2)));
int fprintf(FILE *__restrict, const char *__restrict, ...) __attribute__((format(printf, 2, 3)));
int sprintf(char *__restrict, const char *__restrict, ...) __attribute__((format(printf, 2, 3)));
int snprintf(char *__restrict, size_t, const char *__restrict, ...) __attribute__((format(printf, 3, 4)));
int asprintf(char **__restrict, const char *__restrict, ...) __attribute__((format(printf, 2, 3)));
int sscanf(const char *__restrict, const char *__restrict, ...);
int vprintf(const char *__restrict, va_list), vfprintf(FILE *__restrict, const char *__restrict, va_list);
int vsprintf(char *__restrict, const char *__restrict, va_list), vsnprintf(char *__restrict, size_t, const char *__restrict, va_list);
int vasprintf(char **__restrict, const char *__restrict, va_list);
int puts(const char *), putchar(int), fputs(const char *__restrict, FILE *__restrict), fputc(int, FILE *), putc(int, FILE *);
FILE *fopen(const char *__restrict, const char *__restrict), *fdopen(int, const char *);
int fclose(FILE *), fflush(FILE *), feof(FILE *), ferror(FILE *), fseek(FILE *, long, int), fgetc(FILE *), getc(FILE *), ungetc(int, FILE *), fileno(FILE *);
long ftell(FILE *);
void rewind(FILE *), perror(const char *);
size_t fread(void *__restrict, size_t, size_t, FILE *__restrict), fwrite(const void *__restrict, size_t, size_t, FILE *__restrict);
char *fgets(char *__restrict, int, FILE *__restrict);
int remove(const char *), rename(const char *, const char *);
char *tmpnam(char *);
int vscanf(const char *__restrict, va_list), scanf(const char *__restrict, ...), fscanf(FILE *__restrict, const char *__restrict, ...), vsscanf(const char *__restrict, const char *__restrict, va_list), vfscanf(FILE *__restrict, const char *__restrict, va_list), dprintf(int, const char *__restrict, ...) __attribute__((format(printf, 2, 3))), vdprintf(int, const char *__restrict, va_list);
int getchar(void), fseeko(FILE *, off_t, int), fgetpos(FILE *__restrict, fpos_t *__restrict), fsetpos(FILE *, const fpos_t *), setvbuf(FILE *__restrict, char *__restrict, int, size_t), fpurge(FILE *), getc_unlocked(FILE *), putc_unlocked(int, FILE *), renameat(int, const char *, int, const char *);
off_t ftello(FILE *);
ssize_t getline(char **__restrict, size_t *__restrict, FILE *__restrict), getdelim(char **__restrict, size_t *__restrict, int, FILE *__restrict);
FILE *freopen(const char *__restrict, const char *__restrict, FILE *__restrict), *tmpfile(void), *fmemopen(void *__restrict, size_t, const char *__restrict), *open_memstream(char **, size_t *), *popen(const char *, const char *);
int pclose(FILE *);
char *fgetln(FILE *, size_t *);
void clearerr(FILE *), setbuf(FILE *__restrict, char *__restrict), setlinebuf(FILE *), flockfile(FILE *), funlockfile(FILE *);
__END_DECLS
#endif
