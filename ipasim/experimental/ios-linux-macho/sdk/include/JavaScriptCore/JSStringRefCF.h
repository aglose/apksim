#ifndef APX_JSSTRINGREFCF_H
#define APX_JSSTRINGREFCF_H
#include <CoreFoundation/CoreFoundation.h>
#include <JavaScriptCore/JSBase.h>
JS_EXPORT JSStringRef JSStringCreateWithCFString(CFStringRef string);
JS_EXPORT CFStringRef JSStringCopyCFString(CFAllocatorRef alloc, JSStringRef string) CF_RETURNS_RETAINED;
#endif
