// libandroid's <android/configuration.h> (AConfiguration_*) for loaded ELF code, on macOS and Linux alike.
// Follows AOSP's ResTable_config layout/bitfields, diff, and non-locale match/isBetterThan semantics (including
// AOSP's configuration.cpp direction where AConfiguration_isBetterThan(base, test, req) returns whether base is
// better than test). Locale matching and ranking are an approximation that compares language, explicit script,
// country, variant, and numbering system directly without AOSP's CLDR likely-script or region-distance tables.
// AConfiguration_fromAssetManager reads the active ResTable_config of the Java AssetManager through assets.c /
// dev.apksim.NativeAssets, and resets to zeroed ACONFIGURATION_*_ANY defaults when the AAssetManager is NULL or
// detached.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "elfloader.h"

enum {
  ACONFIG_KEYSHIDDEN_NO = 0x01,
  ACONFIG_KEYSHIDDEN_SOFT = 0x03,
  ACONFIG_SCREENSIZE_NORMAL = 0x02,
  ACONFIG_DENSITY_MEDIUM = 160,
  ACONFIG_DENSITY_ANY = 0xfffe,

  ACONFIG_MCC = 0x0001,
  ACONFIG_MNC = 0x0002,
  ACONFIG_LOCALE = 0x0004,
  ACONFIG_TOUCHSCREEN = 0x0008,
  ACONFIG_KEYBOARD = 0x0010,
  ACONFIG_KEYBOARD_HIDDEN = 0x0020,
  ACONFIG_NAVIGATION = 0x0040,
  ACONFIG_ORIENTATION = 0x0080,
  ACONFIG_DENSITY = 0x0100,
  ACONFIG_SCREEN_SIZE = 0x0200,
  ACONFIG_VERSION = 0x0400,
  ACONFIG_SCREEN_LAYOUT = 0x0800,
  ACONFIG_UI_MODE = 0x1000,
  ACONFIG_SMALLEST_SCREEN_SIZE = 0x2000,
  ACONFIG_LAYOUTDIR = 0x4000,
  ACONFIG_SCREEN_ROUND = 0x8000,
  ACONFIG_COLOR_MODE = 0x10000,
  ACONFIG_GRAMMATICAL_GENDER = 0x20000,
};

typedef struct AConfiguration {
  uint16_t mcc;
  uint16_t mnc;
  char language[2];
  char country[2];
  uint8_t orientation;
  uint8_t touchscreen;
  uint16_t density;
  uint8_t keyboard;
  uint8_t navigation;
  uint8_t inputFlags;  // bits 0..1: keysHidden, bits 2..3: navHidden
  uint16_t screenWidth;
  uint16_t screenHeight;
  uint16_t sdkVersion;
  uint16_t minorVersion;
  uint8_t screenLayout;  // bits 0..3: screenSize, bits 4..5: screenLong, bits 6..7: layoutDir
  uint8_t uiMode;        // bits 0..3: uiModeType, bits 4..5: uiModeNight
  uint16_t smallestScreenWidthDp;
  uint16_t screenWidthDp;
  uint16_t screenHeightDp;
  uint8_t screenLayout2;          // bits 0..1: screenRound
  uint8_t colorMode;              // bits 0..1: wideColorGamut, bits 2..3: hdr
  uint8_t grammaticalInflection;  // bits 0..1: grammaticalGender
  char localeScript[4];
  char localeVariant[8];
  char localeNumberingSystem[8];
  uint8_t localeScriptWasComputed;
} AConfiguration;

static void unpack4(int32_t word, char out[4]) {
  out[0] = (char)(word & 0xff);
  out[1] = (char)((word >> 8) & 0xff);
  out[2] = (char)((word >> 16) & 0xff);
  out[3] = (char)((word >> 24) & 0xff);
}

static AConfiguration *aconfig_new(void) { return calloc(1, sizeof(AConfiguration)); }

static void aconfig_delete(AConfiguration *config) { free(config); }

static void aconfig_copy(AConfiguration *dest, AConfiguration *src) {
  if (dest && src) *dest = *src;
}

