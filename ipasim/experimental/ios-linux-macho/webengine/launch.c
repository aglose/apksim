// The plugin's program: bin/apksim-web-engine [--storage DIR] [--read DIR]..., with the runner's socket as descriptor 3 (protocol.h).
//
// Static, because the C library that WPE needs is newer than the runner's image has. It starts everything else with the loader and the libraries
// of its own folder (engine/), so nothing of the system's is used but the fonts. It also builds the walls, which need no privileges:
//   Landlock   files: only the plugin (reading), the fonts and some of /etc, the storage folder and a temporary folder; TCP: only to the port of
//              the helper's own proxy; no signals to, and no abstract sockets of, processes outside
//   seccomp    no sockets but TCP and local ones; no ptrace, io_uring, namespaces, keys, mounts and the like
//   a network namespace of its own where that is allowed (not in an ordinary container)
// The page's process gets less still: no storage, no sockets at all. What could not be had is told in READY, not hidden.
// It stays as the parent: it ends every process of the engine and removes the temporary folder when the helper ends or the runner is gone.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <limits.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/landlock.h>
#include <linux/seccomp.h>
#include <net/if.h>
#include <poll.h>
#include <sched.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>
#include "protocol.h"

#ifdef __x86_64__
#define LOADER "ld-linux-x86-64.so.2"
#define AUDIT AUDIT_ARCH_X86_64
#else
#define LOADER "ld-linux-aarch64.so.1"
#define AUDIT AUDIT_ARCH_AARCH64
#endif
enum { PROXY_FD = 4 };      // the helper's listening socket: opened here, as its port must be known before the walls are closed

static char home[PATH_MAX - 64], temporary[PATH_MAX - 64];

static _Noreturn void stop(const char *what)
{
    fprintf(stderr, "apksim-web-engine: %s: %s\n", what, strerror(errno));
    _exit(71);
}
static const char *in_home(const char *name)
{
    static char p[4][PATH_MAX];
    static int i;
    i = (i + 1) % 4;
    snprintf(p[i], sizeof p[i], "%s/%s", home, name);
    return p[i];
}

// --- Landlock ---
#define READ_FILES (LANDLOCK_ACCESS_FS_READ_FILE | LANDLOCK_ACCESS_FS_READ_DIR)
#define ALL_FILES_1 ((LANDLOCK_ACCESS_FS_MAKE_SYM << 1) - 1)
#ifndef LANDLOCK_SCOPE_SIGNAL
#error "this needs the kernel headers of packages.lock"
#endif
static uint64_t handled;

static int rules(int abi, bool tcp)
{
    struct landlock_ruleset_attr a = { .handled_access_fs = ALL_FILES_1 };
    if (abi >= 2) a.handled_access_fs |= LANDLOCK_ACCESS_FS_REFER;
    if (abi >= 3) a.handled_access_fs |= LANDLOCK_ACCESS_FS_TRUNCATE;
    if (abi >= 5) a.handled_access_fs |= LANDLOCK_ACCESS_FS_IOCTL_DEV;
    if (abi >= 4 && tcp) a.handled_access_net = LANDLOCK_ACCESS_NET_BIND_TCP | LANDLOCK_ACCESS_NET_CONNECT_TCP;
    if (abi >= 6) a.scoped = LANDLOCK_SCOPE_SIGNAL | LANDLOCK_SCOPE_ABSTRACT_UNIX_SOCKET;
    handled = a.handled_access_fs;
    size_t size = abi >= 6 ? sizeof a : abi >= 4 ? offsetof(struct landlock_ruleset_attr, scoped) : offsetof(struct landlock_ruleset_attr, handled_access_net);
    return (int)syscall(SYS_landlock_create_ruleset, &a, size, 0);
}
static void allow(int set, const char *path, uint64_t what)
{
    struct landlock_path_beneath_attr a = { .parent_fd = open(path, O_PATH | O_CLOEXEC) };
    struct stat s;
    if (a.parent_fd < 0) return;        // what is not there needs no permission
    if (!fstat(a.parent_fd, &s) && !S_ISDIR(s.st_mode))
        what &= LANDLOCK_ACCESS_FS_READ_FILE | LANDLOCK_ACCESS_FS_WRITE_FILE | LANDLOCK_ACCESS_FS_EXECUTE | LANDLOCK_ACCESS_FS_TRUNCATE | LANDLOCK_ACCESS_FS_IOCTL_DEV;
    a.allowed_access = what & handled;
    if (syscall(SYS_landlock_add_rule, set, LANDLOCK_RULE_PATH_BENEATH, &a, 0)) stop(path);
    close(a.parent_fd);
}
static void allow_common(int set)
{
    static const char *const etc[] = { "/etc/localtime", "/etc/timezone", "/etc/fonts", "/etc/passwd", "/etc/nsswitch.conf", "/usr/share/zoneinfo", "/usr/share/fonts",
                                       "/usr/local/share/fonts", "/proc", "/sys/devices/system/cpu", "/sys/fs/cgroup", "/dev/urandom", "/dev/random", "/dev/zero" };
    allow(set, home, READ_FILES | LANDLOCK_ACCESS_FS_EXECUTE);
    for (size_t i = 0; i < sizeof etc / sizeof *etc; i++) allow(set, etc[i], READ_FILES);
    allow(set, "/dev/null", READ_FILES | LANDLOCK_ACCESS_FS_WRITE_FILE);
    allow(set, temporary, ~0ull);
    // not /dev/shm, where everybody's shared memory is: the engine takes its own by memfd_create
}

