// NDK fixture for libandroid's <android/configuration.h> (AConfiguration_*).
// Built for arm64-v8a and x86_64 against API 34 so all 50 exported AConfiguration_* symbols
// (including API 30 getScreenRound and API 34 get/setGrammaticalGender) link directly against -landroid.
#include <android/asset_manager_jni.h>
#include <android/configuration.h>
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static jstring fail_msg(JNIEnv *env, const char *msg) { return (*env)->NewStringUTF(env, msg); }

static void fill_snapshot(AConfiguration *cfg, jint out[23]) {
  char lang[3] = {'X', 'Y', 'Z'};
  char country[3] = {'A', 'B', 'C'};
  AConfiguration_getLanguage(cfg, lang);
  AConfiguration_getCountry(cfg, country);
  out[0] = AConfiguration_getMcc(cfg);
  out[1] = AConfiguration_getMnc(cfg);
  out[2] = ((unsigned char)lang[0]) | (((unsigned char)lang[1]) << 8);
  out[3] = ((unsigned char)country[0]) | (((unsigned char)country[1]) << 8);
  out[4] = AConfiguration_getOrientation(cfg);
  out[5] = AConfiguration_getTouchscreen(cfg);
  out[6] = AConfiguration_getDensity(cfg);
  out[7] = AConfiguration_getKeyboard(cfg);
  out[8] = AConfiguration_getNavigation(cfg);
  out[9] = AConfiguration_getKeysHidden(cfg);
  out[10] = AConfiguration_getNavHidden(cfg);
  out[11] = AConfiguration_getSdkVersion(cfg);
  out[12] = AConfiguration_getScreenSize(cfg);
  out[13] = AConfiguration_getScreenLong(cfg);
  out[14] = AConfiguration_getScreenRound(cfg);
  out[15] = AConfiguration_getUiModeType(cfg);
  out[16] = AConfiguration_getUiModeNight(cfg);
  out[17] = AConfiguration_getScreenWidthDp(cfg);
  out[18] = AConfiguration_getScreenHeightDp(cfg);
  out[19] = AConfiguration_getSmallestScreenWidthDp(cfg);
  out[20] = AConfiguration_getLayoutDirection(cfg);
  out[21] = AConfiguration_getGrammaticalGender(cfg);
  out[22] = (lang[2] == 'Z' && country[2] == 'C') ? 1 : 0;  // sentinel bytes untouched
}

