// See client.h.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "client.h"

enum { TAKES = 10 };            // seconds that the helper has to take a message

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec + (double)t.tv_nsec / 1e9; }
static bool wait_for(int fd, short what, double until)
{
    for (;;) {
        double left = until - now();
        struct pollfd p = { fd, what, 0 };
        int n = poll(&p, 1, left <= 0 ? 0 : left > 1e6 ? 1000000000 : (int)(left * 1000) + 1);
        if (n > 0) return true;
        if (n < 0 && errno != EINTR) return true;       // the call after it says what is wrong
        if (left <= 0) return false;
    }
}
// The first reason counts; what follows from it is not told again.
static void over(ApxWebClient *c, ApxWebState state, const char *format, ...)
{
    if (__atomic_exchange_n(&c->ending, true, __ATOMIC_ACQ_REL)) return;
    va_list v;
    va_start(v, format);
    vsnprintf(c->why, sizeof c->why, format, v);
    va_end(v);
    // what the helper chose must not write in the terminal
    for (char *s = c->why; *s; s++) if ((unsigned char)*s < 32 || *s == 127) *s = '?';
    __atomic_store_n(&c->state, state, __ATOMIC_RELEASE);       // `why` is there by now
}
// The pid is read, signalled and given back under one lock: 0 would be the runner's whole group, and another number a stranger's by then.
static void tell_process(ApxWebClient *c, int sign)
{
    pthread_mutex_lock(&c->process);
    if (c->pid > 0) kill(c->pid, sign);
    pthread_mutex_unlock(&c->process);
}
static bool reap(ApxWebClient *c, double seconds, int *status)
{
    for (double until = now() + seconds;; usleep(2000)) {
        pthread_mutex_lock(&c->process);
        pid_t p = c->pid > 0 ? waitpid(c->pid, status, WNOHANG) : -1;
        bool over = c->pid <= 0 || p == c->pid || (p < 0 && errno != EINTR);
        if (over) c->pid = 0;
        pthread_mutex_unlock(&c->process);
        if (over || now() > until) return over && p > 0;
    }
}
void apxweb_kill(ApxWebClient *c, ApxWebState state, const char *why)
{
    over(c, state, "%s", why);
    // The program is the engine's parent: SIGTERM lets it end all of the engine, and what cannot be ended so gets no mercy
    int status;
    tell_process(c, SIGTERM);
    if (c->fd >= 0) shutdown(c->fd, SHUT_RDWR);
    if (c->pid > 0 && !reap(c, 2, &status) && c->pid > 0) { tell_process(c, SIGKILL); reap(c, 2, &status); }
}
static int ended(ApxWebClient *c)
{
    int s = 0;
    if (c->state != APXWEB_RUNS) return -1;
    if (!reap(c, 3, &s)) { if (c->pid > 0) { apxweb_kill(c, APXWEB_HANGS, "the web engine closed its connection and goes on running"); return -1; } over(c, APXWEB_CRASHED, "the web engine ended"); return -1; }
    int e = WIFEXITED(s) ? WEXITSTATUS(s) : 0;
    if (WIFSIGNALED(s)) over(c, APXWEB_CRASHED, "the web engine crashed: %s", strsignal(WTERMSIG(s)));
    else if (e == 126 || e == 127) over(c, APXWEB_NOT_STARTED, "the web engine's program cannot run here: is the plugin for another processor?");
    else if (e == 70) over(c, APXWEB_CRASHED, "the web engine refused what the runner said");
    else if (e == 71) over(c, APXWEB_NOT_STARTED, "the web engine could not be set up");
    else if (e == 72) over(c, APXWEB_CRASHED, "the web engine gave up: the runner did not read");
    else if (!e && c->asked_to_quit) over(c, APXWEB_HAS_QUIT, "the web engine has quit");
    else over(c, APXWEB_CRASHED, "the web engine ended with status %d", e);
    return -1;
}
static int hostile(ApxWebClient *c, const char *what)
{
    char s[200];
    snprintf(s, sizeof s, "the web engine broke the protocol (%s), and was ended", what);
    apxweb_kill(c, APXWEB_HOSTILE, s);
    return -1;
}