static void aconfig_from_asset_manager(AConfiguration *out, void *am) {
  if (!out) return;
  memset(out, 0, sizeof *out);
  int32_t v[ACONFIG_WIRE_INTS];
  if (!am || !assets_read_configuration(am, v)) return;
  out->mcc = (uint16_t)v[0];
  out->mnc = (uint16_t)v[1];
  out->language[0] = (char)(v[2] & 0xff);
  out->language[1] = (char)((v[2] >> 8) & 0xff);
  out->country[0] = (char)(v[3] & 0xff);
  out->country[1] = (char)((v[3] >> 8) & 0xff);
  out->orientation = (uint8_t)v[4];
  out->touchscreen = (uint8_t)v[5];
  out->density = (uint16_t)v[6];
  out->keyboard = (uint8_t)v[7];
  out->navigation = (uint8_t)v[8];
  out->inputFlags = (uint8_t)v[9];
  out->screenWidth = (uint16_t)v[10];
  out->screenHeight = (uint16_t)v[11];
  out->sdkVersion = (uint16_t)v[12];
  out->minorVersion = (uint16_t)v[13];
  out->screenLayout = (uint8_t)v[14];
  out->uiMode = (uint8_t)v[15];
  out->smallestScreenWidthDp = (uint16_t)v[16];
  out->screenWidthDp = (uint16_t)v[17];
  out->screenHeightDp = (uint16_t)v[18];
  out->screenLayout2 = (uint8_t)v[19];
  out->colorMode = (uint8_t)v[20];
  out->grammaticalInflection = (uint8_t)(v[21] & 0x03);
  unpack4(v[22], out->localeScript);
  unpack4(v[23], out->localeVariant);
  unpack4(v[24], out->localeVariant + 4);
  unpack4(v[25], out->localeNumberingSystem);
  unpack4(v[26], out->localeNumberingSystem + 4);
  out->localeScriptWasComputed = (uint8_t)(v[27] != 0);
}

static int32_t aconfig_get_mcc(AConfiguration *c) { return c ? c->mcc : 0; }
static void aconfig_set_mcc(AConfiguration *c, int32_t mcc) {
  if (c) c->mcc = (uint16_t)mcc;
}

static int32_t aconfig_get_mnc(AConfiguration *c) { return c ? c->mnc : 0; }
static void aconfig_set_mnc(AConfiguration *c, int32_t mnc) {
  if (c) c->mnc = (uint16_t)mnc;
}

static void aconfig_get_language(AConfiguration *c, char *out) {
  if (!out) return;
  out[0] = c ? c->language[0] : 0;
  out[1] = c ? c->language[1] : 0;
}

static void aconfig_set_language(AConfiguration *c, const char *lang) {
  if (!c) return;
  if (!lang || !lang[0]) {
    c->language[0] = 0;
    c->language[1] = 0;
  } else {
    c->language[0] = lang[0];
    c->language[1] = lang[1];
  }
  if (c->localeScriptWasComputed) {
    memset(c->localeScript, 0, sizeof c->localeScript);
    c->localeScriptWasComputed = 0;
  }
}

static void aconfig_get_country(AConfiguration *c, char *out) {
  if (!out) return;
  out[0] = c ? c->country[0] : 0;
  out[1] = c ? c->country[1] : 0;
}

static void aconfig_set_country(AConfiguration *c, const char *country) {
  if (!c) return;
  if (!country || !country[0]) {
    c->country[0] = 0;
    c->country[1] = 0;
  } else {
    c->country[0] = country[0];
    c->country[1] = country[1];
  }
  if (c->localeScriptWasComputed) {
    memset(c->localeScript, 0, sizeof c->localeScript);
    c->localeScriptWasComputed = 0;
  }
}

static int32_t aconfig_get_orientation(AConfiguration *c) { return c ? c->orientation : 0; }
static void aconfig_set_orientation(AConfiguration *c, int32_t v) {
  if (c) c->orientation = (uint8_t)v;
}

static int32_t aconfig_get_touchscreen(AConfiguration *c) { return c ? c->touchscreen : 0; }
static void aconfig_set_touchscreen(AConfiguration *c, int32_t v) {
  if (c) c->touchscreen = (uint8_t)v;
}

static int32_t aconfig_get_density(AConfiguration *c) { return c ? c->density : 0; }
static void aconfig_set_density(AConfiguration *c, int32_t v) {
  if (c) c->density = (uint16_t)v;
}

static int32_t aconfig_get_keyboard(AConfiguration *c) { return c ? c->keyboard : 0; }
static void aconfig_set_keyboard(AConfiguration *c, int32_t v) {
  if (c) c->keyboard = (uint8_t)v;
}

static int32_t aconfig_get_navigation(AConfiguration *c) { return c ? c->navigation : 0; }
static void aconfig_set_navigation(AConfiguration *c, int32_t v) {
  if (c) c->navigation = (uint8_t)v;
}

