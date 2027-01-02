// See sim_diet.h. The list was made from what a booted iOS 26.2 simulator runs by itself after two minutes, less what an app
// or a control command uses (README.md, "Try it on a Mac").
#include "sim_diet.h"
#include "ios_protocol.h"
#include "sim_limits.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

// The groups, for --ios-keep. Their order is that of the bits in the simulator's state file: new ones go to the end.
enum { WIDGETS, SIRI, SPEECH, SPOTLIGHT, PHOTOS, CONTACTS, CALENDAR, MAIL, HEALTH, HOME, STORE, MUSIC, WALLET, ICLOUD, MESSAGES,
       FAMILY, SAFARI, WATCH, NEWS, DEVICES, SYSTEM, GROUPS };
static const char *const kGroups[GROUPS] = {"widgets", "siri", "speech", "spotlight", "photos", "contacts", "calendar", "mail", "health",
                                            "home", "store", "music", "wallet", "icloud", "messages", "family", "safari", "watch", "news",
                                            "devices", "system"};
_Static_assert(GROUPS <= SIM_KEPT_BITS, "the state file has no bit for every group");
#define G(name) (1u << (name))

// Never off, and named here so that --ios-keep push is no error.
static const char *const kAlwaysOn[] = {"push", "location", "maps", "keychain", "web", "links", "accessibility", "sharing", "notifications", NULL};

