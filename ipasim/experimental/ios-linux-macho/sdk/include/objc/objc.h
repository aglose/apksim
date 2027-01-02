#ifndef APX_OBJC_OBJC_H
#define APX_OBJC_OBJC_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/cdefs.h>
#include <objc/objc-api.h>
typedef struct objc_class *Class;
struct objc_object { Class isa; };
typedef struct objc_object *id;
typedef struct objc_selector *SEL;
typedef void (*IMP)(void);
typedef bool BOOL;
#define OBJC_BOOL_IS_BOOL 1
#define YES __objc_yes
#define NO __objc_no
#define Nil __DARWIN_NULL_OBJ
#define nil __DARWIN_NULL_OBJ
#ifdef __cplusplus
#define __DARWIN_NULL_OBJ nullptr
#else
#define __DARWIN_NULL_OBJ ((void *)0)
#endif
#define OBJC_EXPORT extern
#define __strong_ref
#endif