static int32_t aconfig_get_keys_hidden(AConfiguration *c) { return c ? (c->inputFlags & 0x03) : 0; }
static void aconfig_set_keys_hidden(AConfiguration *c, int32_t v) {
  if (c) c->inputFlags = (uint8_t)((c->inputFlags & ~0x03) | (v & 0x03));
}

static int32_t aconfig_get_nav_hidden(AConfiguration *c) { return c ? ((c->inputFlags & 0x0c) >> 2) : 0; }
static void aconfig_set_nav_hidden(AConfiguration *c, int32_t v) {
  if (c) c->inputFlags = (uint8_t)((c->inputFlags & ~0x0c) | ((v << 2) & 0x0c));
}

static int32_t aconfig_get_sdk_version(AConfiguration *c) { return c ? c->sdkVersion : 0; }
static void aconfig_set_sdk_version(AConfiguration *c, int32_t v) {
  if (c) c->sdkVersion = (uint16_t)v;
}

static int32_t aconfig_get_screen_size(AConfiguration *c) { return c ? (c->screenLayout & 0x0f) : 0; }
static void aconfig_set_screen_size(AConfiguration *c, int32_t v) {
  if (c) c->screenLayout = (uint8_t)((c->screenLayout & ~0x0f) | (v & 0x0f));
}

static int32_t aconfig_get_screen_long(AConfiguration *c) { return c ? ((c->screenLayout & 0x30) >> 4) : 0; }
static void aconfig_set_screen_long(AConfiguration *c, int32_t v) {
  if (c) c->screenLayout = (uint8_t)((c->screenLayout & ~0x30) | ((v << 4) & 0x30));
}

static int32_t aconfig_get_screen_round(AConfiguration *c) { return c ? (c->screenLayout2 & 0x03) : 0; }

static int32_t aconfig_get_ui_mode_type(AConfiguration *c) { return c ? (c->uiMode & 0x0f) : 0; }
static void aconfig_set_ui_mode_type(AConfiguration *c, int32_t v) {
  if (c) c->uiMode = (uint8_t)((c->uiMode & ~0x0f) | (v & 0x0f));
}

static int32_t aconfig_get_ui_mode_night(AConfiguration *c) { return c ? ((c->uiMode & 0x30) >> 4) : 0; }
static void aconfig_set_ui_mode_night(AConfiguration *c, int32_t v) {
  if (c) c->uiMode = (uint8_t)((c->uiMode & ~0x30) | ((v << 4) & 0x30));
}

static int32_t aconfig_get_screen_width_dp(AConfiguration *c) { return c ? c->screenWidthDp : 0; }
static void aconfig_set_screen_width_dp(AConfiguration *c, int32_t v) {
  if (c) c->screenWidthDp = (uint16_t)v;
}

static int32_t aconfig_get_screen_height_dp(AConfiguration *c) { return c ? c->screenHeightDp : 0; }
static void aconfig_set_screen_height_dp(AConfiguration *c, int32_t v) {
  if (c) c->screenHeightDp = (uint16_t)v;
}

static int32_t aconfig_get_smallest_screen_width_dp(AConfiguration *c) { return c ? c->smallestScreenWidthDp : 0; }
static void aconfig_set_smallest_screen_width_dp(AConfiguration *c, int32_t v) {
  if (c) c->smallestScreenWidthDp = (uint16_t)v;
}

static int32_t aconfig_get_layout_direction(AConfiguration *c) { return c ? ((c->screenLayout & 0xc0) >> 6) : 0; }
static void aconfig_set_layout_direction(AConfiguration *c, int32_t v) {
  if (c) c->screenLayout = (uint8_t)((c->screenLayout & ~0xc0) | ((v << 6) & 0xc0));
}

static int32_t aconfig_get_grammatical_gender(AConfiguration *c) { return c ? (c->grammaticalInflection & 0x03) : 0; }
static void aconfig_set_grammatical_gender(AConfiguration *c, int32_t v) {
  if (c) c->grammaticalInflection = (uint8_t)((c->grammaticalInflection & ~0x03) | (v & 0x03));
}

static int compare_locales(const AConfiguration *a, const AConfiguration *b) {
  int cmp = memcmp(a->language, b->language, 2);
  if (cmp != 0) return cmp;
  cmp = memcmp(a->country, b->country, 2);
  if (cmp != 0) return cmp;
  static const char empty_script[4] = {0, 0, 0, 0};
  const char *sa = a->localeScriptWasComputed ? empty_script : a->localeScript;
  const char *sb = b->localeScriptWasComputed ? empty_script : b->localeScript;
  cmp = memcmp(sa, sb, 4);
  if (cmp != 0) return cmp;
  cmp = memcmp(a->localeVariant, b->localeVariant, 8);
  if (cmp != 0) return cmp;
  return memcmp(a->localeNumberingSystem, b->localeNumberingSystem, 8);
}