// --- seccomp ---
static bool filter(bool sockets)
{
#define ARG(n) (offsetof(struct seccomp_data, args) + 8 * (n))
#define LOAD(o) BPF_STMT(BPF_LD | BPF_W | BPF_ABS, (o))
#define IF(k, yes, no) BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (k), (yes), (no))
#define ANY(k, yes, no) BPF_JUMP(BPF_JMP | BPF_JSET | BPF_K, (k), (yes), (no))
#define DO(r) BPF_STMT(BPF_RET | BPF_K, (r))
#define FAILS(e) DO(SECCOMP_RET_ERRNO | (e))
#define DENY(call) IF(SYS_##call, 0, 1), FAILS(EPERM)
    struct sock_filter f[] = {
        LOAD(offsetof(struct seccomp_data, arch)), IF(AUDIT, 1, 0), DO(SECCOMP_RET_KILL_PROCESS),
        LOAD(offsetof(struct seccomp_data, nr)),
#ifdef __x86_64__
        BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, 0x40000000, 0, 1), FAILS(ENOSYS),      // the x32 numbers would pass by the list below
#endif
        DENY(ptrace), DENY(process_vm_readv), DENY(process_vm_writev), DENY(pidfd_getfd), DENY(kcmp),
        DENY(mount), DENY(umount2), DENY(pivot_root), DENY(chroot), DENY(move_mount), DENY(open_tree), DENY(fsopen), DENY(mount_setattr),
        DENY(unshare), DENY(setns), DENY(keyctl), DENY(add_key), DENY(request_key), DENY(bpf), DENY(perf_event_open), DENY(userfaultfd),
        DENY(init_module), DENY(finit_module), DENY(delete_module), DENY(kexec_load), DENY(reboot), DENY(swapon), DENY(swapoff), DENY(syslog),
        DENY(acct), DENY(quotactl), DENY(sethostname), DENY(setdomainname), DENY(settimeofday), DENY(clock_settime), DENY(open_by_handle_at), DENY(name_to_handle_at),
        // Landlock has no right for what a file is, only for what is in it
        DENY(fchmod), DENY(fchmodat), DENY(fchown), DENY(fchownat), DENY(setxattr), DENY(lsetxattr), DENY(fsetxattr), DENY(removexattr), DENY(lremovexattr), DENY(fremovexattr),
#ifdef SYS_chmod
        DENY(chmod), DENY(chown), DENY(lchown), DENY(utime), DENY(utimes), DENY(futimesat),
#endif
        IF(452, 0, 1), FAILS(EPERM), IF(463, 0, 1), FAILS(EPERM), IF(466, 0, 1), FAILS(EPERM), IF(469, 0, 1), FAILS(EPERM),     // fchmodat2, setxattrat, removexattrat, file_setattr: one number everywhere
        IF(SYS_utimensat, 0, 6), LOAD(ARG(1)), IF(0, 0, 3), LOAD(ARG(1) + 4), IF(0, 0, 1), DO(SECCOMP_RET_ALLOW), FAILS(EPERM),     // of an open file: no path
        // letters typed into a terminal, whose shell would run them
        IF(SYS_ioctl, 0, 5), LOAD(ARG(1)), IF(TIOCSTI, 1, 0), IF(TIOCLINUX, 0, 1), FAILS(EPERM), DO(SECCOMP_RET_ALLOW),
        IF(SYS_io_uring_setup, 0, 1), FAILS(ENOSYS),        // would open sockets past this filter
        IF(SYS_clone3, 0, 1), FAILS(ENOSYS),                // its flags cannot be read here; the C library then takes clone
        IF(SYS_clone, 0, 4), LOAD(ARG(0)), ANY(CLONE_NEWUSER | CLONE_NEWNET | CLONE_NEWNS | CLONE_NEWPID | CLONE_NEWIPC | CLONE_NEWUTS | CLONE_NEWCGROUP, 0, 1), FAILS(EPERM),
            DO(SECCOMP_RET_ALLOW),
        // TCP by "fast open" connects without connect(), which Landlock's rule is about
        IF(SYS_sendto, 0, 4), LOAD(ARG(3)), ANY(MSG_FASTOPEN, 0, 1), FAILS(EPERM), DO(SECCOMP_RET_ALLOW),
        IF(SYS_sendmsg, 0, 4), LOAD(ARG(2)), ANY(MSG_FASTOPEN, 0, 1), FAILS(EPERM), DO(SECCOMP_RET_ALLOW),
        IF(SYS_sendmmsg, 0, 4), LOAD(ARG(3)), ANY(MSG_FASTOPEN, 0, 1), FAILS(EPERM), DO(SECCOMP_RET_ALLOW),
        // a pair of datagram sockets can send to any address, as if it were made by socket()
        IF(SYS_socketpair, 0, 5), LOAD(ARG(1)), BPF_STMT(BPF_ALU | BPF_AND | BPF_K, 0xF), IF(SOCK_DGRAM, 0, 1), DO(sockets ? SECCOMP_RET_ALLOW : SECCOMP_RET_ERRNO | EACCES), DO(SECCOMP_RET_ALLOW),
        IF(SYS_socket, 1, 0), DO(SECCOMP_RET_ALLOW),
        LOAD(ARG(0)), IF(AF_UNIX, 0, 1), DO(sockets ? SECCOMP_RET_ALLOW : SECCOMP_RET_ERRNO | EACCES),
        IF(AF_NETLINK, 0, 1), DO(sockets ? SECCOMP_RET_ALLOW : SECCOMP_RET_ERRNO | EACCES),
        IF(AF_INET, 2, 0), IF(AF_INET6, 1, 0), FAILS(EAFNOSUPPORT),
        LOAD(ARG(1)), BPF_STMT(BPF_ALU | BPF_AND | BPF_K, 0xF), IF(SOCK_STREAM, 1, 0), FAILS(EACCES),      // no UDP, so no names are looked up
        LOAD(ARG(2)), IF(0, 1, 0), IF(IPPROTO_TCP, 0, 1), DO(sockets ? SECCOMP_RET_ALLOW : SECCOMP_RET_ERRNO | EACCES), FAILS(EACCES),
    };
    struct sock_fprog p = { sizeof f / sizeof *f, f };
    return !prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &p);
}

