#ifndef CTFONTMANAGER_H
#define CTFONTMANAGER_H
#include <CoreText/CTFontDescriptor.h>
typedef CF_ENUM(uint32_t, CTFontManagerScope) {
  kCTFontManagerScopeNone = 0,
  kCTFontManagerScopeProcess = 1,
  kCTFontManagerScopePersistent = 2,
};
typedef CF_ENUM(CFIndex, CTFontManagerError) {
  kCTFontManagerErrorFileNotFound = 101,
  kCTFontManagerErrorUnrecognizedFormat = 103,
  kCTFontManagerErrorAlreadyRegistered = 105,
  kCTFontManagerErrorNotRegistered = 201,
};
CG_BEGIN_AUDITED
CG_EXTERN const CFStringRef kCTFontManagerErrorDomain;
CG_EXTERN CFArrayRef CTFontManagerCopyAvailablePostScriptNames(void);
CG_EXTERN CFArrayRef CTFontManagerCopyAvailableFontFamilyNames(void);
CG_EXTERN CFArrayRef _Nullable CTFontManagerCreateFontDescriptorsFromURL(CFURLRef fileURL);
CG_EXTERN CTFontDescriptorRef _Nullable CTFontManagerCreateFontDescriptorFromData(CFDataRef data);
CG_EXTERN bool CTFontManagerRegisterFontsForURL(CFURLRef fontURL, CTFontManagerScope scope, CFErrorRef *_Nullable error);
CG_EXTERN bool CTFontManagerUnregisterFontsForURL(CFURLRef fontURL, CTFontManagerScope scope, CFErrorRef *_Nullable error);
CG_EXTERN bool CTFontManagerRegisterGraphicsFont(CGFontRef font, CFErrorRef *_Nullable error);
CG_EXTERN bool CTFontManagerUnregisterGraphicsFont(CGFontRef font, CFErrorRef *_Nullable error);
CG_END_AUDITED
#endif
