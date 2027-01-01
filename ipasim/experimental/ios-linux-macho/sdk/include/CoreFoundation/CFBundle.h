#ifndef APX_CFBUNDLE_H
#define APX_CFBUNDLE_H
#include <CoreFoundation/CFURL.h>
typedef struct CF_BRIDGED_MUTABLE_TYPE(NSBundle) __CFBundle *CFBundleRef;
CF_EXTERN_C_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
extern const CFStringRef kCFBundleInfoDictionaryVersionKey, kCFBundleExecutableKey, kCFBundleIdentifierKey,
    kCFBundleVersionKey, kCFBundleDevelopmentRegionKey, kCFBundleNameKey, kCFBundleLocalizationsKey;
CFBundleRef CFBundleGetMainBundle(void);
CFBundleRef CFBundleGetBundleWithIdentifier(CFStringRef bundleID);
CFTypeRef CFBundleGetValueForInfoDictionaryKey(CFBundleRef bundle, CFStringRef key);
CFDictionaryRef CFBundleGetInfoDictionary(CFBundleRef bundle);
CFStringRef CFBundleGetIdentifier(CFBundleRef bundle);
CFURLRef CFBundleCopyBundleURL(CFBundleRef bundle);
CFURLRef CFBundleCopyResourcesDirectoryURL(CFBundleRef bundle);
CFURLRef CFBundleCopyResourceURL(CFBundleRef bundle, CFStringRef resourceName, CFStringRef resourceType,
                                 CFStringRef subDir);
CFStringRef CFBundleCopyLocalizedString(CFBundleRef bundle, CFStringRef key, CFStringRef value, CFStringRef tableName);
CF_IMPLICIT_BRIDGING_DISABLED
CF_EXTERN_C_END
#endif
