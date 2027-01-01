// The plugins of a launch: PLUGINS.md has the rules, plugin.h what the rest of the runner uses.
#include "plugin.h"

#include "host.h"

#include <dlfcn.h>
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>

static const struct { const char *capability, *what, *plugin; int api; bool helper; } capabilities[] = {
    {APX_CAP_OPENGLES, "OpenGL ES", "opengl", APX_API_OPENGLES, false},
    {APX_CAP_MEDIA_DECODER, "decoders for video and sound", "video", APX_API_MEDIA_DECODER, false},
    {APX_CAP_WEB_ENGINE, "web pages", "web", APX_API_WEB_ENGINE, true},
};
enum { CAPABILITIES = sizeof capabilities / sizeof *capabilities, DESCRIPTOR_MAX = 16 << 10 };
#define DESCRIPTOR "apksim-plugin.properties"

typedef struct {
  ApxPlugin pub;  // first: apx_plugin_opened gets this
  pthread_mutex_t lock;
  bool tried;
  void *handle;
  atomic_bool open;
} Plugin;
static Plugin plugins[CAPABILITIES];  // one for each capability at most. Only configure() changes it, before the app starts
static int count;
static const char **named;
static int nnamed;

static int capability_at(const char *name) {
  for (int i = 0; i < CAPABILITIES; i++) if (!strcmp(capabilities[i].capability, name)) return i;
  return -1;
}
static char *say(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static char *say(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  char *s = NULL;
  if (vasprintf(&s, fmt, ap) < 0) abort();
  va_end(ap);
  return s;
}

// ---- The descriptor ----
static bool valid_id(const char *s) { return *s >= 'a' && *s <= 'z' && !s[strspn(s, "abcdefghijklmnopqrstuvwxyz0123456789.-")]; }
static char *trim(char *s) {
  while (*s == ' ' || *s == '\t') s++;
  size_t n = strlen(s);
  while (n && (s[n - 1] == ' ' || s[n - 1] == '\t' || s[n - 1] == '\r')) s[--n] = 0;
  return s;
}
static bool inside(const char *path, const char *dir) {
  size_t n = strlen(dir);
  return !strncmp(path, dir, n) && path[n] == '/';
}
// The regular file `name` of the folder dir, opened; -1 and why. *real: where it is, without links.
static int open_inside(const char *dir, const char *name, char real[PATH_MAX], char **why) {
  char path[PATH_MAX];
  if (snprintf(path, sizeof path, "%s/%s", dir, name) >= (int)sizeof path) { *why = say("the path of %s is too long", name); return -1; }
  if (!realpath(path, real)) { *why = errno == ENOENT ? say("missing %s", name) : say("cannot read %s: %s", name, strerror(errno)); return -1; }
  if (!inside(real, dir)) { *why = say("%s lies outside the plugin's folder", name); return -1; }
  int fd = open(real, O_RDONLY | O_CLOEXEC | O_NONBLOCK);  // a pipe would wait for its other end
  struct stat st;
  if (fd < 0 || fstat(fd, &st)) { *why = say("cannot read %s: %s", name, strerror(errno)); if (fd >= 0) close(fd); return -1; }
  if (!S_ISREG(st.st_mode)) { *why = say("%s is not a file", name); close(fd); return -1; }
  return fd;
}
typedef struct { const char *api, *id, *platform, *arch, *provides, *library, *helper; } Fields;
static char *read_descriptor(const char *dir, char *text, Fields *f) {
  char *why = NULL, real[PATH_MAX];
  int fd = open_inside(dir, DESCRIPTOR, real, &why);
  if (fd < 0) return why;
  size_t n = 0;
  ssize_t got;
  while (n <= DESCRIPTOR_MAX && (got = read(fd, text + n, DESCRIPTOR_MAX + 1 - n)) != 0) {
    if (got < 0) { why = say("cannot read %s: %s", DESCRIPTOR, strerror(errno)); close(fd); return why; }
    n += (size_t)got;
  }
  close(fd);
  if (n > DESCRIPTOR_MAX) return say("%s is larger than %d bytes", DESCRIPTOR, DESCRIPTOR_MAX);
  for (size_t i = 0; i < n; i++)
    if ((uint8_t)text[i] < ' ' && text[i] != '\n' && text[i] != '\r' && text[i] != '\t') return say("%s is damaged: byte %zu is no text", DESCRIPTOR, i);
  text[n] = 0;
  const struct { const char *key; const char **to; } keys[] = {
      {"api", &f->api}, {"id", &f->id}, {"platform", &f->platform}, {"arch", &f->arch}, {"provides", &f->provides}, {"library", &f->library}, {"helper", &f->helper}};
  int number = 0;
  for (char *line = text, *next; line; line = next) {
    if ((next = strchr(line, '\n'))) *next++ = 0;
    number++;
    char *key = trim(line), *eq = strchr(key, '=');
    if (!*key || *key == '#') continue;
    if (!eq || eq == key) return say("%s is damaged: line %d is not KEY=VALUE", DESCRIPTOR, number);
    *eq = 0;
    key = trim(key);
    for (size_t i = 0; i < sizeof keys / sizeof *keys; i++) {
      if (strcmp(key, keys[i].key)) continue;
      if (*keys[i].to) return say("%s has %s twice", DESCRIPTOR, key);
      *keys[i].to = trim(eq + 1);
    }
  }
  return NULL;
}
static bool stays(const char *path) {  // as it is written: whoever follows the text only must not get out either
  if (!*path || *path == '/') return false;
  for (const char *p = path; *p; p += strcspn(p, "/"), p += *p == '/')
    if (p[0] == '.' && p[1] == '.' && (!p[2] || p[2] == '/')) return false;
  return true;
}
// The file reaches as far as its own headers say: the loader does not ask, and the process would end by SIGBUS.
static bool whole(int fd, const Elf64_Ehdr *h, ssize_t n) {
  struct stat st;
  if (n != sizeof *h || h->e_phentsize != sizeof(Elf64_Phdr) || fstat(fd, &st)) return false;
  uint64_t size = (uint64_t)st.st_size;
  if (h->e_phoff > size || h->e_phnum * sizeof(Elf64_Phdr) > size - h->e_phoff) return false;
  for (int i = 0; i < h->e_phnum; i++) {
    Elf64_Phdr p;
    if (pread(fd, &p, sizeof p, (off_t)(h->e_phoff + (uint64_t)i * sizeof p)) != sizeof p) return false;
    if (p.p_type == PT_LOAD && (p.p_offset > size || p.p_filesz > size - p.p_offset)) return false;
  }
  return true;
}
static char *check_file(const char *dir, const char *name, bool helper, char real[PATH_MAX]) {
  if (!stays(name)) return say("%s lies outside the plugin's folder", name);
  char *why = NULL;
  int fd = open_inside(dir, name, real, &why);
  if (fd < 0) return why;
  Elf64_Ehdr h = {0};
  ssize_t n = pread(fd, &h, sizeof h, 0);
  bool cut = !whole(fd, &h, n);
  close(fd);
  if (helper && access(real, X_OK)) return say("%s cannot be run: %s", name, strerror(errno));
  if (helper && n > 2 && !memcmp(h.e_ident, "#!", 2)) return NULL;
  if (n != sizeof h || memcmp(h.e_ident, ELFMAG, SELFMAG) || (h.e_type != ET_DYN && !(helper && h.e_type == ET_EXEC)))
    return say("%s is not a %s for Linux", name, helper ? "program" : "library");
  if (h.e_ident[EI_CLASS] != ELFCLASS64 || h.e_ident[EI_DATA] != ELFDATA2LSB || h.e_machine != EM_AARCH64)
    return say("%s is for another processor (ELF machine %d), expected arm64", name, h.e_machine);
  if (cut) return say("%s is cut short", name);
  return NULL;
}
#define SHOWN(s) ((s) ? (s) : "")
static char *add(const char *dir, const char *id_wanted) {  // dir without links
  static char text[DESCRIPTOR_MAX + 2];
  char real[PATH_MAX], api[24], *why;
  Fields f = {0};
  if ((why = read_descriptor(dir, text, &f))) return why;
  // What it is made for comes first: nothing else can be judged of a plugin for another runner.
  if (!f.platform || strcmp(f.platform, "ios-linux")) return say("expected platform=ios-linux, not \"%s\"", SHOWN(f.platform));
  if (!f.arch || strcmp(f.arch, "arm64")) return say("expected arch=arm64, not \"%s\"", SHOWN(f.arch));
  if (!f.id || !valid_id(f.id)) return say("invalid plugin id: %s", SHOWN(f.id));
  if (id_wanted && strcmp(id_wanted, f.id)) return say("the plugin there has the id %s", f.id);
  for (int i = 0; i < count; i++) if (!strcmp(plugins[i].pub.id, f.id)) return say("duplicate plugin id: %s", f.id);
  int c = f.provides ? capability_at(f.provides) : -1;
  if (c < 0) return say("the runner knows no capability \"%s\"", SHOWN(f.provides));
  snprintf(api, sizeof api, "%d", capabilities[c].api);
  if (!f.api || strcmp(f.api, api)) return say("expected api=%s for %s, not \"%s\"", api, f.provides, SHOWN(f.api));
  for (int i = 0; i < count; i++)
    if (!strcmp(plugins[i].pub.capability, f.provides)) return say("%s is what the plugin %s has already", f.provides, plugins[i].pub.id);
  bool helper = capabilities[c].helper;
  const char *file = helper ? f.helper : f.library;
  if (!file || !*file || (helper ? f.library : f.helper)) return say("expected %s=FILE for %s, and nothing else", helper ? "helper" : "library", f.provides);
  if ((why = check_file(dir, file, helper, real))) return why;
  Plugin *p = &plugins[count++];
  p->pub = (ApxPlugin){strdup(f.id), capabilities[c].capability, strdup(dir), strdup(real), helper, capabilities[c].api};
  pthread_mutex_init(&p->lock, NULL);
  return NULL;
}
void apx_plugin_name(const char *which) {
  named = realloc(named, sizeof *named * (size_t)(nnamed + 1));
  named[nnamed++] = which;
}
static char *add_named(const char *which) {
  char path[PATH_MAX], dir[PATH_MAX];
  const char *id = NULL;
  if (strchr(which, '/')) {
    if (snprintf(path, sizeof path, "%s", which) >= (int)sizeof path) return say("the path is too long");
  } else {
    if (!valid_id(which)) return say("neither the id of a plugin ([a-z][a-z0-9.-]*) nor a folder, which has a slash in it");
    ssize_t n = readlink("/proc/self/exe", dir, sizeof dir - 1);
    dir[n < 0 ? 0 : n] = 0;
    char *slash = strrchr(dir, '/');
    if (slash) *slash = 0;
    if (snprintf(path, sizeof path, "%s/plugins/%s", dir, which) >= (int)sizeof path) return say("the path is too long");
    id = which;
  }
  struct stat st;
  if (!realpath(path, dir) || stat(dir, &st)) return errno == ENOENT ? say("no such folder: %s", path) : say("cannot read %s: %s", path, strerror(errno));
  if (!S_ISDIR(st.st_mode)) return say("%s is not a folder", path);
  if (strchr(dir, '\n')) return say("there is a line break in the folder's path");  // `restart` hands the folders on as lines
  return add(dir, id);
}
char *apx_plugin_configure(const char *dirs) {
  const char *env = getenv("APKSIM_IOS_PLUGINS");
  if (!dirs && !nnamed && (!env || !*env)) return NULL;
  char *why = NULL, *list = strdup(dirs ? dirs : env ? env : ""), *rest = NULL;
  for (char *s = strtok_r(list, dirs ? "\n" : ",", &rest); s; s = strtok_r(NULL, dirs ? "\n" : ",", &rest)) {
    if (!dirs) s = trim(s);
    if (!*s) continue;
    if ((why = add_named(s))) return say("%s %.1000s: %s", dirs ? "restart with the plugin" : "APKSIM_IOS_PLUGINS", s, why);
  }
  for (int i = 0; i < nnamed && !dirs; i++)
    if ((why = add_named(named[i]))) return say("--plugin %.1000s: %s", named[i], why);
  free(list);
  return NULL;
}
char *apx_plugin_dirs(void) {
  char *all = NULL;
  for (int i = 0; i < count; i++) {
    char *more = say("%s%s%s", all ? all : "", all ? "\n" : "", plugins[i].pub.dir);
    free(all);
    all = more;
  }
  return all;
}

// ---- Use ----
const ApxPlugin *apx_plugin_for(const char *capability) {
  for (int i = 0; i < count; i++) if (!strcmp(plugins[i].pub.capability, capability)) return &plugins[i].pub;
  return NULL;
}
static void gap(const char *capability, const char *why) {
  int c = capability_at(capability);
  char *text = why ? say("%s (%s)", c < 0 ? capability : capabilities[c].what, why)
                   : say("%s (the plugin \"%s\" is not there: PLUGINS.md)", c < 0 ? capability : capabilities[c].what, c < 0 ? "?" : capabilities[c].plugin);
  apx_gap(text);
  free(text);
}
void apx_plugin_gap(const char *capability) { gap(capability, NULL); }
void apx_plugin_opened(const ApxPlugin *p) { atomic_store(&((Plugin *)(uintptr_t)p)->open, true); }
void *apx_plugin_open(const char *capability, int api) {
  Plugin *p = (Plugin *)(uintptr_t)apx_plugin_for(capability);
  if (!p) { gap(capability, NULL); return NULL; }
  pthread_mutex_lock(&p->lock);
  if (!p->tried) {
    p->tried = true;
    char *why = NULL;
    if (p->pub.helper) why = say("the plugin \"%s\" is a program, not a library", p->pub.id);
    else if (p->pub.api != api) why = say("the plugin \"%s\" has api=%d, expected api=%d", p->pub.id, p->pub.api, api);
    else if (!(p->handle = dlopen(p->pub.path, RTLD_NOW | RTLD_LOCAL | RTLD_DEEPBIND))) why = say("the plugin \"%s\" does not open: %s", p->pub.id, dlerror());
    if (why) gap(capability, why);
    else atomic_store(&p->open, true);
    free(why);
  }
  void *handle = p->handle;
  pthread_mutex_unlock(&p->lock);
  return handle;
}
char *apx_plugins_text(void) {
  if (!count) return strdup("none");
  char *out;
  size_t n;
  FILE *f = open_memstream(&out, &n);
  for (int i = 0; i < count; i++) {
    const ApxPlugin *p = &plugins[i].pub;
    fprintf(f, "%sid=%s capability=%s form=%s api=%d open=%s path=%s", i ? "\n" : "", p->id, p->capability, p->helper ? "helper" : "library", p->api,
            atomic_load(&plugins[i].open) ? "yes" : "no", p->path);
  }
  fclose(f);
  return out;
}