// --- What the engine starts ---
static void with_loader(const char *program, char **argv, int argc)
{
    char **a = calloc((size_t)argc + 10, sizeof *a);
    int n = 0;
    a[n++] = "ld.so";
    a[n++] = "--inhibit-cache";         // the system's list of libraries is another world
    a[n++] = "--library-path"; a[n++] = strdup(in_home("engine/lib"));
    a[n++] = "--preload"; a[n++] = strdup(in_home("engine/paths.so"));
    a[n++] = "--argv0"; a[n++] = (char *)program;
    a[n++] = (char *)program;
    for (int i = 1; i < argc; i++) a[n++] = argv[i];
    execv(in_home("engine/lib/" LOADER), a);
    stop("cannot start the engine's loader");
}
// `--child KIND PROGRAM ARGUMENTS`, by paths.c instead of the path that is compiled into WPE.
static _Noreturn void child(int argc, char **argv)
{
    bool page = strcmp(argv[2], "WPENetworkProcess") != 0;
    const char *t = getenv("APXWEB_TEMPORARY"), *walls = getenv("APXWEB_SANDBOX");
    snprintf(temporary, sizeof temporary, "%s", t ? t : "/nowhere");
    if (page && walls && atoi(walls) & APXWEB_SANDBOX_FILES) {
        int abi = (int)syscall(SYS_landlock_create_ruleset, NULL, 0, LANDLOCK_CREATE_RULESET_VERSION), set = rules(abi, true);
        if (set < 0) stop("Landlock");
        allow_common(set);              // not the storage, and no port
        if (syscall(SYS_landlock_restrict_self, set, 0)) stop("Landlock");
        close(set);
    }
    if (page && walls && atoi(walls) & APXWEB_SANDBOX_CALLS && !filter(false)) stop("seccomp");
    with_loader(argv[3], argv + 3, argc - 3);
    _exit(71);
}