static int locale_importance_score(const AConfiguration *c) {
  return (c->localeVariant[0] ? 4 : 0) +
         (c->localeScript[0] && !c->localeScriptWasComputed ? 2 : 0) +
         (c->localeNumberingSystem[0] ? 1 : 0);
}

static int32_t aconfig_diff(AConfiguration *a, AConfiguration *b) {
  if (!a || !b) return 0;
  int32_t diffs = 0;
  if (a->mcc != b->mcc) diffs |= ACONFIG_MCC;
  if (a->mnc != b->mnc) diffs |= ACONFIG_MNC;
  if (compare_locales(a, b) != 0) {
    diffs |= ACONFIG_LOCALE;
  }
  if (a->touchscreen != b->touchscreen) diffs |= ACONFIG_TOUCHSCREEN;
  if (a->keyboard != b->keyboard) diffs |= ACONFIG_KEYBOARD;
  if ((a->inputFlags ^ b->inputFlags) & 0x0f) diffs |= ACONFIG_KEYBOARD_HIDDEN;
  if (a->navigation != b->navigation) diffs |= ACONFIG_NAVIGATION;
  if (a->orientation != b->orientation) diffs |= ACONFIG_ORIENTATION;
  if (a->density != b->density) diffs |= ACONFIG_DENSITY;
  if (a->screenWidth != b->screenWidth || a->screenHeight != b->screenHeight ||
      a->screenWidthDp != b->screenWidthDp || a->screenHeightDp != b->screenHeightDp) {
    diffs |= ACONFIG_SCREEN_SIZE;
  }
  if (a->sdkVersion != b->sdkVersion || a->minorVersion != b->minorVersion) diffs |= ACONFIG_VERSION;
  if ((a->screenLayout & 0x3f) != (b->screenLayout & 0x3f)) diffs |= ACONFIG_SCREEN_LAYOUT;
  if (a->uiMode != b->uiMode) diffs |= ACONFIG_UI_MODE;
  if (a->smallestScreenWidthDp != b->smallestScreenWidthDp) diffs |= ACONFIG_SMALLEST_SCREEN_SIZE;
  if ((a->screenLayout & 0xc0) != (b->screenLayout & 0xc0)) diffs |= ACONFIG_LAYOUTDIR;
  if ((a->screenLayout2 & 0x03) != (b->screenLayout2 & 0x03)) diffs |= ACONFIG_SCREEN_ROUND;
  if ((a->colorMode & 0x0f) != (b->colorMode & 0x0f)) diffs |= ACONFIG_COLOR_MODE;
  if ((a->grammaticalInflection & 0x03) != (b->grammaticalInflection & 0x03)) diffs |= ACONFIG_GRAMMATICAL_GENDER;
  return diffs;
}