// Not here although an app needs none of them: nanoregistryd, without which iOS 26.2 never finishes its first boot (its data
// migration waits), sleepd, without which SpringBoard keeps a processor busy for ever, siri.context.service, which starts in
// spite of its override and would cost each boot more calls, and assistantd, without which the Spotlight app grows without
// end, as SimSlim found.
static const struct {
  unsigned groups;    // kept with any of them
  const char *label;  // without com.apple.
  const char *file;   // of the job, where it is not com.apple.<label>.plist
} kServices[] = {
    // SpringBoard on iOS 26.1 needs PosterBoard when a change of appearance updates the wallpaper.
    {G(WIDGETS), "chronod", NULL},
    {G(WIDGETS), "liveactivitiesd", NULL},

    {G(SIRI), "assistant_service", NULL},
    {G(SIRI), "assistant_cdmd", NULL},
    {G(SIRI), "siriactionsd", NULL},
    {G(SIRI), "siriinferenced", NULL},
    {G(SIRI), "siriknowledged", NULL},
    {G(SIRI), "intelligenceplatformd", NULL},
    {G(SIRI), "intelligencecontextd", NULL},
    {G(SIRI), "generativeexperiencesd", NULL},
    {G(SIRI), "textunderstandingd", NULL},
    {G(SIRI), "modelcatalogd", NULL},
    {G(SIRI), "modelmanagerd", NULL},
    {G(SIRI), "mlruntimed", NULL},
    {G(SIRI), "suggestd", NULL},
    {G(SIRI), "parsecd", NULL},
    {G(SIRI), "parsec-fbf", NULL},
    {G(SIRI), "proactiveeventtrackerd", NULL},
    {G(SIRI), "biomed", NULL},
    {G(SIRI), "biomesyncd", NULL},
    {G(SIRI), "triald", NULL},
    {G(SIRI) | G(SPEECH), "corespeechd", NULL},
    {G(SIRI) | G(SPEECH), "sirittsd", NULL},
    {G(SIRI) | G(SPEECH), "voicebankingd", NULL},

    {G(SPOTLIGHT), "searchd", NULL},
    {G(SPOTLIGHT), "spotlightknowledged", NULL},
    {G(SPOTLIGHT), "spotlightknowledged.updater", NULL},

    {G(PHOTOS), "assetsd", NULL},
    {G(PHOTOS), "photoanalysisd", NULL},
    {G(PHOTOS), "mediaanalysisd", NULL},
    {G(PHOTOS) | G(ICLOUD), "cloudphotod", NULL},

    {G(CONTACTS), "contactsd", NULL},
    {G(CONTACTS), "contacts.postersyncd", NULL},
    {G(CONTACTS), "peopled", NULL},
    {G(CONTACTS) | G(WATCH), "addressbooksyncd", NULL},

    {G(CALENDAR), "calaccessd", NULL},
    {G(CALENDAR), "remindd", NULL},
    {G(CALENDAR) | G(WATCH), "eventkitsyncd", NULL},

    {G(MAIL), "email.maild", NULL},
    {G(MAIL), "dataaccess.dataaccessd", NULL},
    {G(MAIL) | G(ICLOUD), "icloudmailagent", NULL},

    {G(HEALTH), "healthd", NULL},
    {G(HEALTH), "fitcore", NULL},
    {G(HEALTH), "fitnesscoachingd", NULL},
    {G(HEALTH), "fitnessintelligenced", NULL},
    {G(HEALTH), "activityawardsd", NULL},
    {G(HEALTH), "activitysharingd", NULL},

    {G(HOME), "homed", NULL},
    {G(HOME), "homeeventsd", NULL},

    {G(STORE), "appstored", NULL},
    {G(STORE) | G(MUSIC), "itunesstored", NULL},
    {G(STORE) | G(MUSIC) | G(ICLOUD), "amsaccountsd", NULL},
    {G(STORE), "amsengagementd", NULL},
    {G(STORE), "assetsubscriptiond", NULL},
    {G(STORE), "ap.adprivacyd", NULL},
    {G(STORE), "ap.promotedcontentd", NULL},
    {G(STORE), "jetpackassetd", NULL},
    {G(MUSIC), "itunescloudd", NULL},
    {G(MUSIC), "medialibraryd", NULL},

    {G(WALLET) | G(STORE), "passd", NULL},
    {G(WALLET) | G(STORE), "financed", NULL},

    {G(ICLOUD) | G(STORE), "akd", NULL},
    {G(ICLOUD), "appleaccountd", NULL},
    {G(ICLOUD), "cloudd", NULL},
    {G(ICLOUD), "bird", NULL},
    {G(ICLOUD), "ckdiscretionaryd", NULL},
    {G(ICLOUD), "syncdefaultsd", NULL},
    {G(ICLOUD), "cdpd", NULL},
    {G(ICLOUD), "ind", NULL},
    {G(ICLOUD), "followupd", NULL},
    {G(ICLOUD), "featureaccessd", NULL},
    {G(ICLOUD), "communicationtrustd", NULL},

    {G(MESSAGES), "identityservicesd", NULL},
    {G(MESSAGES), "ids_simd", NULL},
    {G(MESSAGES), "telephonyutilities.callservicesd", NULL},
    {G(MESSAGES), "StatusKitAgent", NULL},
    {G(MESSAGES), "sociallayerd", NULL},
    {G(MESSAGES), "avatarsd", NULL},

    {G(FAMILY), "familycircled", NULL},
    {G(FAMILY), "familynotification", "com.apple.familynotificationd.plist"},
    {G(FAMILY), "askpermissiond", NULL},
    {G(FAMILY), "ScreenTimeAgent", NULL},
    {G(FAMILY), "UsageTrackingAgent", NULL},
    {G(FAMILY), "ManagedSettingsAgent", NULL},

    {G(SAFARI), "SafariBookmarksSyncAgent", NULL},
    {G(SAFARI), "WebBookmarks.webbookmarksd", NULL},

    {G(WATCH), "nanoregistrylaunchd", NULL},
    {G(WATCH), "nanotimekitcompaniond", NULL},
    {G(WATCH), "nanoprefsyncd.2", "com.apple.nanoprefsyncd.plist"},
    {G(WATCH), "wcd", NULL},
    {G(WATCH), "appconduitd", NULL},
    {G(WATCH), "companionappd", NULL},
    {G(WATCH), "brook.brookcompaniond", NULL},
    {G(WATCH), "bulletindistributord", NULL},

    {G(NEWS), "newsd", NULL},
    {G(NEWS), "weatherd", NULL},
    {G(NEWS), "tipsd", NULL},
    {G(NEWS), "navd", NULL},
    {G(NEWS), "Maps.mapssyncd", NULL},
    {G(NEWS), "geoanalyticsd", NULL},

    {G(DEVICES), "carkitd", NULL},
    {G(DEVICES), "tvremoted", NULL},
    {G(DEVICES), "rapportd", NULL},
    {G(DEVICES), "replicatord", NULL},
    {G(DEVICES), "findmy.findmylocated", NULL},
    {G(DEVICES), "deviceaccessd", NULL},

    {G(SYSTEM), "mobileassetd", NULL},
    {G(SYSTEM), "AssetCacheLocatorService", NULL},
    {G(SYSTEM), "mobiletimerd", NULL},
    {G(SYSTEM), "routined", NULL},
    {G(SYSTEM), "businessservicesd", NULL},
    {G(SYSTEM), "managedassetsd", NULL},
    {G(SYSTEM), "remotemanagementd", NULL},
    {G(SYSTEM), "countryd", NULL},
    {G(SYSTEM), "purplebuddy.budd", NULL},
    {G(SYSTEM), "accessibility.axassetsd", NULL},
    {G(SYSTEM), "diagnosticextensionsd", NULL},
    {G(SYSTEM), "ClipServices.clipserviced", NULL},
};
enum { SERVICES = sizeof(kServices) / sizeof(kServices[0]) };