#define CHECK(cond, msg) \
  do {                   \
    if (!(cond)) {       \
      err = (msg);       \
      goto done;         \
    }                    \
  } while (0)

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_AconfigFixture_checkRoundTrip(JNIEnv *env, jclass cls) {
  (void)cls;
  const char *err = "ok";
  AConfiguration *c = AConfiguration_new();
  AConfiguration *copy = AConfiguration_new();
  CHECK(c != NULL && copy != NULL, "AConfiguration_new returned NULL");

  // Fresh AConfiguration must be all ANY / 0.
  jint zero[23];
  fill_snapshot(c, zero);
  for (int i = 0; i < 22; i++) {
    CHECK(zero[i] == 0, "fresh AConfiguration field was non-zero");
  }
  CHECK(zero[22] == 1, "getLanguage/getCountry overwrote 3rd byte (must not NUL-terminate)");

  // Round-trip every setter/getter and verify packed bitfields do not clobber each other.
  AConfiguration_setMcc(c, 310);
  CHECK(AConfiguration_getMcc(c) == 310, "mcc round-trip");
  AConfiguration_setMnc(c, ACONFIGURATION_MNC_ZERO);
  CHECK(AConfiguration_getMnc(c) == ACONFIGURATION_MNC_ZERO, "mnc MNC_ZERO round-trip");
  AConfiguration_setMnc(c, 410);
  CHECK(AConfiguration_getMnc(c) == 410, "mnc round-trip");

  AConfiguration_setLanguage(c, "en");
  AConfiguration_setCountry(c, "US");
  char lang[3] = {0, 0, '!'};
  char country[3] = {0, 0, '?'};
  AConfiguration_getLanguage(c, lang);
  AConfiguration_getCountry(c, country);
  CHECK(lang[0] == 'e' && lang[1] == 'n' && lang[2] == '!', "language en");
  CHECK(country[0] == 'U' && country[1] == 'S' && country[2] == '?', "country US");

  // Changing language must preserve country, and vice versa.
  AConfiguration_setLanguage(c, "fr-CA");
  AConfiguration_getLanguage(c, lang);
  AConfiguration_getCountry(c, country);
  CHECK(lang[0] == 'f' && lang[1] == 'r', "language first two chars");
  CHECK(country[0] == 'U' && country[1] == 'S', "setLanguage clobbered country");

  AConfiguration_setCountry(c, "JP");
  AConfiguration_getLanguage(c, lang);
  AConfiguration_getCountry(c, country);
  CHECK(lang[0] == 'f' && lang[1] == 'r', "setCountry clobbered language");
  CHECK(country[0] == 'J' && country[1] == 'P', "country JP");

  // Empty string clears language/country cleanly.
  AConfiguration_setLanguage(c, "");
  AConfiguration_getLanguage(c, lang);
  CHECK(lang[0] == 0 && lang[1] == 0, "clear language");
  AConfiguration_setLanguage(c, "de");

  AConfiguration_setOrientation(c, ACONFIGURATION_ORIENTATION_LAND);
  CHECK(AConfiguration_getOrientation(c) == ACONFIGURATION_ORIENTATION_LAND, "orientation");

  AConfiguration_setTouchscreen(c, ACONFIGURATION_TOUCHSCREEN_FINGER);
  CHECK(AConfiguration_getTouchscreen(c) == ACONFIGURATION_TOUCHSCREEN_FINGER, "touchscreen");

  AConfiguration_setDensity(c, ACONFIGURATION_DENSITY_XXHIGH);
  CHECK(AConfiguration_getDensity(c) == ACONFIGURATION_DENSITY_XXHIGH, "density");

  AConfiguration_setKeyboard(c, ACONFIGURATION_KEYBOARD_QWERTY);
  CHECK(AConfiguration_getKeyboard(c) == ACONFIGURATION_KEYBOARD_QWERTY, "keyboard");

  AConfiguration_setNavigation(c, ACONFIGURATION_NAVIGATION_DPAD);
  CHECK(AConfiguration_getNavigation(c) == ACONFIGURATION_NAVIGATION_DPAD, "navigation");

  // keysHidden and navHidden share inputFlags.
  AConfiguration_setKeysHidden(c, ACONFIGURATION_KEYSHIDDEN_SOFT);
  AConfiguration_setNavHidden(c, ACONFIGURATION_NAVHIDDEN_YES);
  CHECK(AConfiguration_getKeysHidden(c) == ACONFIGURATION_KEYSHIDDEN_SOFT, "keysHidden preserved");
  CHECK(AConfiguration_getNavHidden(c) == ACONFIGURATION_NAVHIDDEN_YES, "navHidden");
  AConfiguration_setKeysHidden(c, ACONFIGURATION_KEYSHIDDEN_NO);
  CHECK(AConfiguration_getNavHidden(c) == ACONFIGURATION_NAVHIDDEN_YES, "navHidden preserved");

  AConfiguration_setSdkVersion(c, 35);
  CHECK(AConfiguration_getSdkVersion(c) == 35, "sdkVersion");

  // screenSize, screenLong and layoutDirection share screenLayout.
  AConfiguration_setScreenSize(c, ACONFIGURATION_SCREENSIZE_LARGE);
  AConfiguration_setScreenLong(c, ACONFIGURATION_SCREENLONG_YES);
  AConfiguration_setLayoutDirection(c, ACONFIGURATION_LAYOUTDIR_RTL);
  CHECK(AConfiguration_getScreenSize(c) == ACONFIGURATION_SCREENSIZE_LARGE, "screenSize preserved");
  CHECK(AConfiguration_getScreenLong(c) == ACONFIGURATION_SCREENLONG_YES, "screenLong preserved");
  CHECK(AConfiguration_getLayoutDirection(c) == ACONFIGURATION_LAYOUTDIR_RTL, "layoutDirection");

  // uiModeType and uiModeNight share uiMode.
  AConfiguration_setUiModeType(c, ACONFIGURATION_UI_MODE_TYPE_WATCH);
  AConfiguration_setUiModeNight(c, ACONFIGURATION_UI_MODE_NIGHT_YES);
  CHECK(AConfiguration_getUiModeType(c) == ACONFIGURATION_UI_MODE_TYPE_WATCH, "uiModeType preserved");
  CHECK(AConfiguration_getUiModeNight(c) == ACONFIGURATION_UI_MODE_NIGHT_YES, "uiModeNight");

  AConfiguration_setScreenWidthDp(c, 411);
  AConfiguration_setScreenHeightDp(c, 891);
  AConfiguration_setSmallestScreenWidthDp(c, 411);
  CHECK(AConfiguration_getScreenWidthDp(c) == 411, "screenWidthDp");
  CHECK(AConfiguration_getScreenHeightDp(c) == 891, "screenHeightDp");
  CHECK(AConfiguration_getSmallestScreenWidthDp(c) == 411, "smallestScreenWidthDp");

  AConfiguration_setGrammaticalGender(c, ACONFIGURATION_GRAMMATICAL_GENDER_FEMININE);
  CHECK(AConfiguration_getGrammaticalGender(c) == ACONFIGURATION_GRAMMATICAL_GENDER_FEMININE, "grammaticalGender");

  // copy makes an independent duplicate.
  AConfiguration_copy(copy, c);
  CHECK(AConfiguration_diff(c, copy) == 0, "diff after copy should be 0");
  AConfiguration_setDensity(copy, ACONFIGURATION_DENSITY_HIGH);
  CHECK(AConfiguration_getDensity(c) == ACONFIGURATION_DENSITY_XXHIGH, "copy must not alias src");
  CHECK(AConfiguration_diff(c, copy) == ACONFIGURATION_DENSITY, "diff after mutating copy");

  // Defensive NULL handling.
  AConfiguration_fromAssetManager(copy, NULL);
  CHECK(AConfiguration_getDensity(copy) == 0 && AConfiguration_getMcc(copy) == 0,
        "fromAssetManager(cfg, NULL) should reset to default");
  AConfiguration_delete(NULL);

done:
  AConfiguration_delete(copy);
  AConfiguration_delete(c);
  return fail_msg(env, err);
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_AconfigFixture_checkDiff(JNIEnv *env, jclass cls) {
  (void)cls;
  const char *err = "ok";
  AConfiguration *a = AConfiguration_new();
  AConfiguration *b = AConfiguration_new();
  CHECK(a != NULL && b != NULL, "new failed");
  CHECK(AConfiguration_diff(a, b) == 0, "empty diff");

#define CHECK_ONE_DIFF(stmt, flag, label)      \
  do {                                         \
    AConfiguration_copy(b, a);                 \
    stmt;                                      \
    int32_t d = AConfiguration_diff(a, b);     \
    if (d != (flag)) {                         \
      err = label;                             \
      goto done;                               \
    }                                          \
  } while (0)

  CHECK_ONE_DIFF(AConfiguration_setMcc(b, 310), ACONFIGURATION_MCC, "diff mcc");
  CHECK_ONE_DIFF(AConfiguration_setMnc(b, 260), ACONFIGURATION_MNC, "diff mnc");
  CHECK_ONE_DIFF(AConfiguration_setLanguage(b, "es"), ACONFIGURATION_LOCALE, "diff language");
  CHECK_ONE_DIFF(AConfiguration_setCountry(b, "MX"), ACONFIGURATION_LOCALE, "diff country");
  CHECK_ONE_DIFF(AConfiguration_setTouchscreen(b, ACONFIGURATION_TOUCHSCREEN_FINGER), ACONFIGURATION_TOUCHSCREEN, "diff touchscreen");
  CHECK_ONE_DIFF(AConfiguration_setKeyboard(b, ACONFIGURATION_KEYBOARD_QWERTY), ACONFIGURATION_KEYBOARD, "diff keyboard");
  CHECK_ONE_DIFF(AConfiguration_setKeysHidden(b, ACONFIGURATION_KEYSHIDDEN_YES), ACONFIGURATION_KEYBOARD_HIDDEN, "diff keysHidden");
  CHECK_ONE_DIFF(AConfiguration_setNavHidden(b, ACONFIGURATION_NAVHIDDEN_YES), ACONFIGURATION_KEYBOARD_HIDDEN, "diff navHidden");
  CHECK_ONE_DIFF(AConfiguration_setNavigation(b, ACONFIGURATION_NAVIGATION_DPAD), ACONFIGURATION_NAVIGATION, "diff navigation");
  CHECK_ONE_DIFF(AConfiguration_setOrientation(b, ACONFIGURATION_ORIENTATION_LAND), ACONFIGURATION_ORIENTATION, "diff orientation");
  CHECK_ONE_DIFF(AConfiguration_setDensity(b, ACONFIGURATION_DENSITY_XHIGH), ACONFIGURATION_DENSITY, "diff density");
  CHECK_ONE_DIFF(AConfiguration_setScreenWidthDp(b, 600), ACONFIGURATION_SCREEN_SIZE, "diff screenWidthDp");
  CHECK_ONE_DIFF(AConfiguration_setScreenHeightDp(b, 800), ACONFIGURATION_SCREEN_SIZE, "diff screenHeightDp");
  CHECK_ONE_DIFF(AConfiguration_setSdkVersion(b, 34), ACONFIGURATION_VERSION, "diff sdkVersion");
  CHECK_ONE_DIFF(AConfiguration_setScreenSize(b, ACONFIGURATION_SCREENSIZE_LARGE), ACONFIGURATION_SCREEN_LAYOUT, "diff screenSize");
  CHECK_ONE_DIFF(AConfiguration_setScreenLong(b, ACONFIGURATION_SCREENLONG_YES), ACONFIGURATION_SCREEN_LAYOUT, "diff screenLong");
  CHECK_ONE_DIFF(AConfiguration_setUiModeType(b, ACONFIGURATION_UI_MODE_TYPE_CAR), ACONFIGURATION_UI_MODE, "diff uiModeType");
  CHECK_ONE_DIFF(AConfiguration_setUiModeNight(b, ACONFIGURATION_UI_MODE_NIGHT_YES), ACONFIGURATION_UI_MODE, "diff uiModeNight");
  CHECK_ONE_DIFF(AConfiguration_setSmallestScreenWidthDp(b, 600), ACONFIGURATION_SMALLEST_SCREEN_SIZE, "diff sw");
  CHECK_ONE_DIFF(AConfiguration_setLayoutDirection(b, ACONFIGURATION_LAYOUTDIR_RTL), ACONFIGURATION_LAYOUTDIR, "diff layoutDir");
  CHECK_ONE_DIFF(AConfiguration_setGrammaticalGender(b, ACONFIGURATION_GRAMMATICAL_GENDER_MASCULINE), ACONFIGURATION_GRAMMATICAL_GENDER, "diff gender");
#undef CHECK_ONE_DIFF

  // Combined diff.
  AConfiguration_copy(b, a);
  AConfiguration_setOrientation(b, ACONFIGURATION_ORIENTATION_PORT);
  AConfiguration_setDensity(b, ACONFIGURATION_DENSITY_HIGH);
  AConfiguration_setUiModeNight(b, ACONFIGURATION_UI_MODE_NIGHT_YES);
  CHECK(AConfiguration_diff(a, b) == (ACONFIGURATION_ORIENTATION | ACONFIGURATION_DENSITY | ACONFIGURATION_UI_MODE),
        "combined diff");

done:
  AConfiguration_delete(b);
  AConfiguration_delete(a);
  return fail_msg(env, err);
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_AconfigFixture_checkMatchAndIsBetterThan(JNIEnv *env, jclass cls) {
  (void)cls;
  const char *err = "ok";
  AConfiguration *req = AConfiguration_new();
  AConfiguration *base = AConfiguration_new();
  AConfiguration *test = AConfiguration_new();
  CHECK(req && base && test, "new failed");

  AConfiguration_setLanguage(req, "en");
  AConfiguration_setCountry(req, "US");
  AConfiguration_setOrientation(req, ACONFIGURATION_ORIENTATION_PORT);
  AConfiguration_setDensity(req, ACONFIGURATION_DENSITY_XHIGH);  // 320
  AConfiguration_setScreenSize(req, ACONFIGURATION_SCREENSIZE_LARGE);
  AConfiguration_setSmallestScreenWidthDp(req, 600);
  AConfiguration_setScreenWidthDp(req, 600);
  AConfiguration_setScreenHeightDp(req, 900);
  AConfiguration_setKeysHidden(req, ACONFIGURATION_KEYSHIDDEN_SOFT);
  AConfiguration_setSdkVersion(req, 35);

  // Empty base always matches.
  CHECK(AConfiguration_match(base, req) == 1, "empty base must match");

  // screenSize / dp / sdkVersion use <= semantics; density always matches; KEYSHIDDEN_NO matches SOFT.
  AConfiguration_setScreenSize(base, ACONFIGURATION_SCREENSIZE_NORMAL);
  AConfiguration_setSmallestScreenWidthDp(base, 360);
  AConfiguration_setSdkVersion(base, 29);
  AConfiguration_setDensity(base, ACONFIGURATION_DENSITY_XXXHIGH);
  AConfiguration_setKeysHidden(base, ACONFIGURATION_KEYSHIDDEN_NO);
  CHECK(AConfiguration_match(base, req) == 1, "compatible base must match");

  AConfiguration_setScreenSize(base, ACONFIGURATION_SCREENSIZE_XLARGE);
  CHECK(AConfiguration_match(base, req) == 0, "xlarge must not match large");
  AConfiguration_setScreenSize(base, ACONFIGURATION_SCREENSIZE_NORMAL);

  AConfiguration_setSmallestScreenWidthDp(base, 720);
  CHECK(AConfiguration_match(base, req) == 0, "sw720 must not match sw600");
  AConfiguration_setSmallestScreenWidthDp(base, 360);

  AConfiguration_setSdkVersion(base, 36);
  CHECK(AConfiguration_match(base, req) == 0, "v36 must not match v35");
  AConfiguration_setSdkVersion(base, 29);

  AConfiguration_setLanguage(base, "fr");
  CHECK(AConfiguration_match(base, req) == 0, "fr must not match en");
  AConfiguration_setLanguage(base, "en");
  CHECK(AConfiguration_match(base, req) == 1, "en must match en-US");

  // isBetterThan follows AOSP's configuration.cpp direction (`base->isBetterThan(*test, requested)`):
  // returns 1 when base is better than test. Here en-US beats en, which beats empty.
  AConfiguration_delete(base);
  AConfiguration_delete(test);
  base = AConfiguration_new();
  test = AConfiguration_new();
  AConfiguration_setLanguage(test, "en");
  CHECK(AConfiguration_isBetterThan(test, base, req) == 1, "en better than empty");
  CHECK(AConfiguration_isBetterThan(base, test, req) == 0, "empty not better than en");
  AConfiguration_setLanguage(base, "en");
  AConfiguration_setCountry(test, "US");
  CHECK(AConfiguration_isBetterThan(test, base, req) == 1, "en-US better than en");
  CHECK(AConfiguration_isBetterThan(base, test, req) == 0, "en not better than en-US");

  // isBetterThan with requested: density scoring around 320 dpi.
  AConfiguration_delete(base);
  AConfiguration_delete(test);
  base = AConfiguration_new();
  test = AConfiguration_new();
  AConfiguration_setDensity(base, ACONFIGURATION_DENSITY_MEDIUM);  // 160
  AConfiguration_setDensity(test, ACONFIGURATION_DENSITY_XHIGH);   // 320
  CHECK(AConfiguration_isBetterThan(test, base, req) == 1, "320 better than 160 for 320");
  CHECK(AConfiguration_isBetterThan(base, test, req) == 0, "160 not better than 320 for 320");
  AConfiguration_setDensity(base, ACONFIGURATION_DENSITY_XHIGH);
  AConfiguration_setDensity(test, ACONFIGURATION_DENSITY_ANY);
  CHECK(AConfiguration_isBetterThan(test, base, req) == 1, "DENSITY_ANY beats exact density");
  CHECK(AConfiguration_isBetterThan(base, test, req) == 0, "exact density must not beat DENSITY_ANY");

  // Android 13+ always prefers scaling down from a higher density when l < req < h:
  // for req=240, base=213 vs test=320 must answer 0 (and 320 vs 213 must answer 1).
  AConfiguration *dpi_req = AConfiguration_new();
  CHECK(dpi_req != NULL, "new dpi_req failed");
  AConfiguration_setDensity(dpi_req, ACONFIGURATION_DENSITY_HIGH);  // 240
  AConfiguration_setDensity(base, ACONFIGURATION_DENSITY_TV);       // 213
  AConfiguration_setDensity(test, ACONFIGURATION_DENSITY_XHIGH);    // 320
  CHECK(AConfiguration_isBetterThan(base, test, dpi_req) == 0, "213 must not beat 320 for 240 (Android 13+ scale-down)");
  CHECK(AConfiguration_isBetterThan(test, base, dpi_req) == 1, "320 must beat 213 for 240 (Android 13+ scale-down)");
  AConfiguration_delete(dpi_req);

  // Screen size dp deltas follow AOSP by adding (requested - size) even when negative (unmatched config).
  AConfiguration *dp_req = AConfiguration_new();
  CHECK(dp_req != NULL, "new dp_req failed");
  AConfiguration_setScreenWidthDp(dp_req, 400);
  AConfiguration_delete(base);
  AConfiguration_delete(test);
  base = AConfiguration_new();
  test = AConfiguration_new();
  AConfiguration_setScreenWidthDp(base, 500);  // delta = -100
  AConfiguration_setScreenWidthDp(test, 300);  // delta = +100
  CHECK(AConfiguration_isBetterThan(base, test, dp_req) == 1, "negative widthDp delta beats positive delta");
  CHECK(AConfiguration_isBetterThan(test, base, dp_req) == 0, "positive widthDp delta does not beat negative delta");
  AConfiguration_delete(dp_req);

  // Locale branch falls through to later qualifiers when base's locale does not beat test's:
  // for req = fr-FR + sw600dp, base = sw600dp vs test = fr falls through and returns 1.
  AConfiguration *loc_req = AConfiguration_new();
  CHECK(loc_req != NULL, "new loc_req failed");
  AConfiguration_setLanguage(loc_req, "fr");
  AConfiguration_setCountry(loc_req, "FR");
  AConfiguration_setSmallestScreenWidthDp(loc_req, 600);
  AConfiguration_delete(base);
  AConfiguration_delete(test);
  base = AConfiguration_new();
  test = AConfiguration_new();
  AConfiguration_setSmallestScreenWidthDp(base, 600);
  AConfiguration_setLanguage(test, "fr");
  CHECK(AConfiguration_isBetterThan(base, test, loc_req) == 1, "sw600dp base falls through non-winning locale");
  CHECK(AConfiguration_isBetterThan(test, base, loc_req) == 1, "matching language beats empty language");
  AConfiguration_setLanguage(base, "fr");
  AConfiguration_setCountry(test, "FR");
  CHECK(AConfiguration_isBetterThan(base, test, loc_req) == 1, "fr+sw600dp base falls through non-winning country");
  CHECK(AConfiguration_isBetterThan(test, base, loc_req) == 1, "fr-FR beats fr on country");
  AConfiguration_delete(loc_req);

  // isBetterThan with requested: screen size normalizes unspecified (ANY) to NORMAL when req >= NORMAL,
  // with explicit NORMAL beating unspecified on tie, while SMALL beats unspecified when req == SMALL.
  AConfiguration_delete(base);
  AConfiguration_delete(test);
  base = AConfiguration_new();
  test = AConfiguration_new();
  AConfiguration_setScreenSize(test, ACONFIGURATION_SCREENSIZE_SMALL);
  CHECK(AConfiguration_match(base, req) == 1 && AConfiguration_match(test, req) == 1,
        "both unqualified and small match large");
  CHECK(AConfiguration_isBetterThan(test, base, req) == 0, "small must not beat unqualified on large");
  CHECK(AConfiguration_isBetterThan(base, test, req) == 1, "unqualified must beat small on large");
  AConfiguration_setScreenSize(test, ACONFIGURATION_SCREENSIZE_NORMAL);
  CHECK(AConfiguration_isBetterThan(test, base, req) == 1, "explicit normal beats unqualified on large");
  CHECK(AConfiguration_isBetterThan(base, test, req) == 0, "unqualified must not beat explicit normal on large");
  AConfiguration_setScreenSize(base, ACONFIGURATION_SCREENSIZE_NORMAL);
  AConfiguration_setScreenSize(test, ACONFIGURATION_SCREENSIZE_LARGE);
  CHECK(AConfiguration_isBetterThan(test, base, req) == 1, "large beats normal on large");
  CHECK(AConfiguration_isBetterThan(base, test, req) == 0, "normal must not beat large on large");

  AConfiguration *size_req = AConfiguration_new();
  CHECK(size_req != NULL, "new size_req failed");
  AConfiguration_setScreenSize(size_req, ACONFIGURATION_SCREENSIZE_NORMAL);
  AConfiguration_setScreenSize(base, ACONFIGURATION_SCREENSIZE_ANY);
  AConfiguration_setScreenSize(test, ACONFIGURATION_SCREENSIZE_SMALL);
  CHECK(AConfiguration_isBetterThan(test, base, size_req) == 0, "small must not beat unqualified on normal");
  CHECK(AConfiguration_isBetterThan(base, test, size_req) == 1, "unqualified must beat small on normal");
  AConfiguration_setScreenSize(test, ACONFIGURATION_SCREENSIZE_NORMAL);
  CHECK(AConfiguration_isBetterThan(test, base, size_req) == 1, "explicit normal beats unqualified on normal");
  CHECK(AConfiguration_isBetterThan(base, test, size_req) == 0, "unqualified must not beat explicit normal on normal");

  AConfiguration_setScreenSize(size_req, ACONFIGURATION_SCREENSIZE_SMALL);
  AConfiguration_setScreenSize(base, ACONFIGURATION_SCREENSIZE_ANY);
  AConfiguration_setScreenSize(test, ACONFIGURATION_SCREENSIZE_SMALL);
  CHECK(AConfiguration_isBetterThan(test, base, size_req) == 1, "small beats unqualified on small");
  CHECK(AConfiguration_isBetterThan(base, test, size_req) == 0, "unqualified must not beat small on small");
  AConfiguration_delete(size_req);

  // isBetterThan with requested == NULL (isMoreSpecificThan): returns 1 when base is more specific than test.
  AConfiguration_delete(base);
  AConfiguration_delete(test);
  base = AConfiguration_new();
  test = AConfiguration_new();
  AConfiguration_setOrientation(test, ACONFIGURATION_ORIENTATION_PORT);
  CHECK(AConfiguration_isBetterThan(test, base, NULL) == 1, "port more specific than empty");
  CHECK(AConfiguration_isBetterThan(base, test, NULL) == 0, "empty not more specific than port");
  CHECK(AConfiguration_isBetterThan(test, test, NULL) == 0, "equal not better than itself");

  // With requested == NULL, AOSP ignores density (empty vs density-only must return 0 in both directions).
  AConfiguration_delete(base);
  AConfiguration_delete(test);
  base = AConfiguration_new();
  test = AConfiguration_new();
  AConfiguration_setDensity(test, ACONFIGURATION_DENSITY_XHIGH);
  CHECK(AConfiguration_isBetterThan(test, base, NULL) == 0, "density alone not more specific when req == NULL");
  CHECK(AConfiguration_isBetterThan(base, test, NULL) == 0, "empty not more specific than density when req == NULL");

done:
  AConfiguration_delete(test);
  AConfiguration_delete(base);
  AConfiguration_delete(req);
  return fail_msg(env, err);
}

typedef struct {
  AAssetManager *am;
  jint snapshot[23];
} ThreadArg;

static void *read_on_native_thread(void *arg) {
  ThreadArg *t = (ThreadArg *)arg;
  AConfiguration *cfg = AConfiguration_new();
  if (cfg) {
    AConfiguration_fromAssetManager(cfg, t->am);
    fill_snapshot(cfg, t->snapshot);
    AConfiguration_delete(cfg);
  }
  return NULL;
}

JNIEXPORT jintArray JNICALL Java_dev_apksim_composeapp_AconfigFixture_snapshotFromAssetManager(
    JNIEnv *env, jclass cls, jobject assetManager, jboolean onNativeThread) {
  (void)cls;
  AAssetManager *am = AAssetManager_fromJava(env, assetManager);
  jint values[23];
  memset(values, 0, sizeof values);
  if (onNativeThread) {
    ThreadArg arg;
    memset(&arg, 0, sizeof arg);
    arg.am = am;
    pthread_t th;
    if (pthread_create(&th, NULL, read_on_native_thread, &arg) == 0) {
      pthread_join(th, NULL);
      memcpy(values, arg.snapshot, sizeof values);
    }
  } else {
    AConfiguration *cfg = AConfiguration_new();
    if (cfg) {
      AConfiguration_fromAssetManager(cfg, am);
      fill_snapshot(cfg, values);
      AConfiguration_delete(cfg);
    }
  }
  jintArray out = (*env)->NewIntArray(env, 23);
  if (out) (*env)->SetIntArrayRegion(env, out, 0, 23, values);
  return out;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_AconfigFixture_diffAssetManagers(
    JNIEnv *env, jclass cls, jobject am1, jobject am2) {
  (void)cls;
  AAssetManager *a1 = AAssetManager_fromJava(env, am1);
  AAssetManager *a2 = AAssetManager_fromJava(env, am2);
  AConfiguration *c1 = AConfiguration_new();
  AConfiguration *c2 = AConfiguration_new();
  AConfiguration_fromAssetManager(c1, a1);
  AConfiguration_fromAssetManager(c2, a2);
  jint d = AConfiguration_diff(c1, c2);
  AConfiguration_delete(c2);
  AConfiguration_delete(c1);
  return d;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_AconfigFixture_matchAssetManagers(
    JNIEnv *env, jclass cls, jobject amBase, jobject amReq) {
  (void)cls;
  AAssetManager *ab = AAssetManager_fromJava(env, amBase);
  AAssetManager *ar = AAssetManager_fromJava(env, amReq);
  AConfiguration *cb = AConfiguration_new();
  AConfiguration *cr = AConfiguration_new();
  AConfiguration_fromAssetManager(cb, ab);
  AConfiguration_fromAssetManager(cr, ar);
  jint m = AConfiguration_match(cb, cr);
  AConfiguration_delete(cr);
  AConfiguration_delete(cb);
  return m;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_AconfigFixture_isBetterAssetManagers(
    JNIEnv *env, jclass cls, jobject amBase, jobject amTest, jobject amReq) {
  (void)cls;
  AAssetManager *ab = AAssetManager_fromJava(env, amBase);
  AAssetManager *at = AAssetManager_fromJava(env, amTest);
  AAssetManager *ar = amReq ? AAssetManager_fromJava(env, amReq) : NULL;
  AConfiguration *cb = AConfiguration_new();
  AConfiguration *ct = AConfiguration_new();
  AConfiguration *cr = ar ? AConfiguration_new() : NULL;
  AConfiguration_fromAssetManager(cb, ab);
  AConfiguration_fromAssetManager(ct, at);
  if (cr) AConfiguration_fromAssetManager(cr, ar);
  jint better = AConfiguration_isBetterThan(cb, ct, cr);
  AConfiguration_delete(cr);
  AConfiguration_delete(ct);
  AConfiguration_delete(cb);
  return better;
}