int apxweb_receive(ApxWebClient *c, ApxWebMessage *m, double seconds)
{
    for (double until = now() + seconds;;) {
        if (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) != APXWEB_RUNS) return -1;
        bool known;
        int64_t size = apxweb_check(c->in + c->used, c->n - c->used, 'r', m, &known);
        if (size < 0) return hostile(c, c->n - c->used >= 6 ? apxweb_name(m->op) : "length");
        if (size) { c->used += (size_t)size; if (known) return 1; continue; }
        // The whole of a message at the start of the buffer, which grows as the bytes come and not as the length promises
        if (c->used) { c->n -= c->used; memmove(c->in, c->in + c->used, c->n); c->used = 0; }
        if (c->room - c->n < 65536) {
            size_t room = c->room * 2 + 131072;
            uint8_t *p = realloc(c->in, room);
            if (!p) return hostile(c, "too much at once");
            c->in = p; c->room = room;
        }
        if (!wait_for(c->fd, POLLIN, until)) return 0;
        ssize_t got = recv(c->fd, c->in + c->n, c->room - c->n, MSG_DONTWAIT);      // descriptors that come with it are closed by the kernel
        if (got < 0 && (errno == EAGAIN || errno == EINTR)) continue;
        if (got <= 0) return ended(c);
        c->n += (size_t)got;
    }
}

bool apxweb_send(ApxWebClient *c, ApxWebOut *o, int fd)
{
    bool fine = apxweb_end(o) && c->state == APXWEB_RUNS;
    pthread_mutex_lock(&c->lock);
    if (c->fd < 0) fine = false;
    double until = now() + TAKES;
    for (size_t at = 0; fine && at < o->n;) {
        struct iovec v = { o->p + at, o->n - at };
        union { struct cmsghdr head; char room[CMSG_SPACE(sizeof(int))]; } control = { 0 };
        struct msghdr h = { .msg_iov = &v, .msg_iovlen = 1 };
        if (fd >= 0) {
            h.msg_control = &control; h.msg_controllen = sizeof control;
            control.head = (struct cmsghdr){ .cmsg_level = SOL_SOCKET, .cmsg_type = SCM_RIGHTS, .cmsg_len = CMSG_LEN(sizeof(int)) };
            memcpy(CMSG_DATA(&control.head), &fd, sizeof fd);
        }
        ssize_t n = sendmsg(c->fd, &h, MSG_DONTWAIT | MSG_NOSIGNAL);
        if (n > 0) { at += (size_t)n; fd = -1; until = now() + TAKES; continue; }
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && errno == EAGAIN && c->state == APXWEB_RUNS) { if (wait_for(c->fd, POLLOUT, until)) continue; }
        else { fine = false; break; }                   // its end: apxweb_receive will say how
        over(c, APXWEB_HANGS, "the web engine takes no messages any more");
        tell_process(c, SIGTERM); shutdown(c->fd, SHUT_RDWR);        // apxweb_kill says why not SIGKILL, and does the rest
        fine = false;
    }
    pthread_mutex_unlock(&c->lock);
    free(o->p);
    *o = (ApxWebOut){ 0 };
    return fine;
}
bool apxweb_ping(ApxWebClient *c) { ApxWebOut o = apxweb_begin(APXWEB_PING, 0, ++c->pings); return apxweb_send(c, &o, -1); }