static void label_of(int i, char *buf, size_t cap) { snprintf(buf, cap, "com.apple.%s", kServices[i].label); }

// ---- Which services ----

bool sim_diet_parse_keep(const char *list, unsigned *kept, char *err_buf, size_t err_cap) {
  *kept = 0;
  for (const char *p = list; p && *p;) {
    size_t len = strcspn(p, ",");
    bool known = len == 3 && strncmp(p, "all", 3) == 0;
    if (known) *kept |= G(GROUPS) - 1;
    for (int i = 0; i < GROUPS && !known; i++) {
      if (strlen(kGroups[i]) == len && strncmp(p, kGroups[i], len) == 0) known = true, *kept |= G(i);
    }
    for (int i = 0; kAlwaysOn[i] && !known; i++) known = strlen(kAlwaysOn[i]) == len && strncmp(p, kAlwaysOn[i], len) == 0;
    if (!known) {
      char names[320];
      snprintf(err_buf, err_cap, "--ios-keep: unknown service '%.*s'; it takes %s or all", (int)len, p,
               sim_diet_names(G(GROUPS) - 1, names, sizeof(names)));
      return false;
    }
    p += len + (p[len] == ',');
  }
  return true;
}

const char *sim_diet_names(unsigned groups, char *buf, size_t cap) {
  size_t n = 0;
  buf[0] = '\0';
  for (int i = 0; i < GROUPS; i++) {
    if ((groups & G(i)) && n < cap) n += (size_t)snprintf(buf + n, cap - n, "%s%s", n ? "," : "", kGroups[i]);
  }
  return buf;
}

unsigned sim_diet_needed_by(const char *info_key) {
  static const struct { const char *start; unsigned groups; } uses[] = {
      {"NSPhotoLibrary", G(PHOTOS)},          {"NSContacts", G(CONTACTS)},       {"NSCalendars", G(CALENDAR)},
      {"NSReminders", G(CALENDAR)},           {"NSHealth", G(HEALTH)},           {"NSHomeKit", G(HOME)},
      {"NSAppleMusic", G(MUSIC)},             {"NSSpeechRecognition", G(SPEECH)}};
  for (size_t i = 0; i < sizeof(uses) / sizeof(uses[0]); i++) {
    if (strncmp(info_key, uses[i].start, strlen(uses[i].start)) == 0) return uses[i].groups;
  }
  return 0;
}

