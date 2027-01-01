// Plugins: what the base image lacks, in a folder that the user names (PLUGINS.md). The names are apksim's for Android, where one is a JAR.
//
// A folder holds apksim-plugin.properties, lines of KEY=VALUE:
//     api=1                         the capability's version, one of those below
//     id=opengl                     [a-z][a-z0-9.-]*
//     platform=ios-linux
//     arch=arm64
//     provides=opengles             a capability, one of those below
//     library=lib/libOSMesa.so.8    or helper=bin/NAME, from the folder on; which of them the capability says
// Empty lines and lines that begin with # are left out, and so is a key that the runner does not know.
//
// To use one, for instance in video.c:
//     void *lib = apx_plugin_open(APX_CAP_MEDIA_DECODER, APX_API_MEDIA_DECODER);  // at the first use, never at the start
//     if (!lib) return NULL;                                                     // the gap has been told already
//     decode = (typeof(decode))dlsym(lib, "name");
// and for a program: const ApxPlugin *p = apx_plugin_for(APX_CAP_WEB_ENGINE); if (!p) { apx_plugin_gap(APX_CAP_WEB_ENGINE); ... }
// then start p->path, whose files lie in p->dir, and tell apx_plugin_opened(p).
#ifndef APX_PLUGIN_H
#define APX_PLUGIN_H
#include <stdbool.h>

// Every capability with the version of what the runner calls: another number once a plugin made for the old one would not do any more.
// A new capability is a line here and one in `capabilities` of plugin.c.
#define APX_CAP_OPENGLES "opengles"            // library: Mesa's OSMesaGetProcAddress and what gles.c takes from it
#define APX_CAP_MEDIA_DECODER "media-decoder"  // library
#define APX_CAP_WEB_ENGINE "web-engine"        // helper
enum { APX_API_OPENGLES = 1, APX_API_MEDIA_DECODER = 1, APX_API_WEB_ENGINE = 1 };

typedef struct {
  const char *id, *capability;
  const char *dir;   // the plugin's folder and the library or program in it: absolute, without links
  const char *path;
  bool helper;       // path is a program for a process of its own. Starting it is up to whoever needs it
  int api;
} ApxPlugin;

// The plugin that was named for this launch and has the capability; NULL, and no gap, if there is none. It opens nothing.
const ApxPlugin *apx_plugin_for(const char *capability);

// Opens the library of the plugin, once, whichever thread is first; the others wait. The handle is for dlsym and is never closed. NULL,
// after a gap that says why: no such plugin, or the library does not open here. A failure is final too. api: the caller's APX_API_...
// Its symbols are seen by nobody else (RTLD_LOCAL), and its own come before the runner's of the same name (RTLD_DEEPBIND). The libraries
// that it brings must find each other by a RUNPATH of $ORIGIN, as the runner sets no path; one that the process has already, by its
// soname, is used and not the plugin's.
void *apx_plugin_open(const char *capability, int api);

void apx_plugin_gap(const char *capability);   // "OpenGL ES (the plugin "opengl" is not there: PLUGINS.md)"
void apx_plugin_opened(const ApxPlugin *p);    // for a program that was started: `plugins` says open

// ---- For main.c ----
// Notes one ID or DIR of --plugin; reads nothing yet.
void apx_plugin_name(const char *which);
// Reads and checks all that were named, those of APKSIM_IOS_PLUGINS first; NULL, or the sentence with which the runner ends. A process that
// was replaced (`restart`) gives the folders that the first one had, as apx_plugin_dirs told them, instead.
char *apx_plugin_configure(const char *dirs);
char *apx_plugin_dirs(void);  // one per line, malloc'd; NULL without a plugin
char *apx_plugins_text(void);  // the command `plugins`, malloc'd: one per line, or `none`
#endif