static void put_list(ApxWebOut *o, const char *const *list)
{
    uint32_t n = 0;
    while (list && list[n]) n++;
    apxweb_put_u32(o, n);
    for (uint32_t i = 0; i < n; i++) apxweb_put_text(o, list[i]);
}
bool apxweb_start(ApxWebClient *c, const char *program, const char *const *arguments, const char *user_agent, const char *const *languages,
                  const char *const *schemes, int words, double seconds)
{
    *c = (ApxWebClient){ .fd = -1 };
    pthread_mutex_init(&c->lock, NULL);
    pthread_mutex_init(&c->process, NULL);
    c->room = 65536;
    if (!(c->in = malloc(c->room))) abort();
    int s[2], fault[2];
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, s)) { over(c, APXWEB_NOT_STARTED, "the web engine: no socket: %s", strerror(errno)); return false; }
    if (pipe2(fault, O_CLOEXEC)) { over(c, APXWEB_NOT_STARTED, "the web engine: no pipe: %s", strerror(errno)); close(s[0]); close(s[1]); return false; }
    size_t n = 0;
    while (arguments && arguments[n]) n++;
    const char **argv = calloc(n + 2, sizeof *argv);
    if (!argv) abort();
    argv[0] = program;
    if (n) memcpy(argv + 1, arguments, n * sizeof *argv);
    // Of the environment only what the program reads (launch.c)
    static const char *const names[] = { "TMPDIR", "TZ", "LANG", "APXWEB_DEBUG" };
    char *environment[5] = { NULL };
    for (size_t i = 0, k = 0; i < 4; i++) {
        const char *v = getenv(names[i]);
        if (v && asprintf(&environment[k++], "%s=%s", names[i], v) < 0) abort();
    }
    c->pid = fork();
    if (!c->pid) {              // only what is safe after a fork of a process with threads
        sigset_t none;
        sigemptyset(&none);
        for (int i = 1; i < 32; i++) signal(i, SIG_DFL);
        sigprocmask(SIG_SETMASK, &none, NULL);
        int e;
        // 3 is the socket, 9 the pipe; the runner's other descriptors, open files of the app too, are not the engine's to have
        if (words >= 0 && (dup2(words, 1) < 0 || dup2(words, 2) < 0)) _exit(127);
        int peer = fcntl(s[1], F_DUPFD, 10);
        if (peer < 0 || (e = fcntl(fault[1], F_DUPFD_CLOEXEC, 10)) < 0 || dup2(peer, 3) < 0 || dup3(e, 9, O_CLOEXEC) < 0) _exit(127);
        for (int i = 4; i < 9; i++) close(i);
        if (syscall(SYS_close_range, 10u, ~0u, 0u)) for (int i = 10; i < 4096; i++) close(i);
        execve(program, (char *const *)argv, environment);
        e = errno;
        if (write(9, &e, sizeof e) < 0) {}
        _exit(127);
    }
    int e = 0;
    close(s[1]); close(fault[1]);
    if (c->pid < 0) { over(c, APXWEB_NOT_STARTED, "the web engine: %s", strerror(errno)); c->pid = 0; }
    else if (read(fault[0], &e, sizeof e) == sizeof e) over(c, APXWEB_NOT_STARTED, "%s: %s", program, strerror(e));
    close(fault[0]);
    free(argv);
    for (int i = 0; environment[i]; i++) free(environment[i]);
    c->fd = s[0];
    ApxWebMessage m;
    int got = c->state == APXWEB_RUNS ? apxweb_receive(c, &m, seconds) : -1;
    if (!got) apxweb_kill(c, APXWEB_HANGS, "the web engine did not begin");
    if (got <= 0) { int status; if (c->pid > 0) reap(c, 1, &status); return false; }
    if (m.op != APXWEB_READY) { hostile(c, apxweb_name(m.op)); return false; }
    unsigned api = apxweb_u32(&m.in);
    ApxWebText version = apxweb_text(&m.in);
    snprintf(c->version, sizeof c->version, "%.*s", (int)(version.n < 63 ? version.n : 63), version.p);
    for (char *p = c->version; *p; p++) if ((unsigned char)*p < 32 || *p == 127) *p = '?';
    c->sandbox = apxweb_u32(&m.in);
    if (api != APXWEB_API) {
        char why[160];
        snprintf(why, sizeof why, "the plugin's web engine speaks version %u of the protocol, and the runner %u", api, APXWEB_API);
        apxweb_kill(c, APXWEB_OTHER_API, why);
        return false;
    }
    ApxWebOut o = apxweb_begin(APXWEB_START, 0, 0);
    apxweb_put_u32(&o, APXWEB_API); apxweb_put_text(&o, user_agent); put_list(&o, languages); put_list(&o, schemes);
    // It can have closed at once: nobody receives after a start that failed, so how it ended is told here
    return apxweb_send(c, &o, -1) || ended(c) > 0;
}
void apxweb_stop(ApxWebClient *c, double seconds)
{
    ApxWebOut o = apxweb_begin(APXWEB_QUIT, 0, 0);
    ApxWebMessage m;
    c->asked_to_quit = true;
    if (c->state == APXWEB_RUNS && apxweb_send(c, &o, -1)) for (double until = now() + seconds; until > now() && apxweb_receive(c, &m, until - now()) > 0;) {}
    free(o.p);
    apxweb_kill(c, APXWEB_HANGS, "the web engine did not quit, and was ended");
    pthread_mutex_lock(&c->lock);
    if (c->fd >= 0) close(c->fd);
    c->fd = -1;
    pthread_mutex_unlock(&c->lock);
    free(c->in);
    c->in = NULL; c->used = c->n = c->room = 0;
}

