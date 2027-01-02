#ifndef APX_STRING_H
#define APX_STRING_H
#include <sys/cdefs.h>
#include <sys/types.h>
__BEGIN_DECLS
void *memcpy(void *__restrict, const void *__restrict, size_t), *memmove(void *, const void *, size_t), *memset(void *, int, size_t), *memchr(const void *, int, size_t), *memmem(const void *, size_t, const void *, size_t);
int memcmp(const void *, const void *, size_t), strcmp(const char *, const char *), strncmp(const char *, const char *, size_t), strcasecmp(const char *, const char *), strncasecmp(const char *, const char *, size_t), strcoll(const char *, const char *);
size_t strlen(const char *), strnlen(const char *, size_t), strspn(const char *, const char *), strcspn(const char *, const char *), strlcpy(char *__restrict, const char *__restrict, size_t), strlcat(char *__restrict, const char *__restrict, size_t);
char *strcpy(char *__restrict, const char *__restrict), *strncpy(char *__restrict, const char *__restrict, size_t), *strcat(char *__restrict, const char *__restrict), *strncat(char *__restrict, const char *__restrict, size_t), *strchr(const char *, int), *strrchr(const char *, int), *strstr(const char *, const char *), *strcasestr(const char *, const char *), *strpbrk(const char *, const char *), *strdup(const char *), *strndup(const char *, size_t), *strtok(char *__restrict, const char *__restrict), *strtok_r(char *__restrict, const char *__restrict, char **__restrict), *strsep(char **, const char *), *strerror(int);
void bzero(void *, size_t);
void memset_pattern4(void *, const void *, size_t), memset_pattern8(void *, const void *, size_t), memset_pattern16(void *, const void *, size_t);
char *strnstr(const char *, const char *, size_t), *stpcpy(char *__restrict, const char *__restrict), *stpncpy(char *__restrict, const char *__restrict, size_t), *strsignal(int), *index(const char *, int), *rindex(const char *, int);
size_t strxfrm(char *__restrict, const char *__restrict, size_t);
void *memccpy(void *__restrict, const void *__restrict, int, size_t), bcopy(const void *, void *, size_t), swab(const void *__restrict, void *__restrict, ssize_t);
int strerror_r(int, char *, size_t), memset_s(void *, size_t, int, size_t), timingsafe_bcmp(const void *, const void *, size_t), bcmp(const void *, const void *, size_t);
int ffs(int), ffsl(long), ffsll(long long), fls(int), flsl(long), flsll(long long);
__END_DECLS
#endif
