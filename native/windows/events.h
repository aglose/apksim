// Shared by the NDK looper and Android code. Layout and flags are Linux x64's.
#pragma once
struct AndroidPoll { int fd; short events, revents; };
int win_poll(struct AndroidPoll *fds, size_t n, int timeout);
int win_pipe(int *fds);
int win_read(int fd, void *buf, size_t n);
int win_write(int fd, const void *buf, size_t n);
int win_close(int fd);
int win_fcntl(int fd, int op, int arg);

#ifdef LOOPER
#define pollfd AndroidPoll
#define poll win_poll
#define nfds_t size_t
#define pipe win_pipe
#define read win_read
#define write win_write
#define close win_close
#define fcntl(...) win_fcntl_optional(__VA_ARGS__, 0)
static inline int win_fcntl_optional(int fd, int op, int arg, ...) { return win_fcntl(fd,op,arg); }
#define F_GETFD 1
#define F_SETFD 2
#define F_GETFL 3
#define F_SETFL 4
#define FD_CLOEXEC 1
#define O_NONBLOCK 2048
#define POLLIN 1
#define POLLOUT 4
#define POLLERR 8
#define POLLHUP 16
#define POLLNVAL 32
#endif