// Frameworks whose screens and calls need a service, but no usage text.
static unsigned needed_by_library(const char *name, size_t len) {
  static const struct { const char *framework; unsigned groups; } uses[] = {
      {"/PhotosUI.framework/", G(PHOTOS)},     {"/_PhotosUI_SwiftUI.framework/", G(PHOTOS)},  {"/ContactsUI.framework/", G(CONTACTS)},
      {"/EventKitUI.framework/", G(CALENDAR)}, {"/WatchConnectivity.framework/", G(WATCH)}};
  for (size_t i = 0; i < sizeof(uses) / sizeof(uses[0]); i++) {
    if (memmem(name, len, uses[i].framework, strlen(uses[i].framework))) return uses[i].groups;
  }
  return 0;
}

// One Mach-O image of 64 bits in little endian: its LC_LOAD_DYLIB and LC_LOAD_WEAK_DYLIB commands.
static unsigned needed_by_image(const uint8_t *image, size_t size) {
  uint32_t head[8];  // of a mach_header_64
  if (size < sizeof(head)) return 0;
  memcpy(head, image, sizeof(head));
  if (head[0] != 0xfeedfacf) return 0;
  unsigned needed = 0;
  size_t at = sizeof(head);
  for (uint32_t i = 0; i < head[4] && size - at >= 12; i++) {
    uint32_t cmd[3];  // the command, its size, and where the name starts in it
    memcpy(cmd, image + at, sizeof(cmd));
    if (cmd[1] < 8 || cmd[1] > size - at) break;
    if ((cmd[0] == 0xc || cmd[0] == 0x80000018) && cmd[2] < cmd[1]) needed |= needed_by_library((const char *)image + at + cmd[2], cmd[1] - cmd[2]);
    at += cmd[1];
  }
  return needed;
}

unsigned sim_diet_needed_by_binary(const char *path) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  struct stat st;
  if (fd < 0) return 0;
  void *map = (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size >= 32) ? mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0) : MAP_FAILED;
  close(fd);
  if (map == MAP_FAILED) return 0;
  const uint8_t *file = (const uint8_t *)map;
  size_t size = (size_t)st.st_size;
  unsigned needed = needed_by_image(file, size);
  if (memcmp(file, "\xca\xfe\xba\xbe", 4) == 0) {  // one for each processor: offset and size in big endian
    for (size_t at = 8, n = file[7]; n > 0 && size - at >= 20; n--, at += 20) {
      size_t start = (size_t)file[at + 8] << 24 | (size_t)file[at + 9] << 16 | (size_t)file[at + 10] << 8 | file[at + 11];
      if (start < size) needed |= needed_by_image(file + start, size - start);
    }
  }
  munmap(map, size);
  return needed;
}

unsigned sim_diet_for_permission(const char *name) {
  static const struct { const char *name; unsigned groups; } uses[] = {
      {"photos", G(PHOTOS)}, {"contacts", G(CONTACTS)}, {"calendar", G(CALENDAR)}, {"reminders", G(CALENDAR)}, {"media-library", G(MUSIC)}, {"siri", G(SIRI)}};
  for (size_t i = 0; i < sizeof(uses) / sizeof(uses[0]); i++) {
    if (strcasecmp(name, uses[i].name) == 0) return uses[i].groups;
  }
  return 0;
}

// ---- The overrides of a simulator that is off ----

// launchd_sim keeps them on the host, in a property list of label and boolean, which it reads when it starts.
#ifndef SIM_OVERRIDES_ROOT  // ios-install-check.py has its own
#define SIM_OVERRIDES_ROOT "/private/var/tmp"
#endif

static char *read_file(const char *path, bool *missing) {
  *missing = false;
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) {
    *missing = errno == ENOENT;
    return NULL;
  }
  struct stat st;
  char *text = (fstat(fd, &st) == 0 && st.st_size < 1 << 20) ? (char *)calloc(1, (size_t)st.st_size + 1) : NULL;
  if (text && read(fd, text, (size_t)st.st_size) != st.st_size) {
    free(text);
    text = NULL;
  }
  close(fd);
  return text;
}