void apxweb_pictures_free(ApxWebPictures *p)
{
    if (p->memory) { munmap(p->memory, p->bytes); close(p->fd); }
    *p = (ApxWebPictures){ .fd = -1, .generation = p->generation };
}
bool apxweb_size(ApxWebClient *c, uint32_t view, ApxWebPictures *p, uint32_t wide, uint32_t high, double scale)
{
    uint64_t bytes = apxweb_picture_bytes(wide, high, scale) * APXWEB_PICTURES;
    if (!bytes) return false;
    apxweb_pictures_free(p);
    int fd = (int)syscall(SYS_memfd_create, "apksim-web", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (fd < 0) return false;
    void *m = ftruncate(fd, (off_t)bytes) || fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_SEAL) ? MAP_FAILED : mmap(NULL, bytes, PROT_READ, MAP_SHARED, fd, 0);
    if (m == MAP_FAILED) { close(fd); return false; }
    *p = (ApxWebPictures){ fd, m, bytes, wide, high, apxweb_pixels(wide, scale), apxweb_pixels(high, scale), p->generation + 1, scale };
    ApxWebOut o = apxweb_begin(APXWEB_SIZE, view, 0);
    apxweb_put_u32(&o, wide); apxweb_put_u32(&o, high); apxweb_put_f64(&o, scale); apxweb_put_u32(&o, p->generation); apxweb_put_u64(&o, bytes);
    return apxweb_send(c, &o, fd);
}
bool apxweb_frame(ApxWebClient *c, const ApxWebPictures *p, ApxWebMessage *m, ApxWebFrame *f)
{
    uint32_t index = apxweb_u32(&m->in), generation = apxweb_u32(&m->in), w = apxweb_u32(&m->in), h = apxweb_u32(&m->in);
    *f = (ApxWebFrame){ index, apxweb_u32(&m->in), 0, 0, 0, 0, NULL };
    f->y = apxweb_u32(&m->in); f->width = apxweb_u32(&m->in); f->height = apxweb_u32(&m->in); f->sequence = apxweb_u64(&m->in);
    if (!p->memory || generation != p->generation) return false;
    if (index >= APXWEB_PICTURES || w != p->width || h != p->height || f->x > w || f->width > w - f->x || f->y > h || f->height > h - f->y) { hostile(c, "FRAME"); return false; }
    f->pixels = p->memory + (size_t)w * h * 4 * index;
    return true;
}
