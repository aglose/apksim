#ifndef APX_PWD_H
#define APX_PWD_H
#include <sys/cdefs.h>
#include <sys/types.h>
#include <time.h>
struct passwd { char *pw_name, *pw_passwd; uid_t pw_uid; gid_t pw_gid; time_t pw_change; char *pw_class, *pw_gecos, *pw_dir, *pw_shell; time_t pw_expire; };
__BEGIN_DECLS
struct passwd *getpwuid(uid_t), *getpwnam(const char *);
int getpwuid_r(uid_t, struct passwd *, char *, size_t, struct passwd **);
__END_DECLS
#endif
