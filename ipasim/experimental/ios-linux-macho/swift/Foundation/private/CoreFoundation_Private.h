// What swift-foundation asks of Apple's CoreFoundation beyond its public headers; see ForSwiftFoundation.h.
#pragma once
#include <CoreFoundation/CoreFoundation.h>
CF_EXTERN_C_BEGIN
// The parts of a URL, with their escapes replaced or not.
CFStringRef _CFURLCopyUserName(CFURLRef url, Boolean unescape);
CFStringRef _CFURLCopyPassword(CFURLRef url, Boolean unescape);
CFStringRef _CFURLCopyHostName(CFURLRef url, Boolean unescape);
CFStringRef _CFURLCopyPath(CFURLRef url, Boolean unescape);
CFStringRef _CFURLCopyQueryString(CFURLRef url, Boolean unescape);
CFStringRef _CFURLCopyFragment(CFURLRef url, Boolean unescape);
CFURLRef _CFURLCreateCopyAppendingPathComponent(CFURLRef url, CFStringRef component, Boolean isDirectory);
CF_IMPLICIT_BRIDGING_ENABLED
typedef CFStringRef CFLocaleIdentifier CF_EXTENSIBLE_STRING_ENUM;
CFLocaleIdentifier CFLocaleCreateCanonicalLocaleIdentifierFromString(CFAllocatorRef a, CFStringRef s);
CFLocaleIdentifier CFLocaleCreateCanonicalLanguageIdentifierFromString(CFAllocatorRef a, CFStringRef s);
CF_IMPLICIT_BRIDGING_DISABLED
CFPropertyListRef CFPreferencesCopyValue(CFStringRef key, CFStringRef app, CFStringRef user, CFStringRef host);
CFDictionaryRef __CFXPreferencesCopyCurrentApplicationStateWithDeadlockAvoidance(Boolean *wouldDeadlock);
extern const CFNotificationName kCFLocaleCurrentLocaleDidChangeNotification, kCFTimeZoneSystemTimeZoneDidChangeNotification;
static inline void _CFNotificationCenterInitializeDependentNotificationIfNecessary(CFStringRef name) {}  // the device's settings do not change
#define APX_PREFERENCE(type, name) type __CFLocalePrefs##name
APX_PREFERENCE(CFArrayRef, CopyAppleLanguages)(CFDictionaryRef prefs);
APX_PREFERENCE(CFStringRef, CopyAppleLocale)(CFDictionaryRef prefs);
APX_PREFERENCE(Boolean, AppleMetricUnitsIsMetric)(CFDictionaryRef prefs, Boolean *exists);
APX_PREFERENCE(Boolean, AppleMeasurementUnitsIsCm)(CFDictionaryRef prefs, Boolean *exists);
APX_PREFERENCE(Boolean, AppleTemperatureUnitIsC)(CFDictionaryRef prefs, Boolean *exists);
APX_PREFERENCE(Boolean, AppleForce24HourTime)(CFDictionaryRef prefs, Boolean *exists);
APX_PREFERENCE(Boolean, AppleForce12HourTime)(CFDictionaryRef prefs, Boolean *exists);
APX_PREFERENCE(CFStringRef, CopyAppleCollationOrder)(CFDictionaryRef prefs);
APX_PREFERENCE(CFStringRef, CopyCountry)(CFDictionaryRef prefs);
APX_PREFERENCE(CFDictionaryRef, CopyAppleICUDateTimeSymbols)(CFDictionaryRef prefs);
APX_PREFERENCE(CFDictionaryRef, CopyAppleICUDateFormatStrings)(CFDictionaryRef prefs);
APX_PREFERENCE(CFDictionaryRef, CopyAppleICUTimeFormatStrings)(CFDictionaryRef prefs);
APX_PREFERENCE(CFDictionaryRef, CopyAppleICUNumberFormatStrings)(CFDictionaryRef prefs);
APX_PREFERENCE(CFDictionaryRef, CopyAppleICUNumberSymbols)(CFDictionaryRef prefs);
APX_PREFERENCE(CFDictionaryRef, CopyAppleFirstWeekday)(CFDictionaryRef prefs);
APX_PREFERENCE(CFDictionaryRef, CopyAppleMinDaysInFirstWeek)(CFDictionaryRef prefs);
#undef APX_PREFERENCE
// Of one character: its compatibility decomposition in place; its canonical one's characters, and how many.
Boolean CFUniCharCompatibilityDecompose(UTF32Char *characters, CFIndex length, CFIndex max);
CFIndex CFUniCharDecomposeCharacter(UTF32Char character, UTF32Char *decomposed, CFIndex max);
CF_EXTERN_C_END
