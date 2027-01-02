// Names of Darwin's that swift-foundation uses and the SDK does not declare.
#pragma once
#include <sys/param.h>
#include <sys/types.h>
#include <sys/attr.h>
#include <errno.h>
#include <mach/mach.h>
#include <pwd.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
enum vtype { VNON, VREG, VDIR, VBLK, VCHR, VLNK, VSOCK, VFIFO };
#ifndef MAXSYMLINKS
#define MAXSYMLINKS 32
#endif
char *mktemp(char *);
static inline kern_return_t vm_copy(mach_port_t task, vm_address_t from, vm_size_t size, vm_address_t to) {
  memmove((void *)to, (const void *)from, size);
  return KERN_SUCCESS;
}
static inline int pthread_getugid_np(uid_t *uid, gid_t *gid) {
  *uid = geteuid(), *gid = getegid();
  return 0;
}
// There are no groups here, and one user.
struct group {
  char *gr_name, *gr_passwd;
  gid_t gr_gid;
  char **gr_mem;
};
static inline int getgrnam_r(const char *name, struct group *g, char *buffer, size_t size, struct group **found) { return *found = NULL, 0; }
static inline int getgrgid_r(gid_t gid, struct group *g, char *buffer, size_t size, struct group **found) { return *found = NULL, 0; }
static inline int getpwnam_r(const char *name, struct passwd *p, char *buffer, size_t size, struct passwd **found) {
  struct passwd *user = getpwnam(name);
  if (!user) return *found = NULL, 0;
  return getpwuid_r(user->pw_uid, p, buffer, size, found);
}
#ifndef _SC_GETGR_R_SIZE_MAX
#define _SC_GETGR_R_SIZE_MAX 70
#endif