static bool is_ours(const char *label, size_t len) {
  for (int i = 0; i < SERVICES; i++) {
    char ours[128];
    label_of(i, ours, sizeof(ours));
    if (strlen(ours) == len && strncmp(ours, label, len) == 0) return true;
  }
  return false;
}

// The entries of a store that are not ours, as they are. False when it is not such a list: then it is left alone.
static bool copy_others(FILE *out, const char *text) {
  const char *p = strstr(text, "<dict>");
  if (!p) return strstr(text, "<dict/>") || !text[strspn(text, " \r\n\t")];
  p += strlen("<dict>");
  for (;;) {
    p += strspn(p, " \r\n\t");
    if (strncmp(p, "</dict>", 7) == 0) return true;
    if (strncmp(p, "<key>", 5) != 0) return false;
    const char *label = p + 5, *end = strstr(label, "</key>");
    if (!end) return false;
    p = end + 6;
    p += strspn(p, " \r\n\t");
    bool on = strncmp(p, "<true/>", 7) == 0;
    if (!on && strncmp(p, "<false/>", 8) != 0) return false;
    p += on ? 7 : 8;
    if (!is_ours(label, (size_t)(end - label))) fprintf(out, "\t<key>%.*s</key>\n\t<%s/>\n", (int)(end - label), label, on ? "true" : "false");
  }
}

bool sim_diet_write_overrides(const char *udid, bool diet, unsigned kept) {
  char dir[PATH_MAX], path[PATH_MAX + 32], next[PATH_MAX + 64];
  snprintf(dir, sizeof(dir), SIM_OVERRIDES_ROOT "/com.apple.CoreSimulator.SimDevice.%s", udid);
  snprintf(path, sizeof(path), "%s/disabled.plist", dir);
  snprintf(next, sizeof(next), "%s.apksim-%ld", path, (long)getpid());
  bool missing = false;
  char *text = read_file(path, &missing);
  if (!text && !missing) return false;
  if (missing && !diet) return true;
  if (missing && mkdir(dir, 0700) != 0 && errno != EEXIST) return false;
  FILE *out = fopen(next, "wx");
  if (!out) {
    free(text);
    return false;
  }
  fputs("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
        "<plist version=\"1.0\">\n<dict>\n", out);
  bool ok = !text || copy_others(out, text);
  for (int i = 0; i < SERVICES && diet; i++) {
    if (!(kServices[i].groups & kept)) fprintf(out, "\t<key>com.apple.%s</key>\n\t<true/>\n", kServices[i].label);
  }
  fputs("</dict>\n</plist>\n", out);
  free(text);
  ok = !ferror(out) && ok;
  ok = fclose(out) == 0 && ok;
  ok = ok && rename(next, path) == 0;
  if (!ok) (void)unlink(next);
  return ok;
}

// ---- A booted simulator ----

// Marks the services that `launchctl list` has: lines of pid or -, status and label. False without such a list.
static bool read_loaded(const ApksimSimPool *pool, bool loaded[SERVICES], char *why, size_t why_cap) {
  const char *args[] = {"spawn", sim_pool_udid(pool), "launchctl", "list", NULL};
  char *out = NULL;
  memset(loaded, 0, SERVICES * sizeof(bool));
  int rc = sim_pool_simctl_why(pool, args, SIM_DIET_LIST_MS, &out, why, why_cap);
  bool any = false;
  for (char *line = out, *next; rc == 0 && line && *line; line = next) {
    size_t len = strcspn(line, "\r\n");
    next = line + len + strspn(line + len, "\r\n");
    line[len] = '\0';
    char *tab = strrchr(line, '\t');
    if (!tab) continue;
    any = true;
    for (int i = 0; i < SERVICES; i++) {
      char label[128];
      label_of(i, label, sizeof(label));
      if (strcmp(tab + 1, label) == 0) loaded[i] = true;
    }
  }
  free(out);
  if (rc == 0 && !any) snprintf(why, why_cap, "its answer has no list");
  return any;
}

