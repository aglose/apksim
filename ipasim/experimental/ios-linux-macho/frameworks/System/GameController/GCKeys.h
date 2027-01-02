// The keys: the constant of its code, that of its name, and its usage in the USB HID table's page 7 (Keyboard/Keypad).
#ifndef APX_GCKEYS_H
#define APX_GCKEYS_H
#define APX_GC_KEYS(K) \
  K(KeyA, A, 0x04) K(KeyB, B, 0x05) K(KeyC, C, 0x06) K(KeyD, D, 0x07) K(KeyE, E, 0x08) K(KeyF, F, 0x09) K(KeyG, G, 0x0A) \
  K(KeyH, H, 0x0B) K(KeyI, I, 0x0C) K(KeyJ, J, 0x0D) K(KeyK, K, 0x0E) K(KeyL, L, 0x0F) K(KeyM, M, 0x10) K(KeyN, N, 0x11) \
  K(KeyO, O, 0x12) K(KeyP, P, 0x13) K(KeyQ, Q, 0x14) K(KeyR, R, 0x15) K(KeyS, S, 0x16) K(KeyT, T, 0x17) K(KeyU, U, 0x18) \
  K(KeyV, V, 0x19) K(KeyW, W, 0x1A) K(KeyX, X, 0x1B) K(KeyY, Y, 0x1C) K(KeyZ, Z, 0x1D) K(One, One, 0x1E) K(Two, Two, 0x1F) \
  K(Three, Three, 0x20) K(Four, Four, 0x21) K(Five, Five, 0x22) K(Six, Six, 0x23) K(Seven, Seven, 0x24) K(Eight, Eight, 0x25) \
  K(Nine, Nine, 0x26) K(Zero, Zero, 0x27) K(Tab, Tab, 0x2B) K(Spacebar, Spacebar, 0x2C) K(Hyphen, Hyphen, 0x2D) \
  K(EqualSign, EqualSign, 0x2E) K(OpenBracket, OpenBracket, 0x2F) K(CloseBracket, CloseBracket, 0x30) \
  K(Backslash, Backslash, 0x31) K(NonUSPound, NonUSPound, 0x32) K(Semicolon, Semicolon, 0x33) K(Quote, Quote, 0x34) \
  K(GraveAccentAndTilde, GraveAccentAndTilde, 0x35) K(Comma, Comma, 0x36) K(Period, Period, 0x37) K(Slash, Slash, 0x38) \
  K(CapsLock, CapsLock, 0x39) K(DeleteOrBackspace, DeleteOrBackspace, 0x2A) K(Escape, Escape, 0x29) \
  K(ReturnOrEnter, ReturnOrEnter, 0x28) K(NonUSBackslash, NonUSBackslash, 0x64) K(Application, Application, 0x65) \
  K(Power, Power, 0x66) K(F1, F1, 0x3A) K(F2, F2, 0x3B) K(F3, F3, 0x3C) K(F4, F4, 0x3D) K(F5, F5, 0x3E) K(F6, F6, 0x3F) \
  K(F7, F7, 0x40) K(F8, F8, 0x41) K(F9, F9, 0x42) K(F10, F10, 0x43) K(F11, F11, 0x44) K(F12, F12, 0x45) K(F13, F13, 0x68) \
  K(F14, F14, 0x69) K(F15, F15, 0x6A) K(F16, F16, 0x6B) K(F17, F17, 0x6C) K(F18, F18, 0x6D) K(F19, F19, 0x6E) K(F20, F20, 0x6F) \
  K(PrintScreen, PrintScreen, 0x46) K(ScrollLock, ScrollLock, 0x47) K(Pause, Pause, 0x48) K(Insert, Insert, 0x49) \
  K(Home, Home, 0x4A) K(PageUp, PageUp, 0x4B) K(DeleteForward, DeleteForward, 0x4C) K(End, End, 0x4D) \
  K(PageDown, PageDown, 0x4E) K(RightArrow, RightArrow, 0x4F) K(LeftArrow, LeftArrow, 0x50) K(DownArrow, DownArrow, 0x51) \
  K(UpArrow, UpArrow, 0x52) K(KeypadNumLock, KeypadNumLock, 0x53) K(KeypadSlash, KeypadSlash, 0x54) \
  K(KeypadAsterisk, KeypadAsterisk, 0x55) K(KeypadHyphen, KeypadHyphen, 0x56) K(KeypadPlus, KeypadPlus, 0x57) \
  K(KeypadEnter, KeypadEnter, 0x58) K(Keypad1, Keypad1, 0x59) K(Keypad2, Keypad2, 0x5A) K(Keypad3, Keypad3, 0x5B) \
  K(Keypad4, Keypad4, 0x5C) K(Keypad5, Keypad5, 0x5D) K(Keypad6, Keypad6, 0x5E) K(Keypad7, Keypad7, 0x5F) \
  K(Keypad8, Keypad8, 0x60) K(Keypad9, Keypad9, 0x61) K(Keypad0, Keypad0, 0x62) K(KeypadPeriod, KeypadPeriod, 0x63) \
  K(KeypadEqualSign, KeypadEqualSign, 0x67) K(International1, International1, 0x87) K(International2, International2, 0x88) \
  K(International3, International3, 0x89) K(International4, International4, 0x8A) K(International5, International5, 0x8B) \
  K(International6, International6, 0x8C) K(International7, International7, 0x8D) K(International8, International8, 0x8E) \
  K(International9, International9, 0x8F) K(LANG1, LANG1, 0x90) K(LANG2, LANG2, 0x91) K(LANG3, LANG3, 0x92) \
  K(LANG4, LANG4, 0x93) K(LANG5, LANG5, 0x94) K(LANG6, LANG6, 0x95) K(LANG7, LANG7, 0x96) K(LANG8, LANG8, 0x97) \
  K(LANG9, LANG9, 0x98) K(LeftControl, LeftControl, 0xE0) K(LeftShift, LeftShift, 0xE1) K(LeftAlt, LeftAlt, 0xE2) \
  K(LeftGUI, LeftGUI, 0xE3) K(RightControl, RightControl, 0xE4) K(RightShift, RightShift, 0xE5) K(RightAlt, RightAlt, 0xE6) \
  K(RightGUI, RightGUI, 0xE7)
#endif