// Some systems allow the namespace, and then no rights in it (AppArmor's rule for user namespaces). So a child tries first: who is in one that is half
// made cannot leave it.
static bool try_network(void);
static bool own_network(void)
{
    int status = 1;
    pid_t child = fork();
    if (!child) _exit(try_network() ? 0 : 1);
    while (child > 0 && waitpid(child, &status, 0) < 0 && errno == EINTR) {}
    if (child < 0 || status) return false;
    if (!try_network()) stop("the network namespace");
    return true;
}
static bool try_network(void)
{
    uid_t u = getuid(); gid_t g = getgid();
    if (unshare(CLONE_NEWUSER | CLONE_NEWNET)) return false;
    char map[64];
    const char *const files[] = { "/proc/self/setgroups", "/proc/self/uid_map", "/proc/self/gid_map" };
    for (int i = 0; i < 3; i++) {
        int n = i == 0 ? snprintf(map, sizeof map, "deny") : snprintf(map, sizeof map, "%u %u 1", i == 1 ? u : g, i == 1 ? u : g);
        int f = open(files[i], O_WRONLY | O_CLOEXEC);
        bool done = f >= 0 && write(f, map, (size_t)n) == n;
        if (f >= 0) close(f);
        if (!done) return false;
    }
    struct ifreq r = { .ifr_name = "lo", .ifr_flags = IFF_UP };
    int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    bool up = s >= 0 && !ioctl(s, SIOCSIFFLAGS, &r);
    if (s >= 0) close(s);
    return up;
}
static int listener(void)
{
    struct sockaddr_in a = { .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t n = sizeof a;
    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s < 0 || bind(s, (struct sockaddr *)&a, n) || listen(s, 128) || getsockname(s, (struct sockaddr *)&a, &n)) stop("the helper's port");
    if (s != PROXY_FD && (dup2(s, PROXY_FD) < 0 || close(s))) stop("dup2");
    return ntohs(a.sin_port);
}
static int removed(const char *p, const struct stat *s, int type, struct FTW *f) { (void)s; (void)type; (void)f; remove(p); return 0; }
static void set(const char *name, const char *value) { if (setenv(name, value, 1)) stop(name); }

