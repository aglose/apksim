#ifndef APX_NL_TYPES_H
#define APX_NL_TYPES_H
#include <sys/cdefs.h>
typedef struct { void *__data; int __size; } *nl_catd;
#define NL_CAT_LOCALE 1
__BEGIN_DECLS
nl_catd catopen(const char *, int);
char *catgets(nl_catd, int, int, const char *);
int catclose(nl_catd);
__END_DECLS
#endif