static int32_t aconfig_match(AConfiguration *base, AConfiguration *req) {
  if (!base || !req) return 0;
  if (base->mcc != 0 && base->mcc != req->mcc) return 0;
  if (base->mnc != 0 && base->mnc != req->mnc) return 0;
  if (base->language[0] != 0 &&
      (base->language[0] != req->language[0] || base->language[1] != req->language[1])) {
    return 0;
  }
  if (base->localeScript[0] != 0 && req->localeScript[0] != 0 &&
      memcmp(base->localeScript, req->localeScript, 4) != 0) {
    return 0;
  }
  if (base->country[0] != 0 &&
      (base->country[0] != req->country[0] || base->country[1] != req->country[1])) {
    return 0;
  }
  if ((base->grammaticalInflection & 0x03) != 0 &&
      (base->grammaticalInflection & 0x03) != (req->grammaticalInflection & 0x03)) {
    return 0;
  }
  int b_dir = base->screenLayout & 0xc0;
  if (b_dir != 0 && b_dir != (req->screenLayout & 0xc0)) return 0;
  int b_size = base->screenLayout & 0x0f;
  if (b_size != 0 && b_size > (req->screenLayout & 0x0f)) return 0;
  int b_long = base->screenLayout & 0x30;
  if (b_long != 0 && b_long != (req->screenLayout & 0x30)) return 0;
  int b_round = base->screenLayout2 & 0x03;
  if (b_round != 0 && b_round != (req->screenLayout2 & 0x03)) return 0;
  int b_wcg = base->colorMode & 0x03;
  if (b_wcg != 0 && b_wcg != (req->colorMode & 0x03)) return 0;
  int b_hdr = base->colorMode & 0x0c;
  if (b_hdr != 0 && b_hdr != (req->colorMode & 0x0c)) return 0;
  int b_ui_type = base->uiMode & 0x0f;
  if (b_ui_type != 0 && b_ui_type != (req->uiMode & 0x0f)) return 0;
  int b_ui_night = base->uiMode & 0x30;
  if (b_ui_night != 0 && b_ui_night != (req->uiMode & 0x30)) return 0;
  if (base->smallestScreenWidthDp != 0 && base->smallestScreenWidthDp > req->smallestScreenWidthDp) return 0;
  if (base->screenWidthDp != 0 && base->screenWidthDp > req->screenWidthDp) return 0;
  if (base->screenHeightDp != 0 && base->screenHeightDp > req->screenHeightDp) return 0;
  if (base->orientation != 0 && base->orientation != req->orientation) return 0;
  if (base->touchscreen != 0 && base->touchscreen != req->touchscreen) return 0;
  int b_kh = base->inputFlags & 0x03;
  int r_kh = req->inputFlags & 0x03;
  if (b_kh != 0 && b_kh != r_kh && !(b_kh == ACONFIG_KEYSHIDDEN_NO && r_kh == ACONFIG_KEYSHIDDEN_SOFT)) return 0;
  int b_nh = base->inputFlags & 0x0c;
  if (b_nh != 0 && b_nh != (req->inputFlags & 0x0c)) return 0;
  if (base->keyboard != 0 && base->keyboard != req->keyboard) return 0;
  if (base->navigation != 0 && base->navigation != req->navigation) return 0;
  if (base->screenWidth != 0 && base->screenWidth > req->screenWidth) return 0;
  if (base->screenHeight != 0 && base->screenHeight > req->screenHeight) return 0;
  if (base->sdkVersion != 0 && base->sdkVersion > req->sdkVersion) return 0;
  if (base->minorVersion != 0 && base->minorVersion != req->minorVersion) return 0;
  return 1;
}

static int32_t is_more_specific_than(const AConfiguration *base, const AConfiguration *test) {
#define SPEC_CHECK(b_val, t_val) \
  do {                           \
    int _b = (b_val), _t = (t_val); \
    if (_b != _t) {              \
      if (!_b) return 0;         \
      if (!_t) return 1;         \
    }                            \
  } while (0)

  SPEC_CHECK(base->mcc, test->mcc);
  SPEC_CHECK(base->mnc, test->mnc);
  int b_lang = (base->language[0] != 0);
  int t_lang = (test->language[0] != 0);
  if (b_lang != t_lang) return b_lang;
  int b_country = (base->country[0] != 0);
  int t_country = (test->country[0] != 0);
  if (b_country != t_country) return b_country;
  int b_loc_score = locale_importance_score(base);
  int t_loc_score = locale_importance_score(test);
  if (b_loc_score != t_loc_score) return b_loc_score > t_loc_score;
  SPEC_CHECK(base->grammaticalInflection & 0x03, test->grammaticalInflection & 0x03);
  SPEC_CHECK(base->screenLayout & 0xc0, test->screenLayout & 0xc0);
  SPEC_CHECK(base->smallestScreenWidthDp, test->smallestScreenWidthDp);
  SPEC_CHECK(base->screenWidthDp, test->screenWidthDp);
  SPEC_CHECK(base->screenHeightDp, test->screenHeightDp);
  SPEC_CHECK(base->screenLayout & 0x0f, test->screenLayout & 0x0f);
  SPEC_CHECK(base->screenLayout & 0x30, test->screenLayout & 0x30);
  SPEC_CHECK(base->screenLayout2 & 0x03, test->screenLayout2 & 0x03);
  // AOSP checks HDR before wide color gamut when nothing is requested.
  SPEC_CHECK(base->colorMode & 0x0c, test->colorMode & 0x0c);
  SPEC_CHECK(base->colorMode & 0x03, test->colorMode & 0x03);
  SPEC_CHECK(base->orientation, test->orientation);
  SPEC_CHECK(base->uiMode & 0x0f, test->uiMode & 0x0f);
  SPEC_CHECK(base->uiMode & 0x30, test->uiMode & 0x30);
  // Density is intentionally omitted here, matching AOSP's ResTable_config::isMoreSpecificThan.
  SPEC_CHECK(base->touchscreen, test->touchscreen);
  SPEC_CHECK(base->inputFlags & 0x03, test->inputFlags & 0x03);
  SPEC_CHECK(base->inputFlags & 0x0c, test->inputFlags & 0x0c);
  SPEC_CHECK(base->keyboard, test->keyboard);
  SPEC_CHECK(base->navigation, test->navigation);
  SPEC_CHECK(base->screenWidth, test->screenWidth);
  SPEC_CHECK(base->screenHeight, test->screenHeight);
  SPEC_CHECK(base->sdkVersion, test->sdkVersion);
  SPEC_CHECK(base->minorVersion, test->minorVersion);
  return 0;
#undef SPEC_CHECK
}