// What the engine wrote to its standard error, as plain text. False at its end.
static bool pass_on(int from)
{
    unsigned char text[4096];
    ssize_t n = read(from, text, sizeof text);
    if (n <= 0) return n < 0 && errno == EINTR;
    for (ssize_t i = 0; i < n; i++) if ((text[i] < 32 && text[i] != '\n' && text[i] != '\t') || text[i] == 127) text[i] = '?';
    struct pollfd out = { 2, POLLOUT, 0 };          // who reads nothing there does not stop us
    if (poll(&out, 1, 0) > 0 && write(2, text, (size_t)n) < 0) {}
    return true;
}
int main(int argc, char **argv)
{
    ssize_t n = readlink("/proc/self/exe", home, sizeof home - 1);
    if (n <= 0) stop("/proc/self/exe");
    home[n] = 0;
    for (int i = 0; i < 2; i++) { char *s = strrchr(home, '/'); if (!s) stop("where am I"); *s = 0; }     // .../bin/apksim-web-engine
    if (argc > 3 && !strcmp(argv[1], "--child")) child(argc, argv);

    const char *storage = NULL, *readable[16];
    int nreadable = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--storage") && i + 1 < argc) storage = argv[++i];
        else if (!strcmp(argv[i], "--read") && i + 1 < argc && nreadable < 16) readable[nreadable++] = argv[++i];
        else { fprintf(stderr, "apksim-web-engine: api %d. Started by the runner: [--storage DIR] [--read DIR]..., with a socket as descriptor 3\n", APXWEB_API); return 64; }
    }
    int type = 0;
    socklen_t size = sizeof type;
    if (getsockopt(3, SOL_SOCKET, SO_TYPE, &type, &size) || type != SOCK_STREAM) { fprintf(stderr, "apksim-web-engine: descriptor 3 is not a stream socket\n"); return 64; }
    close_range(4, ~0u, 0);     // what the runner forgot to close is not the engine's business

    snprintf(temporary, sizeof temporary, "%s/apksim-web.XXXXXX", getenv("TMPDIR") && *getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
    if (!mkdtemp(temporary)) stop(temporary);
    unsigned walls = 0;
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)) stop("no_new_privs");
    sigset_t mask;
    sigemptyset(&mask); sigaddset(&mask, SIGCHLD); sigaddset(&mask, SIGTERM); sigaddset(&mask, SIGINT); sigaddset(&mask, SIGHUP);
    sigprocmask(SIG_BLOCK, &mask, NULL);
    prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0);
    // The runner's terminal is not the engine's: it could read what is typed there, and write what looks like the runner's own words. What it has to say
    // comes through a pipe, without control characters.
    int nothing = open("/dev/null", O_RDWR | O_CLOEXEC), said[2];
    if (nothing < 0 || dup2(nothing, 0) < 0 || dup2(nothing, 1) < 0 || pipe2(said, O_CLOEXEC)) stop("standard input and output");
    setsid();
    pid_t runner = getppid(), parent = getpid(), helper = fork();
    if (helper < 0) stop("fork");
    if (!helper) {
        prctl(PR_SET_PDEATHSIG, SIGKILL, 0, 0, 0);
        if (getppid() != parent) _exit(0);
        if (dup2(said[1], 2) < 0) stop("standard error");
        close(said[0]); close(said[1]);
        sigprocmask(SIG_UNBLOCK, &mask, NULL);
        struct rlimit none = { 0, 0 };
        setrlimit(RLIMIT_CORE, &none);
        if (own_network()) walls |= APXWEB_SANDBOX_NETWORK;
        int port = listener();
        int abi = (int)syscall(SYS_landlock_create_ruleset, NULL, 0, LANDLOCK_CREATE_RULESET_VERSION);
        if (abi > 0) {
            int set = rules(abi, true);
            if (set < 0) stop("Landlock");
            allow_common(set);
            if (storage) allow(set, storage, ~(uint64_t)LANDLOCK_ACCESS_FS_EXECUTE);
            for (int i = 0; i < nreadable; i++) allow(set, readable[i], READ_FILES);
            if (abi >= 4) {
                struct landlock_net_port_attr a = { LANDLOCK_ACCESS_NET_CONNECT_TCP, (uint64_t)port };
                if (syscall(SYS_landlock_add_rule, set, LANDLOCK_RULE_NET_PORT, &a, 0)) stop("Landlock");
                walls |= APXWEB_SANDBOX_TCP;
            }
            if (syscall(SYS_landlock_restrict_self, set, 0)) stop("Landlock");
            close(set);
            walls |= APXWEB_SANDBOX_FILES | (abi >= 6 ? APXWEB_SANDBOX_SIGNALS : 0);
        }
        if (filter(true)) walls |= APXWEB_SANDBOX_CALLS;

        char number[32], *tz = getenv("TZ"), *lang = getenv("LANG"), *debug = getenv("APXWEB_DEBUG");
        tz = tz ? strdup(tz) : NULL; lang = lang ? strdup(lang) : NULL; debug = debug ? strdup(debug) : NULL;
        clearenv();                     // the runner's environment may hold what no page should read
        if (tz) set("TZ", tz);
        if (debug) set("APXWEB_DEBUG", debug);
        set("LANG", lang ? lang : "C.UTF-8");
        set("PATH", "/usr/bin:/bin");
        snprintf(number, sizeof number, "%u", walls); set("APXWEB_SANDBOX", number);
        snprintf(number, sizeof number, "%d", port); set("APXWEB_PORT", number);
        set("APXWEB_HOME", home);
        set("APXWEB_TEMPORARY", temporary);
        if (storage) set("APXWEB_STORAGE", storage);
        const char *const places[] = { "HOME", "TMPDIR", "XDG_RUNTIME_DIR", "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "MESA_SHADER_CACHE_DIR" };
        for (size_t i = 0; i < sizeof places / sizeof *places; i++) set(places[i], temporary);
        set("XDG_DATA_DIRS", in_home("engine/share"));
        set("FONTCONFIG_FILE", in_home("engine/fonts.conf"));
        set("GIO_MODULE_DIR", in_home("engine/gio"));
        set("GIO_USE_VFS", "local"); set("GIO_USE_NETWORK_MONITOR", "base"); set("GSETTINGS_BACKEND", "memory"); set("GIO_USE_PROXY_RESOLVER", "dummy");
        set("__EGL_VENDOR_LIBRARY_DIRS", in_home("engine/share/egl_vendor.d"));
        set("GBM_BACKENDS_PATH", in_home("engine/gbm"));
        set("LIBGL_ALWAYS_SOFTWARE", "1");
        set("XKB_CONFIG_ROOT", in_home("engine/share/xkb"));
        set("GST_PLUGIN_SYSTEM_PATH_1_0", ""); set("GST_REGISTRY_FORK", "no");
        set("NO_AT_BRIDGE", "1");
        // No D-Bus, in any process. With a disk cache the network process asked it for the power profile, in a thread that registers GInetSocketAddress while
        // the main thread sets up SoupSession: now and then each waited for the other for good, and no question about cookies, sites or pages was answered.
        // GLib refuses an unknown transport before that thread gets to the type; with a path that is not there it would not (tests/order.c).
        set("DBUS_SYSTEM_BUS_ADDRESS", "disabled:"); set("DBUS_SESSION_BUS_ADDRESS", "disabled:");
        set("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS", "1");       // its own needs bwrap and namespaces; the walls above take its place
        char *none_[] = { "apksim-web-helper", NULL };
        with_loader(in_home("engine/apksim-web-helper"), none_, 1);
    }
    close(3);       // so that the runner sees the end of the helper at once
    close(said[1]);

    int status = 0, signals = signalfd(-1, &mask, SFD_CLOEXEC);
    bool ended = false;
    while (!ended) {
        struct pollfd on[2] = { { signals, POLLIN, 0 }, { said[0], POLLIN, 0 } };
        // The helper ends with its socket, unless it hangs; and with a session of its own no terminal tells us that the runner is gone
        poll(on, 2, 2000);
        if (getppid() != runner) kill(helper, SIGKILL);
        if (on[1].revents && !pass_on(said[0])) { close(said[0]); said[0] = -1; }
        struct signalfd_siginfo s;
        if (!on[0].revents) continue;
        if (read(signals, &s, sizeof s) != sizeof s) { if (errno == EINTR) continue; break; }
        if (s.ssi_signo != SIGCHLD) kill(helper, SIGKILL);
        int st;
        for (pid_t p; (p = waitpid(-1, &st, WNOHANG)) > 0;)
            if (p == helper) { status = st; ended = true; }
    }
    while (said[0] >= 0 && poll(&(struct pollfd){ said[0], POLLIN, 0 }, 1, 0) > 0 && pass_on(said[0])) {}
    // What the helper leaves behind (its processes end with it, but one that hangs does not) is this process's child now.
    for (int tries = 0; tries < 200; tries++) {
        char path[64], line[4096];
        snprintf(path, sizeof path, "/proc/self/task/%d/children", (int)getpid());
        int f = open(path, O_RDONLY | O_CLOEXEC);
        ssize_t got = f < 0 ? 0 : read(f, line, sizeof line - 1);
        if (f >= 0) close(f);
        if (got > 0) {
            line[got] = 0;
            for (char *w = strtok(line, " \n"); w; w = strtok(NULL, " \n")) kill((pid_t)atoi(w), SIGKILL);
        }
        int st;
        pid_t p;
        while ((p = waitpid(-1, &st, WNOHANG)) > 0) {}
        if (p < 0) break;       // no children
        poll(NULL, 0, 5);
    }
    nftw(temporary, removed, 32, FTW_DEPTH | FTW_PHYS);
    if (WIFSIGNALED(status)) { signal(WTERMSIG(status), SIG_DFL); sigprocmask(SIG_UNBLOCK, &mask, NULL); struct rlimit none = { 0, 0 }; setrlimit(RLIMIT_CORE, &none); raise(WTERMSIG(status)); }
    return WEXITSTATUS(status);
}
