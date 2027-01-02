package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.app.Activity;
import android.app.LocaleConfig;
import android.app.SearchManager;
import android.app.SearchableInfo;
import android.media.audiofx.BassBoost;
import android.media.audiofx.Equalizer;
import android.content.Context;
import android.content.Intent;
import android.content.MutableContextWrapper;
import android.graphics.Insets;
import android.graphics.Rect;
import android.media.*;
import android.opengl.GLU;
import android.os.*;
import android.util.StateSet;
import android.view.OrientationEventListener;
import android.view.WindowInsets;
import android.webkit.MimeTypeMap;
import android.widget.TextClock;
import android.window.BackEvent;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.util.*;

/** Locale lists, search boxes, picture notes, media routes, insets and other small platform classes. */
final class Odds {
  private Odds() {}

  static void check(Activity context) {
    fact("filter.dump", () -> {
      android.content.IntentFilter f = new android.content.IntentFilter("act");
      f.addCategory("cat"); f.addDataScheme("https"); f.addDataAuthority("*.example.org", "80"); f.addDataPath("/a", PatternMatcher.PATTERN_PREFIX); f.addDataType("text/*"); f.setPriority(3);
      List<String> lines = new ArrayList<>();
      f.dump(lines::add, "- ");
      return lines;
    });
    // Classes outside the SDK that libraries look up by name.
    fact("hidden.services", () -> Class.forName("android.os.ServiceManager").getMethod("getService", String.class).invoke(null, "no.such.service"));
    fact("hidden.properties", () -> {
      Class<?> c = Class.forName("android.os.SystemProperties");
      return c.getMethod("get", String.class).invoke(null, "no.such") + "|" + c.getMethod("get", String.class, String.class).invoke(null, "no.such", "other") + "|"
          + c.getMethod("getInt", String.class, int.class).invoke(null, "ro.build.version.sdk", 0).equals(Build.VERSION.SDK_INT) + c.getMethod("getBoolean", String.class, boolean.class).invoke(null, "no.such", true);
    });
    fact("sax.driver", () -> {
      StringBuilder out = new StringBuilder();
      org.xmlpull.v1.sax2.Driver d = new org.xmlpull.v1.sax2.Driver();
      d.setContentHandler(new org.xml.sax.helpers.DefaultHandler() {
        @Override public void startPrefixMapping(String p, String uri) { out.append("+").append(p).append('=').append(uri).append(' '); }
        @Override public void endPrefixMapping(String p) { out.append("-").append(p).append(' '); }
        @Override public void startElement(String uri, String name, String q, org.xml.sax.Attributes a) { out.append('<').append(uri).append(',').append(name).append(',').append(q); for (int i = 0; i < a.getLength(); i++) out.append(' ').append(a.getQName(i)).append('=').append(a.getValue(i)); out.append(a.getValue("none")).append("> "); }
        @Override public void characters(char[] c, int from, int n) { out.append(new String(c, from, n)).append(' '); }
        @Override public void endElement(String uri, String name, String q) { out.append("</").append(q).append("> "); }
      });
      d.parse(new org.xml.sax.InputSource(new java.io.StringReader("<r xmlns:p='urn:p' a='1'><p:x p:b='2'>text</p:x></r>")));
      try { d.parse(new org.xml.sax.InputSource(new java.io.StringReader("<r><x></r>"))); } catch (org.xml.sax.SAXParseException e) { out.append("broken"); }
      return out;
    });
    fact("locale.file", () -> { LocaleConfig c = new LocaleConfig(context); return c.getStatus() + " " + c.getSupportedLocales(); });
    fact("locale.list", () -> {
      LocaleConfig c = new LocaleConfig(LocaleList.forLanguageTags("fr,ja"));
      Parcel p = Parcel.obtain();
      c.writeToParcel(p, 0);
      p.setDataPosition(0);
      LocaleConfig back = LocaleConfig.CREATOR.createFromParcel(p);
      return back.getStatus() + " " + back.getSupportedLocales().toLanguageTags();
    });
    fact("effects.use", () -> {
      Equalizer e = new Equalizer(0, 1);
      StringBuilder out = new StringBuilder(e.getNumberOfBands() + " bands " + e.getNumberOfPresets() + " presets " + e.getPresetName((short) 1) + " " + e.getBandLevelRange()[0] + ".." + e.getBandLevelRange()[1] + " " + e.getCenterFreq((short) 2) + " " + e.getBand(3000000));
      out.append(' ').append(e.getEnabled()).append(e.setEnabled(true)).append(e.getEnabled()).append(e.hasControl());
      e.usePreset((short) 3);
      e.setBandLevel((short) 0, (short) 700);
      out.append(' ').append(e.getProperties());
      try { e.setBandLevel((short) 9, (short) 0); } catch (IllegalArgumentException x) { out.append(" no band"); }
      e.release();
      try { e.getEnabled(); } catch (IllegalStateException x) { out.append(" released"); }
      BassBoost b = new BassBoost(0, 1);
      b.setStrength((short) 500);
      out.append(' ').append(b.getStrengthSupported()).append(' ').append(b.getRoundedStrength()).append(' ').append(b.getProperties());
      return out;
    });
    fact("alone.display", () -> {
      try { return context.getApplicationContext().getDisplay(); } catch (UnsupportedOperationException e) { return "no display"; }
    });
    fact("sticky", () -> {
      StringBuilder out = new StringBuilder();
      for (String action : new String[]{AudioManager.RINGER_MODE_CHANGED_ACTION, AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED, Intent.ACTION_BATTERY_CHANGED, Intent.ACTION_SCREEN_ON, "dev.apksim.NONE"}) {
        Intent last = context.registerReceiver(null, new android.content.IntentFilter(action));
        out.append(last == null ? "none " : last.getAction().replaceFirst(".*\\.", "") + " " + last.getIntExtra(AudioManager.EXTRA_RINGER_MODE, -1) + "; ");
      }
      return out;
    });
    fact("window.bars", () -> {
      android.view.WindowMetrics m = context.getWindowManager().getCurrentWindowMetrics();
      android.view.WindowMetrics all = context.getWindowManager().getMaximumWindowMetrics();
      Insets bars = m.getWindowInsets().getInsetsIgnoringVisibility(WindowInsets.Type.systemBars());
      return m.getBounds().equals(all.getBounds()) + " " + (bars.top > 0) + (bars.bottom > 0) + bars.left + bars.right + " " + (m.getDensity() == context.getResources().getDisplayMetrics().density);
    });
    fact("window.style", () -> context.getWindow().getInsetsController().getSystemBarsBehavior() + " " + (context.getWindow().getTransitionManager() != null) + (context.getWindow().getEnterTransition() != null) + (context.getWindow().getMediaController() == null));
    fact("services.absent", () -> {
      StringBuilder out = new StringBuilder();
      for (String name : new String[]{"no_such_service"}) out.append(context.getSystemService(name) == null ? "null " : name);
      return out.append(context.getSystemService(Context.POWER_SERVICE) == context.getSystemService(PowerManager.class));
    });
    fact("activity.options", () -> {
      android.app.ActivityOptions o = android.app.ActivityOptions.makeBasic();
      String before = o.getLaunchDisplayId() + " " + o.getLaunchBounds() + o.getSplashScreenStyle() + o.getPendingIntentBackgroundActivityStartMode() + o.isShareIdentityEnabled() + o.getLockTaskMode() + o.isPendingIntentBackgroundActivityLaunchAllowed();
      o.setLaunchDisplayId(3).setLaunchBounds(new Rect(1, 2, 3, 4)).setSplashScreenStyle(1).setShareIdentityEnabled(true).setLockTaskEnabled(true);
      o.setPendingIntentBackgroundActivityLaunchAllowed(false);
      Bundle b = o.toBundle();
      String bad;
      try { android.app.ActivityOptions.makeSceneTransitionAnimation(context, context.getWindow().getDecorView(), null); bad = "no"; } catch (IllegalArgumentException e) { bad = e.getMessage(); }
      return before + "; " + o.getLaunchDisplayId() + " " + o.getLaunchBounds() + o.getSplashScreenStyle() + o.getPendingIntentBackgroundActivityStartMode() + o.isShareIdentityEnabled() + o.getLockTaskMode() + o.isPendingIntentBackgroundActivityLaunchAllowed()
          + "; " + b.getInt("android.activity.launchDisplayId", -7) + " " + b.getParcelable("android:activity.launchBounds") + "; " + bad;
    });
    fact("media.abilities", () -> {
      ApplicationMediaCapabilities c = new ApplicationMediaCapabilities.Builder().addSupportedVideoMimeType("video/hevc").addSupportedHdrType(MediaFeature.HdrType.HDR10).addUnsupportedHdrType(MediaFeature.HdrType.HLG).build();
      Parcel p = Parcel.obtain();
      c.writeToParcel(p, 0);
      p.setDataPosition(0);
      c = ApplicationMediaCapabilities.CREATOR.createFromParcel(p);
      String bad;
      try { new ApplicationMediaCapabilities.Builder().addSupportedHdrType("x"); bad = "no"; } catch (IllegalArgumentException e) { bad = e.getMessage(); }
      try { new ApplicationMediaCapabilities.Builder().addSupportedVideoMimeType("audio/x"); } catch (IllegalArgumentException e) { bad += e.getMessage(); }
      try { new ApplicationMediaCapabilities.Builder().addSupportedHdrType(MediaFeature.HdrType.HLG).build(); } catch (UnsupportedOperationException e) { bad += e.getMessage(); }
      return c + " " + c.isVideoMimeTypeSupported("VIDEO/HEVC") + c.isHdrTypeSupported(MediaFeature.HdrType.HLG) + c.isFormatSpecified("video/av01") + " " + bad;
    });
    fact("search", () -> {
      SearchableInfo s = ((SearchManager) context.getSystemService(Context.SEARCH_SERVICE)).getSearchableInfo(context.getComponentName());
      return context.getString(s.getHintId()) + " " + s.getSuggestAuthority() + " " + s.getSuggestPath() + " " + s.getSuggestSelection() + " " + s.getSuggestThreshold()
          + " " + s.shouldRewriteQueryFromText() + s.shouldRewriteQueryFromData() + s.getVoiceSearchEnabled() + s.getVoiceSearchLaunchRecognizer() + s.getVoiceSearchLaunchWebSearch()
          + " " + s.getImeOptions() + " " + s.getInputType() + " " + s.getSearchActivity().getShortClassName();
    });
    fact("exif", () -> {
      ExifInterface e = new ExifInterface(new ByteArrayInputStream(picture()));
      float[] at = new float[2];
      return e.getAttribute("Make") + " " + e.getAttributeInt("Orientation", 0) + " " + e.getAttribute("ExposureTime") + " " + e.getAttribute("FocalLength") + " " + e.getAttributeDouble("FocalLength", 0)
          + " " + e.getAttribute("DateTimeOriginal") + " " + e.getAttribute("GPSLatitude") + " " + e.getLatLong(at) + " " + Arrays.toString(at)
          + " " + e.hasThumbnail() + " " + e.getAttribute("Model") + " " + e.getAttribute("ImageWidth");
    });
    fact("exif.none", () -> { ExifInterface e = new ExifInterface(new ByteArrayInputStream(new byte[]{1, 2, 3})); return e.getAttribute("Orientation") + " " + e.getAttributeInt("Orientation", 7); });
    fact("mime.ext", () -> MimeTypeMap.getFileExtensionFromUrl("https://a.b/c/d.tar.gz?x=1#y") + "," + MimeTypeMap.getFileExtensionFromUrl("https://a.b/c") + "," + MimeTypeMap.getFileExtensionFromUrl(""));
    Mimes.check();
    fact("glu", () -> GLU.gluErrorString(0) + "," + GLU.gluErrorString(1282) + "," + GLU.gluErrorString(7));
    fact("states", () -> StateSet.WILD_CARD.length + " " + Arrays.toString(StateSet.NOTHING) + StateSet.stateSetMatches(new int[]{1, -2}, new int[]{1, 3}));
    fact("egl", () -> {
      javax.microedition.khronos.egl.EGL10 old = (javax.microedition.khronos.egl.EGL10) javax.microedition.khronos.egl.EGLContext.getEGL();
      javax.microedition.khronos.egl.EGLDisplay display = old.eglGetDisplay(javax.microedition.khronos.egl.EGL10.EGL_DEFAULT_DISPLAY);
      android.opengl.EGLDisplay none = android.opengl.EGL14.eglGetDisplay(android.opengl.EGL14.EGL_DEFAULT_DISPLAY);
      int[] version = new int[2];
      return (display == javax.microedition.khronos.egl.EGL10.EGL_NO_DISPLAY) + " " + old.eglGetError() + " " + old.eglInitialize(display, version) + " " + old.eglGetError() + " " + old.eglGetError()
          + " " + none.equals(android.opengl.EGL14.EGL_NO_DISPLAY) + " " + android.opengl.EGL14.eglInitialize(none, version, 0, version, 1) + " " + android.opengl.EGL14.eglGetError();
    });
    fact("restrictions", () -> {
      android.content.RestrictionsManager m = context.getSystemService(android.content.RestrictionsManager.class);
      List<android.content.RestrictionEntry> all = m.getManifestRestrictions(context.getPackageName());
      Bundle b = android.content.RestrictionsManager.convertRestrictionsToBundle(all);
      return all.size() + all.get(0).getTitle() + b.getBoolean("on") + b.getString("server") + b.getInt("count") + m.hasRestrictionsProvider() + m.getApplicationRestrictions().size();
    });
    fact("effects", () -> {
      return android.media.audiofx.AudioEffect.EFFECT_TYPE_AEC + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_NS + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_AGC
          + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_EQUALIZER + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_BASS_BOOST + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_VIRTUALIZER
          + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_LOUDNESS_ENHANCER + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_DYNAMICS_PROCESSING + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_HAPTIC_GENERATOR
          + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_ENV_REVERB + " " + android.media.audiofx.AudioEffect.EFFECT_TYPE_PRESET_REVERB;
    });
    fact("back", () -> new BackEvent(1, 2, 0.5f, BackEvent.EDGE_RIGHT).getSwipeEdge() + " " + new BackEvent(1, 2, 0.5f, 1).getProgress());
    fact("wrapper", () -> {
      MutableContextWrapper w = new MutableContextWrapper(context.getApplicationContext());
      boolean before = w.getBaseContext() == context;
      w.setBaseContext(context);
      return before + " " + (w.getBaseContext() == context) + " " + w.getPackageName();
    });
    fact("worksource", () -> new WorkSource().equals(new WorkSource()) + " " + new WorkSource());
    fact("shortcutIcon", () -> { Intent.ShortcutIconResource r = Intent.ShortcutIconResource.fromContext(context, R_FIND(context)); return r.packageName + " " + r.resourceName; });
    fact("strict", () -> (StrictMode.VmPolicy.LAX != null) + " " + (StrictMode.ThreadPolicy.LAX != null));
    fact("dirs", () -> context.getObbDir() + " " + context.getExternalMediaDirs()[0] + " " + context.getObbDirs().length + " " + context.getObbDir().isDirectory());
    fact("prefs.delete", () -> {
      context.getSharedPreferences("gone", 0).edit().putInt("a", 1).commit();
      return context.deleteSharedPreferences("gone") + " " + context.getSharedPreferences("gone", 0).getAll();
    });
    fact("tilt", () -> { OrientationEventListener l = new OrientationEventListener(context) { @Override public void onOrientationChanged(int o) {} }; l.disable(); return "made"; });
    fact("clock", () -> {
      int[] calls = {0};
      new TextClock(context) { { calls[0] = 0; } @Override public void setText(CharSequence text, BufferType type) { super.setText(text, type); calls[0]++; } };
      return calls[0];
    });
    fact("colour", () -> context.getColor(android.R.color.system_primary_fixed) != 0);
    if (Build.VERSION.SDK_INT >= 35) fact("bounds", () -> {
      WindowInsets i = new WindowInsets.Builder().setInsets(WindowInsets.Type.statusBars(), Insets.of(0, 40, 0, 0))
          .setBoundingRects(WindowInsets.Type.statusBars(), Collections.singletonList(new Rect(0, 0, 100, 40))).build();
      return i.getBoundingRects(WindowInsets.Type.statusBars()) + " " + i.getBoundingRects(WindowInsets.Type.navigationBars());
    });
    fact("focus", () -> {
      AudioFocusRequest r = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN).setOnAudioFocusChangeListener(c -> {}, new Handler(Looper.getMainLooper())).build();
      AudioManager m = context.getSystemService(AudioManager.class);
      return m.requestAudioFocus(r) + " " + m.abandonAudioFocusRequest(r);
    });
    fact("routes", () -> {
      MediaRoute2Info r = new MediaRoute2Info.Builder("a", "Room").addFeature("x").setVolumeMax(9).setVolume(3).build();
      RoutingSessionInfo s = new RoutingSessionInfo.Builder("s", "p.q").addSelectedRoute("a").build();
      return r.getId() + r.getName() + r.getFeatures() + r.getVolume() + r.getVolumeMax() + r.isSystemRoute() + r.getType() + " " + s.getSelectedRoutes() + s.getClientPackageName() + s.getSelectableRoutes();
    });
  }

  private static int R_FIND(Context context) { return context.getResources().getIdentifier("find", "string", context.getPackageName()); }

  /** A JPEG with nothing in it but notes. */
  private static byte[] picture() throws Exception {
    ByteArrayOutputStream tail = new ByteArrayOutputStream();
    // Big endian TIFF: the image directory, the photo's, the place's, then the values that do not fit in an entry.
    int image = 8, photo = image + 2 + 5 * 12 + 4, place = photo + 2 + 3 * 12 + 4, data = place + 2 + 4 * 12 + 4;
    DataOutputStream values = new DataOutputStream(tail);
    ByteArrayOutputStream head = new ByteArrayOutputStream();
    DataOutputStream out = new DataOutputStream(head);
    out.writeBytes("MM"); out.writeShort(42); out.writeInt(image);
    out.writeShort(5);
    entry(out, 271, 2, 7, data + tail.size()); values.writeBytes("Camera\0");
    values.writeByte(0);
    out.writeShort(274); out.writeShort(3); out.writeInt(1); out.writeShort(6); out.writeShort(0);
    entry(out, 272, 2, 3, 0x41420000);
    entry(out, 34665, 4, 1, photo);
    entry(out, 34853, 4, 1, place);
    out.writeInt(0);
    out.writeShort(3);
    entry(out, 33434, 5, 1, data + tail.size()); values.writeInt(1); values.writeInt(50);
    entry(out, 36867, 2, 20, data + tail.size()); values.writeBytes("2024:05:06 07:08:09\0");
    entry(out, 37386, 5, 1, data + tail.size()); values.writeInt(9); values.writeInt(2);
    out.writeInt(0);
    out.writeShort(4);
    entry(out, 1, 2, 2, 'S' << 24);
    entry(out, 2, 5, 3, data + tail.size()); for (int v : new int[]{33, 1, 30, 1, 0, 1}) values.writeInt(v);
    entry(out, 3, 2, 2, 'E' << 24);
    entry(out, 4, 5, 3, data + tail.size()); for (int v : new int[]{151, 1, 15, 1, 0, 1}) values.writeInt(v);
    out.writeInt(0);
    ByteArrayOutputStream all = new ByteArrayOutputStream();
    DataOutputStream file = new DataOutputStream(all);
    file.writeShort(0xffd8); file.writeShort(0xffe1); file.writeShort(2 + 6 + head.size() + tail.size());
    file.writeBytes("Exif\0\0"); file.write(head.toByteArray()); file.write(tail.toByteArray());
    file.writeShort(0xffd9);
    return all.toByteArray();
  }
  private static void entry(DataOutputStream out, int tag, int type, int count, int value) throws Exception {
    out.writeShort(tag); out.writeShort(type); out.writeInt(count); out.writeInt(value);
  }
}