static int32_t is_locale_better_than(const AConfiguration *base, const AConfiguration *test,
                                     const AConfiguration *req) {
  if (req->language[0] == 0) return 0;
  if (base->language[0] == 0 && test->language[0] == 0) return 0;
  if (base->language[0] != test->language[0] || base->language[1] != test->language[1]) {
    int b_lang = (memcmp(base->language, req->language, 2) == 0);
    int t_lang = (memcmp(test->language, req->language, 2) == 0);
    if (b_lang != t_lang) return b_lang;
    return base->language[0] != 0;
  }
  if (base->language[0] != 0) {
    if (req->country[0] != 0 &&
        (base->country[0] != test->country[0] || base->country[1] != test->country[1])) {
      int b_match = (memcmp(base->country, req->country, 2) == 0);
      int t_match = (memcmp(test->country, req->country, 2) == 0);
      if (b_match != t_match) return b_match;
      return base->country[0] != 0;
    }
    if (req->localeScript[0] != 0) {
      int b_script = (base->localeScript[0] && memcmp(base->localeScript, req->localeScript, 4) == 0);
      int t_script = (test->localeScript[0] && memcmp(test->localeScript, req->localeScript, 4) == 0);
      if (b_script != t_script) return b_script;
    }
    int b_var = (memcmp(base->localeVariant, req->localeVariant, 8) == 0);
    int t_var = (memcmp(test->localeVariant, req->localeVariant, 8) == 0);
    if (b_var != t_var) return b_var;
    int b_num = (memcmp(base->localeNumberingSystem, req->localeNumberingSystem, 8) == 0);
    int t_num = (memcmp(test->localeNumberingSystem, req->localeNumberingSystem, 8) == 0);
    if (b_num != t_num) return b_num;
  }
  return 0;
}

