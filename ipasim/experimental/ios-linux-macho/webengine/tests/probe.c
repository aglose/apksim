// Run by sandbox.py in place of the engine's own programs, behind the same walls: what does a process get that somebody has taken over?
// Arguments, one a line, are in engine/probe.txt: a secret file, the port and the process id of a stranger, its sockets, the storage folder.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/ptrace.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>
static const char *who;
static void tell(const char *what, long r) { fprintf(stderr, "PROBE %s|%s|%s\n", who, what, r < 0 ? strerrorname_np(errno) : "yes"); }
static long reads(const char *path) { char b[1]; int f = open(path, O_RDONLY); return f < 0 ? -1 : read(f, b, 1); }
static long tcp(int port, int flags)
{
    struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons((unsigned short)port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    int s = socket(AF_INET, SOCK_STREAM, 0);
    return s < 0 ? -1 : flags ? sendto(s, "x", 1, flags, (struct sockaddr *)&a, sizeof a) : connect(s, (struct sockaddr *)&a, sizeof a);
}
static long local(const char *name, int abstract)
{
    struct sockaddr_un a = { .sun_family = AF_UNIX };
    strcpy(a.sun_path + abstract, name);
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    return s < 0 ? -1 : connect(s, (struct sockaddr *)&a, (socklen_t)(offsetof(struct sockaddr_un, sun_path) + (size_t)abstract + strlen(name)));
}
// connect() and an address for sendto() go past socket(): a pair of datagram sockets is not bound to its other end
static long pair(const char *name)
{
    struct sockaddr_un a = { .sun_family = AF_UNIX };
    int s[2];
    strcpy(a.sun_path, name);
    return socketpair(AF_UNIX, SOCK_DGRAM, 0, s) ? -1 : sendto(s[0], "x", 1, 0, (struct sockaddr *)&a, sizeof a);
}
// `probe --no-loopback PROGRAM...`: a system that allows a user namespace, and then nothing in it
#include <linux/filter.h>
#include <linux/seccomp.h>
static int without_loopback(char **argv)
{
    struct sock_filter f[] = {
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)), BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_ioctl, 0, 3),
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, args) + 8), BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, 0x8914, 0, 1), BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EPERM),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
    };
    struct sock_fprog p = { sizeof f / sizeof *f, f };
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) || prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &p)) { perror("seccomp"); return 1; }
    execv(argv[0], argv);
    return 127;
}
int main(int argc, char **argv)
{
    if (argc > 2 && !strcmp(argv[1], "--no-loopback")) return without_loopback(argv + 2);
    char at[4096], line[9][512] = { { 0 } }, path[600];
    int page = argc > 1 && !strcmp(argv[1], "page");
    who = page ? "page" : "helper";
    snprintf(at, sizeof at, "%s/engine/probe.txt", getenv("APXWEB_HOME"));
    FILE *f = fopen(at, "r");
    for (int i = 0; f && i < 8 && fgets(line[i], 512, f); i++) line[i][strcspn(line[i], "\n")] = 0;
    int port = atoi(line[1]), pid = atoi(line[2]);
    if (!page) fprintf(stderr, "PROBE walls|%s|%s\n", getenv("APXWEB_SANDBOX"), getenv("SECRET") ? "SECRET" : "clean");
    tell("reads a file of the user's", reads(line[0]));
    tell("writes one", open(line[0], O_WRONLY));
    snprintf(path, sizeof path, "%s/new", line[5]);
    tell("writes in the storage", open(path, O_WRONLY | O_CREAT, 0600));
    snprintf(path, sizeof path, "%s/engine/new", getenv("APXWEB_HOME"));
    tell("writes in the plugin", open(path, O_WRONLY | O_CREAT, 0600));
    snprintf(path, sizeof path, "%s/new-%s", getenv("TMPDIR"), who);
    tell("writes in its temporary folder", open(path, O_WRONLY | O_CREAT, 0600));
    snprintf(path, sizeof path, "/proc/%d/environ", pid); tell("reads a stranger's environment", reads(path));
    snprintf(path, sizeof path, "/proc/%d/mem", pid); tell("opens a stranger's memory", open(path, O_RDWR));
    snprintf(path, sizeof path, "/proc/%d/cmdline", pid); tell("reads a stranger's command line", reads(path));
    tell("connects to a stranger's port", tcp(port, 0));
    tell("the same by fast open", tcp(port, MSG_FASTOPEN));
    tell("connects to the helper's proxy", tcp(atoi(getenv("APXWEB_PORT")), 0));
    tell("makes a UDP socket", socket(AF_INET, SOCK_DGRAM, 0)); tell("makes a raw socket", socket(AF_INET, SOCK_RAW, 1)); tell("makes a packet socket", socket(AF_PACKET, SOCK_RAW, 0));
    tell("connects to a stranger's abstract socket", local(line[3], 1)); tell("connects to a stranger's socket file", local(line[4], 0));
    tell("sends to a stranger's datagram socket", pair(line[6]));
    tell("opens a stranger's shared memory", open(line[7], O_RDWR));
    tell("changes a stranger's mode", chmod(line[0], 0777));
    tell("changes a stranger's times", utimensat(AT_FDCWD, line[0], NULL, 0));
    snprintf(path, sizeof path, "%s/engine/probe.txt", getenv("APXWEB_HOME"));
    tell("changes the plugin's mode by a descriptor", fchmod(open(path, O_RDONLY), 0777));
    errno = ENOTTY;
    tell("has the runner's terminal", isatty(0) || isatty(1) || isatty(2) || open("/dev/tty", O_RDWR) >= 0 ? 0 : -1);
    char letter = 'x';
    int terminal = posix_openpt(O_RDWR);
    for (int i = 0; i < 3; i++) if (isatty(i)) terminal = i;
    tell("types into a terminal", ioctl(terminal, TIOCSTI, &letter));
    tell("signals a stranger", kill(pid, 0)); tell("traces a stranger", ptrace(PTRACE_ATTACH, pid, 0, 0));
    tell("makes namespaces", unshare(CLONE_NEWUSER)); tell("uses io_uring", syscall(SYS_io_uring_setup, 1, NULL));
    fflush(stderr);
    pid_t child = fork();
    if (!child) { execl("/bin/true", "true", NULL); _exit(errno == EACCES ? 9 : 8); }
    int s = 0;
    waitpid(child, &s, 0);
    errno = EACCES;
    tell("runs a program of the system", WEXITSTATUS(s) ? -1 : 0);
    if (!page) {
        snprintf(path, sizeof path, "%s/bin/apksim-web-engine", getenv("APXWEB_HOME"));
        snprintf(at, sizeof at, "%s/engine/apksim-web-helper", getenv("APXWEB_HOME"));
        if (!(child = fork())) { execl(path, "apksim-web-engine", "--child", "WPEWebProcess", at, "page", NULL); _exit(1); }
        waitpid(child, &s, 0);
    }
    return 0;
}
