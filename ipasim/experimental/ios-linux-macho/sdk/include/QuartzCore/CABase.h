#ifndef CABASE_H
#define CABASE_H
#include <CoreGraphics/CGBase.h>
#include <stdbool.h>
#include <stdint.h>
#include <sys/cdefs.h>
#include <CoreFoundation/CoreFoundation.h>
#define CA_EXTERN CG_EXTERN
#define CA_EXTERN_C_BEGIN __BEGIN_DECLS
#define CA_EXTERN_C_END __END_DECLS
CF_ASSUME_NONNULL_BEGIN
CA_EXTERN CFTimeInterval CACurrentMediaTime(void);
CF_ASSUME_NONNULL_END
#endif
