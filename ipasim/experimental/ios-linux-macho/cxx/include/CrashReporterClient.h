// libc++ and libc++abi look for this header of Apple's: the message they leave before they abort goes into the runner's
// crash report.
#pragma once
#include <sys/cdefs.h>
__BEGIN_DECLS
void apx_crash_message(const char *why);  // runtime/apx.h
__END_DECLS
#define CRSetCrashLogMessage(s) apx_crash_message(s)