// The job's property list in the runtime, or an empty string: a few services have none, and older runtimes lack others.
static const char *job_file(const ApksimSimPool *pool, int i, char *buf, size_t cap) {
  static const char *const dirs[] = {"LaunchDaemons", "NanoLaunchDaemons"};
  const char *root = sim_pool_runtime_root(pool);
  for (int d = 0; root[0] && d < 2; d++) {
    int n = kServices[i].file ? snprintf(buf, cap, "%s/System/Library/%s/%s", root, dirs[d], kServices[i].file)
                              : snprintf(buf, cap, "%s/System/Library/%s/com.apple.%s.plist", root, dirs[d], kServices[i].label);
    if (n > 0 && (size_t)n < cap && access(buf, R_OK) == 0) return buf;
  }
  buf[0] = '\0';
  return buf;
}

// `launchctl unload -w` stops a job and writes its override, and takes any number of them.
static bool stop_together(const ApksimSimPool *pool, const bool loaded[SERVICES], unsigned kept, char *why, size_t why_cap) {
  const char *args[SERVICES + 6] = {"spawn", sim_pool_udid(pool), "launchctl", "unload", "-w"};
  char *files[SERVICES];
  int n = 0;
  for (int i = 0; i < SERVICES; i++) {
    char path[PATH_MAX];
    if (!loaded[i] || (kServices[i].groups & kept) || !job_file(pool, i, path, sizeof(path))[0]) continue;
    if ((files[n] = strdup(path))) args[5 + n] = files[n], n++;
  }
  int rc = n ? sim_pool_simctl_why(pool, args, SIM_DIET_BATCH_MS, NULL, why, why_cap) : 0;
  for (int i = 0; i < n; i++) free(files[i]);
  return rc == 0;
}

typedef struct {
  const ApksimSimPool *pool;
  int todo[SERVICES], count;
  _Atomic int next, stopped, failed;
  int64_t until;
  pthread_mutex_t lock;
  char why[384];  // of the first that failed
} Singles;

static void *stop_singles(void *arg) {
  Singles *s = (Singles *)arg;
  for (int at; (at = atomic_fetch_add(&s->next, 1)) < s->count;) {
    // Where none of the first ones goes, as on a machine too busy to answer in time, the others only cost time.
    if (atomic_load(&s->stopped) == 0 && atomic_load(&s->failed) >= SIM_DIET_WORKERS) break;
    char target[160], why[300] = "";
    snprintf(target, sizeof(target), "system/com.apple.%s", kServices[s->todo[at]].label);
    const char *verbs[] = {"disable", "bootout"};  // the override first: the service can not come back in between
    int rc = 0;
    for (int v = 0; v < 2; v++) {
      int64_t left = (s->until - apksim_mono_nanos()) / 1000000;
      if (left <= 0) return NULL;
      const char *args[] = {"spawn", sim_pool_udid(s->pool), "launchctl", verbs[v], target, NULL};
      rc = sim_pool_simctl_why(s->pool, args, left < SIM_DIET_CALL_MS ? (int)left : SIM_DIET_CALL_MS, NULL, why, sizeof(why));
    }
    atomic_fetch_add(rc == 0 ? &s->stopped : &s->failed, 1);
    pthread_mutex_lock(&s->lock);
    if (rc != 0 && !s->why[0]) snprintf(s->why, sizeof(s->why), "%s: %s", target + strlen("system/"), why);
    pthread_mutex_unlock(&s->lock);
  }
  return NULL;
}

