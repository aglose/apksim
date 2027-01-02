// Loaded first into the engine's processes: three places are compiled into WPE, and the plugin has no business in the system's /usr. No file of the
// engine is changed; its calls for these paths are answered from the plugin's folder.
//   /usr/lib/TRIPLET/wpe-webkit-2.0/WPE...Process      started through bin/apksim-web-engine --child, which builds the walls
//   /usr/lib/TRIPLET/wpe-webkit-2.0/injected-bundle    engine/process/injected-bundle
#define _GNU_SOURCE
#include <dlfcn.h>
#include <limits.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "engine-paths.h"      // ENGINE_PROCESSES, by build.sh

static const char *moved(const char *path, char *to)
{
    size_t n = sizeof ENGINE_PROCESSES - 1;
    const char *home = getenv("APXWEB_HOME");
    if (!path || !home || strncmp(path, ENGINE_PROCESSES, n) || (path[n] && path[n] != '/')) return path;
    return snprintf(to, PATH_MAX, "%s/engine/process%s", home, path + n) < PATH_MAX ? to : path;
}
#define NEXT(name) ((__typeof__(&name))dlsym(RTLD_NEXT, #name))

void *dlopen(const char *path, int flags) { char to[PATH_MAX]; return NEXT(dlopen)(moved(path, to), flags); }
int access(const char *path, int mode) { char to[PATH_MAX]; return NEXT(access)(moved(path, to), mode); }
int stat(const char *path, struct stat *s) { char to[PATH_MAX]; return NEXT(stat)(moved(path, to), s); }

// Between fork and exec, so: no allocation. The arguments are only put behind two others.
enum { MOST = 60 };
static const char *starts(const char *path, char *const argv[], char *to, char *program, char **out)
{
    const char *m = moved(path, to);
    int n = 0;
    while (argv[n]) n++;
    if (m == path || n > MOST) return NULL;
    memcpy(program, to, strlen(to) + 1);
    out[0] = "apksim-web-engine"; out[1] = "--child"; out[2] = strrchr(program, '/') + 1; out[3] = program;
    for (int i = 1; i <= n; i++) out[3 + i] = argv[i];
    snprintf(to, PATH_MAX, "%s/bin/apksim-web-engine", getenv("APXWEB_HOME"));
    return to;
}
int execve(const char *path, char *const argv[], char *const env[])
{
    char to[PATH_MAX], program[PATH_MAX], *out[MOST + 5];
    const char *by = starts(path, argv, to, program, out);
    return NEXT(execve)(by ? by : path, by ? out : argv, env);
}
int execv(const char *path, char *const argv[]) { return execve(path, argv, environ); }
int posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *actions, const posix_spawnattr_t *attributes, char *const argv[], char *const env[])
{
    char to[PATH_MAX], program[PATH_MAX], *out[MOST + 5];
    const char *by = starts(path, argv, to, program, out);
    return NEXT(posix_spawn)(pid, by ? by : path, actions, attributes, by ? out : argv, env);
}
