#ifndef APX_CFPREFERENCES_H
#define APX_CFPREFERENCES_H
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFString.h>
CF_EXTERN_C_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
extern const CFStringRef kCFPreferencesCurrentApplication, kCFPreferencesAnyApplication,
    kCFPreferencesCurrentUser, kCFPreferencesAnyUser, kCFPreferencesCurrentHost, kCFPreferencesAnyHost;
CFPropertyListRef CFPreferencesCopyAppValue(CFStringRef key, CFStringRef applicationID);
void CFPreferencesSetAppValue(CFStringRef key, CFPropertyListRef value, CFStringRef applicationID);
CFArrayRef CFPreferencesCopyKeyList(CFStringRef applicationID, CFStringRef userName, CFStringRef hostName);
Boolean CFPreferencesAppSynchronize(CFStringRef applicationID);
Boolean CFPreferencesGetAppBooleanValue(CFStringRef key, CFStringRef applicationID,
                                        Boolean *keyExistsAndHasValidFormat);
CFIndex CFPreferencesGetAppIntegerValue(CFStringRef key, CFStringRef applicationID,
                                        Boolean *keyExistsAndHasValidFormat);
CF_IMPLICIT_BRIDGING_DISABLED
CF_EXTERN_C_END
#endif