static void stop_one_by_one(const ApksimSimPool *pool, const bool loaded[SERVICES], unsigned kept, char *why, size_t why_cap) {
  Singles s = {.pool = pool, .until = apksim_mono_nanos() + SIM_DIET_TOTAL_MS * 1000000LL};
  for (int i = 0; i < SERVICES; i++) {
    if (loaded[i] && !(kServices[i].groups & kept)) s.todo[s.count++] = i;
  }
  pthread_mutex_init(&s.lock, NULL);
  pthread_t threads[SIM_DIET_WORKERS];
  int running = 0;
  while (running < SIM_DIET_WORKERS && running < s.count && pthread_create(&threads[running], NULL, stop_singles, &s) == 0) running++;
  for (int i = 0; i < running; i++) pthread_join(threads[i], NULL);
  pthread_mutex_destroy(&s.lock);
  if (s.why[0]) snprintf(why, why_cap, "%s", s.why);
}

static int count_loaded(const bool loaded[SERVICES], unsigned kept) {
  int n = 0;
  for (int i = 0; i < SERVICES; i++) n += loaded[i] && !(kServices[i].groups & kept);
  return n;
}

static bool unanswered(const char *why) {
  fprintf(stderr, "[apksim] warning: coresim diet: the simulator does not say which services it runs: %s\n", why);
  fflush(stderr);
  return false;
}

bool sim_diet_apply(const ApksimSimPool *pool, unsigned kept) {
  bool before[SERVICES], loaded[SERVICES];
  char why[384] = "";
  int64_t began = apksim_mono_nanos();
  if (!read_loaded(pool, loaded, why, sizeof(why))) return unanswered(why);
  memcpy(before, loaded, sizeof(before));
  int first = count_loaded(loaded, kept), left = first;
  if (left > 0) {
    bool together = stop_together(pool, loaded, kept, why, sizeof(why));
    if (!together) fprintf(stderr, "[apksim] coresim diet: stopping %d services in one call: %s\n", first, why);
    why[0] = '\0';
    if (!read_loaded(pool, loaded, why, sizeof(why))) return unanswered(why);
    left = count_loaded(loaded, kept);
  }
  if (left > 0) {
    char single[384] = "";
    stop_one_by_one(pool, loaded, kept, single, sizeof(single));
    if (!read_loaded(pool, loaded, why, sizeof(why))) return unanswered(why);
    left = count_loaded(loaded, kept);
    if (left > 0) fprintf(stderr, "[apksim] warning: coresim diet: %d services still run%s%s\n", left, single[0] ? ": " : "", single);
  }
  int known = 0, off = 0;  // of this runtime
  for (int i = 0; i < SERVICES; i++) {
    char path[PATH_MAX];
    if ((kServices[i].groups & kept) || (!before[i] && !job_file(pool, i, path, sizeof(path))[0])) continue;
    known++;
    off += !loaded[i];
  }
  char names[320];
  fprintf(stderr, "[apksim] coresim diet: %d of %d background services are off (%d since before the boot, %d stopped now) in %.1f s%s%s\n", off, known,
          off - (first - left), first - left, (double)(apksim_mono_nanos() - began) / 1e9, kept ? "; kept: " : "", sim_diet_names(kept, names, sizeof(names)));
  fflush(stderr);
  return true;
}

int sim_diet_still_disabled(const ApksimSimPool *pool) {
  const char *args[] = {"spawn", sim_pool_udid(pool), "launchctl", "print-disabled", "system", NULL};
  char *out = NULL;
  int n = -1;
  if (sim_pool_simctl(pool, args, SIM_DIET_LIST_MS, &out) == 0 && out && strstr(out, "disabled services")) {
    n = 0;
    for (int i = 0; i < SERVICES; i++) {
      char entry[160];  // and => true from older runtimes
      int len = snprintf(entry, sizeof(entry), "\"com.apple.%s\" => ", kServices[i].label);
      const char *at = strstr(out, entry);
      n += at && (strncmp(at + len, "disabled", 8) == 0 || strncmp(at + len, "true", 4) == 0);
    }
  }
  free(out);
  return n;
}