// Follows AOSP's native/android/configuration.cpp (`base->isBetterThan(*test, requested)`): returns 1 when base is
// better than test (the opposite of the NDK header's wording).
static int32_t aconfig_is_better_than(AConfiguration *base, AConfiguration *test, AConfiguration *req) {
  if (!base || !test) return 0;
  if (!req) return is_more_specific_than(base, test);

  if (base->mcc != test->mcc && req->mcc != 0) return base->mcc != 0;
  if (base->mnc != test->mnc && req->mnc != 0) return base->mnc != 0;
  if (is_locale_better_than(base, test, req)) return 1;
  int bg = base->grammaticalInflection & 0x03, tg = test->grammaticalInflection & 0x03;
  if (bg != tg && (req->grammaticalInflection & 0x03) != 0) return bg != 0;
  int b_dir = base->screenLayout & 0xc0, t_dir = test->screenLayout & 0xc0;
  if (b_dir != t_dir && (req->screenLayout & 0xc0) != 0) return b_dir > t_dir;
  if (base->smallestScreenWidthDp != test->smallestScreenWidthDp) {
    return base->smallestScreenWidthDp > test->smallestScreenWidthDp;
  }
  if (base->screenWidthDp != test->screenWidthDp || base->screenHeightDp != test->screenHeightDp) {
    int my_delta = 0, other_delta = 0;
    if (req->screenWidthDp) {
      my_delta += (int)req->screenWidthDp - (int)base->screenWidthDp;
      other_delta += (int)req->screenWidthDp - (int)test->screenWidthDp;
    }
    if (req->screenHeightDp) {
      my_delta += (int)req->screenHeightDp - (int)base->screenHeightDp;
      other_delta += (int)req->screenHeightDp - (int)test->screenHeightDp;
    }
    if (my_delta != other_delta) return my_delta < other_delta;
  }
  int b_size = base->screenLayout & 0x0f, t_size = test->screenLayout & 0x0f;
  int r_size = req->screenLayout & 0x0f;
  if (b_size != t_size && r_size != 0) {
    int fixed_b = b_size, fixed_t = t_size;
    if (r_size >= ACONFIG_SCREENSIZE_NORMAL) {
      if (fixed_b == 0) fixed_b = ACONFIG_SCREENSIZE_NORMAL;
      if (fixed_t == 0) fixed_t = ACONFIG_SCREENSIZE_NORMAL;
    }
    if (fixed_b == fixed_t) return b_size != 0;
    return fixed_b > fixed_t;
  }
  int b_long = base->screenLayout & 0x30, t_long = test->screenLayout & 0x30;
  if (b_long != t_long && (req->screenLayout & 0x30) != 0) return b_long != 0;
  int b_round = base->screenLayout2 & 0x03, t_round = test->screenLayout2 & 0x03;
  if (b_round != t_round && (req->screenLayout2 & 0x03) != 0) return b_round != 0;
  int b_wcg = base->colorMode & 0x03, t_wcg = test->colorMode & 0x03;
  if (b_wcg != t_wcg && (req->colorMode & 0x03) != 0) return b_wcg != 0;
  int b_hdr = base->colorMode & 0x0c, t_hdr = test->colorMode & 0x0c;
  if (b_hdr != t_hdr && (req->colorMode & 0x0c) != 0) return b_hdr != 0;
  if (base->orientation != test->orientation && req->orientation != 0) return base->orientation != 0;
  int b_ui_type = base->uiMode & 0x0f, t_ui_type = test->uiMode & 0x0f;
  if (b_ui_type != t_ui_type && (req->uiMode & 0x0f) != 0) return b_ui_type != 0;
  int b_ui_night = base->uiMode & 0x30, t_ui_night = test->uiMode & 0x30;
  if (b_ui_night != t_ui_night && (req->uiMode & 0x30) != 0) return b_ui_night != 0;
  if (base->density != test->density) {
    int h = base->density ? base->density : ACONFIG_DENSITY_MEDIUM;
    int l = test->density ? test->density : ACONFIG_DENSITY_MEDIUM;
    if (h == ACONFIG_DENSITY_ANY) return 1;
    if (l == ACONFIG_DENSITY_ANY) return 0;
    int req_val = (req->density == 0 || req->density == ACONFIG_DENSITY_ANY) ? ACONFIG_DENSITY_MEDIUM : req->density;
    int im_bigger = 1;
    if (l > h) {
      int tmp = h;
      h = l;
      l = tmp;
      im_bigger = 0;
    }
    if (req_val >= h) return im_bigger;
    if (l >= req_val) return !im_bigger;
    // Android 13+ always prefers scaling down from the higher density when l < req_val < h.
    return im_bigger;
  }
  if (base->touchscreen != test->touchscreen && req->touchscreen != 0) return base->touchscreen != 0;
  int b_kh = base->inputFlags & 0x03, t_kh = test->inputFlags & 0x03, r_kh = req->inputFlags & 0x03;
  if (b_kh != t_kh && r_kh != 0) {
    if (!b_kh) return 0;
    if (!t_kh) return 1;
    if (r_kh == b_kh) return 1;
    if (r_kh == t_kh) return 0;
  }
  int b_nh = base->inputFlags & 0x0c, t_nh = test->inputFlags & 0x0c;
  if (b_nh != t_nh && (req->inputFlags & 0x0c) != 0) return b_nh != 0;
  if (base->keyboard != test->keyboard && req->keyboard != 0) return base->keyboard != 0;
  if (base->navigation != test->navigation && req->navigation != 0) return base->navigation != 0;
  if (base->screenWidth != test->screenWidth || base->screenHeight != test->screenHeight) {
    int my_delta = 0, other_delta = 0;
    if (req->screenWidth) {
      my_delta += (int)req->screenWidth - (int)base->screenWidth;
      other_delta += (int)req->screenWidth - (int)test->screenWidth;
    }
    if (req->screenHeight) {
      my_delta += (int)req->screenHeight - (int)base->screenHeight;
      other_delta += (int)req->screenHeight - (int)test->screenHeight;
    }
    if (my_delta != other_delta) return my_delta < other_delta;
  }
  if (base->sdkVersion != test->sdkVersion && req->sdkVersion != 0) return base->sdkVersion > test->sdkVersion;
  if (base->minorVersion != test->minorVersion && req->minorVersion != 0) return base->minorVersion != 0;
  return 0;
}

void *aconfig_lookup(const char *name) {
  if (strncmp(name, "AConfiguration_", 15)) return NULL;
  static const struct { const char *name; void *fn; } table[] = {
      {"AConfiguration_new", (void *)aconfig_new},
      {"AConfiguration_delete", (void *)aconfig_delete},
      {"AConfiguration_fromAssetManager", (void *)aconfig_from_asset_manager},
      {"AConfiguration_copy", (void *)aconfig_copy},
      {"AConfiguration_getMcc", (void *)aconfig_get_mcc},
      {"AConfiguration_setMcc", (void *)aconfig_set_mcc},
      {"AConfiguration_getMnc", (void *)aconfig_get_mnc},
      {"AConfiguration_setMnc", (void *)aconfig_set_mnc},
      {"AConfiguration_getLanguage", (void *)aconfig_get_language},
      {"AConfiguration_setLanguage", (void *)aconfig_set_language},
      {"AConfiguration_getCountry", (void *)aconfig_get_country},
      {"AConfiguration_setCountry", (void *)aconfig_set_country},
      {"AConfiguration_getOrientation", (void *)aconfig_get_orientation},
      {"AConfiguration_setOrientation", (void *)aconfig_set_orientation},
      {"AConfiguration_getTouchscreen", (void *)aconfig_get_touchscreen},
      {"AConfiguration_setTouchscreen", (void *)aconfig_set_touchscreen},
      {"AConfiguration_getDensity", (void *)aconfig_get_density},
      {"AConfiguration_setDensity", (void *)aconfig_set_density},
      {"AConfiguration_getKeyboard", (void *)aconfig_get_keyboard},
      {"AConfiguration_setKeyboard", (void *)aconfig_set_keyboard},
      {"AConfiguration_getNavigation", (void *)aconfig_get_navigation},
      {"AConfiguration_setNavigation", (void *)aconfig_set_navigation},
      {"AConfiguration_getKeysHidden", (void *)aconfig_get_keys_hidden},
      {"AConfiguration_setKeysHidden", (void *)aconfig_set_keys_hidden},
      {"AConfiguration_getNavHidden", (void *)aconfig_get_nav_hidden},
      {"AConfiguration_setNavHidden", (void *)aconfig_set_nav_hidden},
      {"AConfiguration_getSdkVersion", (void *)aconfig_get_sdk_version},
      {"AConfiguration_setSdkVersion", (void *)aconfig_set_sdk_version},
      {"AConfiguration_getScreenSize", (void *)aconfig_get_screen_size},
      {"AConfiguration_setScreenSize", (void *)aconfig_set_screen_size},
      {"AConfiguration_getScreenLong", (void *)aconfig_get_screen_long},
      {"AConfiguration_setScreenLong", (void *)aconfig_set_screen_long},
      {"AConfiguration_getScreenRound", (void *)aconfig_get_screen_round},
      {"AConfiguration_getUiModeType", (void *)aconfig_get_ui_mode_type},
      {"AConfiguration_setUiModeType", (void *)aconfig_set_ui_mode_type},
      {"AConfiguration_getUiModeNight", (void *)aconfig_get_ui_mode_night},
      {"AConfiguration_setUiModeNight", (void *)aconfig_set_ui_mode_night},
      {"AConfiguration_getScreenWidthDp", (void *)aconfig_get_screen_width_dp},
      {"AConfiguration_setScreenWidthDp", (void *)aconfig_set_screen_width_dp},
      {"AConfiguration_getScreenHeightDp", (void *)aconfig_get_screen_height_dp},
      {"AConfiguration_setScreenHeightDp", (void *)aconfig_set_screen_height_dp},
      {"AConfiguration_getSmallestScreenWidthDp", (void *)aconfig_get_smallest_screen_width_dp},
      {"AConfiguration_setSmallestScreenWidthDp", (void *)aconfig_set_smallest_screen_width_dp},
      {"AConfiguration_getLayoutDirection", (void *)aconfig_get_layout_direction},
      {"AConfiguration_setLayoutDirection", (void *)aconfig_set_layout_direction},
      {"AConfiguration_getGrammaticalGender", (void *)aconfig_get_grammatical_gender},
      {"AConfiguration_setGrammaticalGender", (void *)aconfig_set_grammatical_gender},
      {"AConfiguration_diff", (void *)aconfig_diff},
      {"AConfiguration_match", (void *)aconfig_match},
      {"AConfiguration_isBetterThan", (void *)aconfig_is_better_than},
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(name, table[i].name)) return table[i].fn;
  }
  return NULL;
}
