package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.content.Context;
import android.content.Intent;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.hardware.SensorManager;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraDevice;
import android.hardware.camera2.CaptureRequest;
import android.location.GnssStatus;
import android.os.storage.StorageManager;
import android.os.storage.StorageVolume;
import android.provider.CalendarContract;
import android.provider.CallLog;
import android.provider.ContactsContract;
import android.provider.MediaStore;
import android.text.BidiFormatter;
import android.text.Html;
import android.text.Spanned;
import android.text.style.*;
import android.webkit.URLUtil;
import java.util.Arrays;
import java.util.Collections;
import java.util.Locale;

/** HTML, mixed directions, addresses of providers, shortcuts and the arithmetic of sensors. */
final class Texts {
  private Texts() {}

  /** The text and every span: its kind, its range and what it holds. */
  private static String spans(CharSequence text) {
    StringBuilder out = new StringBuilder("\"" + text + "\"");
    if (!(text instanceof Spanned)) return out.toString();
    Spanned s = (Spanned) text;
    String[] all = new String[s.getSpans(0, s.length(), Object.class).length];
    int n = 0;
    for (Object o : s.getSpans(0, s.length(), Object.class))
      all[n++] = !o.getClass().getName().startsWith("android.text.style.") ? "" : " " + o.getClass().getSimpleName() + s.getSpanStart(o) + "-" + s.getSpanEnd(o) + "/" + s.getSpanFlags(o)
          + (o instanceof StyleSpan ? ":" + ((StyleSpan) o).getStyle() : o instanceof URLSpan ? ":" + ((URLSpan) o).getURL()
          : o instanceof ForegroundColorSpan ? ":" + Integer.toHexString(((ForegroundColorSpan) o).getForegroundColor())
          : o instanceof BackgroundColorSpan ? ":" + Integer.toHexString(((BackgroundColorSpan) o).getBackgroundColor())
          : o instanceof RelativeSizeSpan ? ":" + ((RelativeSizeSpan) o).getSizeChange() : o instanceof TypefaceSpan ? ":" + ((TypefaceSpan) o).getFamily()
          : o instanceof AlignmentSpan ? ":" + ((AlignmentSpan) o).getAlignment() : "");
    Arrays.sort(all);
    for (String one : all) out.append(one);
    return out.toString();
  }

  private static void html(String name, String source) {
    fact("html." + name, () -> spans(Html.fromHtml(source, Html.FROM_HTML_MODE_LEGACY)));
    fact("html." + name + ".compact", () -> spans(Html.fromHtml(source, Html.FROM_HTML_MODE_COMPACT)));
  }

  static void run(Context context) {
    html("plain", "a  b\n c &amp; &lt;d&gt; &nbsp;&eacute;&#233;&#xe9; &bogus; 1 < 2");
    html("inline", "<b>bold <i>both</b> italic</i> <u>under</u><s>gone</s> x<sup>2</sup><sub>i</sub> <tt>code</tt> <big>B</big><small>s</small>");
    html("blocks", "<p>one</p><p>two<br>three<div>four</div>five<h2>Head</h2>six<blockquote>said</blockquote>end");
    html("list", "before<ul><li>one<li>two <b>bold</b></li></ul>after");
    html("links", "<a href='https://x.y/?a=1&amp;b=2'>link</a> <a name=n>anchor</a> <font color=\"#ff0000\" face='serif'>red</font> <font color=green>g</font>");
    html("css", "<span style=\"color:#00ff00; background-color:blue; text-decoration:line-through\">s</span><p style=\"text-align:center\">mid</p>tail");
    html("broken", "<b>never closed <i>twice</b><unknown x=y>text</unknown><!-- not shown --></p><img");
    fact("html.tags", () -> {
      StringBuilder seen = new StringBuilder();
      Html.fromHtml("a<x-one>b</x-one><ol><li>c</ol>", 0, null, (opening, tag, out, reader) -> seen.append(opening ? "+" : "-").append(tag).append(out.length()).append(' '));
      return seen;
    });
    fact("html.to", () -> Html.toHtml(Html.fromHtml("a <b>b <i>c</i></b> <u>d</u>  e<br>f<p>g &lt; \u00e9 \ud83d\ude00</p><blockquote>q</blockquote><a href=h>l</a>", 0), Html.TO_HTML_PARAGRAPH_LINES_CONSECUTIVE));
    fact("html.lines", () -> Html.toHtml(Html.fromHtml("a<br>b<ul><li>one</li><li>two</li></ul><p style=\"text-align:end\">z <font color=red>r</font><tt>t</tt><big>x</big></p>", 0), Html.TO_HTML_PARAGRAPH_LINES_INDIVIDUAL));
    fact("html.escape", () -> Html.escapeHtml("<a & b>   'q' \"r\" \u00e9\n\ud83d\ude00"));

    String hebrew = "\u05d0\u05d1";
    fact("bidi", () -> BidiFormatter.getInstance(Locale.US).unicodeWrap(hebrew) + BidiFormatter.getInstance(true).unicodeWrap("abc") + BidiFormatter.getInstance(false).unicodeWrap("abc")
        + BidiFormatter.getInstance(false).unicodeWrap("abc " + hebrew) + BidiFormatter.getInstance(false).unicodeWrap(hebrew, false) + BidiFormatter.getInstance(Locale.US).isRtl(hebrew)
        + new BidiFormatter.Builder(new Locale("iw")).stereoReset(false).build().unicodeWrap("x1"));

    fact("url.names", () -> URLUtil.guessFileName("https://a.b/c/file%20one.pdf?x=1", null, null) + " " + URLUtil.guessFileName("https://a.b/", null, "image/png") + " "
        + URLUtil.guessFileName("https://a.b/x", "attachment; filename=\"r.txt\"", "text/plain") + " " + URLUtil.guessFileName("https://a.b/doc.php", null, "application/pdf"));
    fact("url.kinds", () -> URLUtil.isValidUrl("https://a") + " " + URLUtil.isValidUrl("a.b") + URLUtil.isNetworkUrl("HTTP://x") + URLUtil.isFileUrl("file:///android_asset/x") + URLUtil.isAssetUrl("file:///android_asset/x")
        + URLUtil.stripAnchor("a#b") + " " + URLUtil.guessUrl("example") + " " + URLUtil.guessUrl("a.com/b") + " " + URLUtil.composeSearchUrl("a b&c", "https://s/?q=%s", "%s"));

    fact("sensor.matrix", () -> {
      float[] r = new float[9], i = new float[9], o = new float[3], q = new float[4], m = new float[9];
      boolean ok = SensorManager.getRotationMatrix(r, i, new float[]{0.5f, 1f, 9.7f}, new float[]{20f, 30f, -40f});
      SensorManager.getOrientation(r, o);
      boolean mapped = SensorManager.remapCoordinateSystem(r, SensorManager.AXIS_Y, SensorManager.AXIS_MINUS_X, m);
      return ok + " " + round(r) + round(o) + round(SensorManager.getInclination(i)) + mapped + round(m) + SensorManager.remapCoordinateSystem(r, 1, 1, m);
    });
    fact("sensor.vector", () -> {
      float[] r = new float[16], q = new float[4], d = new float[3], b = new float[16];
      SensorManager.getRotationMatrixFromVector(r, new float[]{0.1f, 0.2f, 0.3f});
      SensorManager.getRotationMatrixFromVector(b, new float[]{0.1f, 0.1f, 0.1f, 0.98f});
      SensorManager.getQuaternionFromVector(q, new float[]{0.1f, 0.2f, 0.3f});
      SensorManager.getAngleChange(d, r, b);
      return round(r) + round(q) + round(d) + round(SensorManager.getAltitude(SensorManager.PRESSURE_STANDARD_ATMOSPHERE, 900f));
    });
    fact("gnss", () -> {
      GnssStatus s = new GnssStatus.Builder().addSatellite(GnssStatus.CONSTELLATION_GPS, 5, 30f, 40f, 50f, true, false, true, false, 9f, true, 7f).build();
      return s.getSatelliteCount() + " " + s.getSvid(0) + s.getCn0DbHz(0) + s.usedInFix(0) + s.hasAlmanacData(0) + s.hasCarrierFrequencyHz(0) + s.getBasebandCn0DbHz(0) + s.getConstellationType(0);
    });
    fact("camera.keys", () -> CaptureRequest.CONTROL_AE_MODE.getName() + " " + CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE.getName() + " " + CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL.getName()
        + " " + CameraCharacteristics.LENS_FACING.getName() + " " + CaptureRequest.CONTROL_AE_MODE.equals(CaptureRequest.CONTROL_AF_MODE) + " " + CaptureRequest.JPEG_ORIENTATION);
    fact("camera.callback", () -> {
      CameraDevice.StateCallback c = new CameraDevice.StateCallback() {
        @Override public void onOpened(CameraDevice camera) {}
        @Override public void onDisconnected(CameraDevice camera) {}
        @Override public void onError(CameraDevice camera, int error) {}
      };
      c.onClosed(null);
      return "told";
    });
    fact("addresses", () -> ContactsContract.AUTHORITY_URI + " " + ContactsContract.Contacts.CONTENT_URI + " " + ContactsContract.CommonDataKinds.Phone.CONTENT_URI + " " + CalendarContract.Events.CONTENT_URI
        + " " + CallLog.Calls.CONTENT_URI + " " + MediaStore.Images.Media.EXTERNAL_CONTENT_URI + " " + MediaStore.Images.Thumbnails.EXTERNAL_CONTENT_URI + " " + ContactsContract.PhoneLookup.CONTENT_FILTER_URI);
    fact("media.store", () -> MediaStore.setRequireOriginal(MediaStore.Images.Media.EXTERNAL_CONTENT_URI) + " " + MediaStore.getRequireOriginal(MediaStore.setRequireOriginal(MediaStore.AUTHORITY_URI))
        + " " + MediaStore.getVolumeName(MediaStore.Images.Media.EXTERNAL_CONTENT_URI) + " " + MediaStore.getExternalVolumeNames(context));
    fact("storage", () -> {
      StorageManager m = context.getSystemService(StorageManager.class);
      StorageVolume v = m.getPrimaryStorageVolume();
      return m.getStorageVolumes().size() + " " + v.isPrimary() + v.isRemovable() + v.isEmulated() + v.getState() + v.getUuid() + (m.getStorageVolume(context.getExternalFilesDir(null)) != null)
          + v.getMediaStoreVolumeName() + StorageManager.UUID_DEFAULT + m.getUuidForPath(context.getFilesDir()).equals(StorageManager.UUID_DEFAULT);
    });
    fact("shortcuts", () -> {
      ShortcutManager m = context.getSystemService(ShortcutManager.class);
      Intent intent = new Intent("go");
      ShortcutInfo a = new ShortcutInfo.Builder(context, "a").setShortLabel("A").setIntent(intent).setRank(2).build();
      ShortcutInfo b = new ShortcutInfo.Builder(context, "b").setShortLabel("B").setLongLabel("Bee").setIntent(intent).setCategories(Collections.singleton("c")).build();
      m.setDynamicShortcuts(Arrays.asList(a));
      m.addDynamicShortcuts(Arrays.asList(b));
      m.updateShortcuts(Arrays.asList(new ShortcutInfo.Builder(context, "a").setShortLabel("A2").build()));
      StringBuilder out = new StringBuilder();
      for (ShortcutInfo s : m.getDynamicShortcuts()) out.append(s.getId()).append(s.getShortLabel()).append(s.getLongLabel()).append(s.getIntent().getAction()).append(s.isDynamic()).append(s.isPinned()).append(s.getCategories()).append(' ');
      m.removeDynamicShortcuts(Arrays.asList("a"));
      out.append(m.getDynamicShortcuts().size());
      m.removeAllDynamicShortcuts();
      return out.append(m.getDynamicShortcuts().size()).append(m.isRateLimitingActive()).toString();
    });
    fact("shortcuts.declared", () -> {
      ShortcutManager m = context.getSystemService(ShortcutManager.class);
      StringBuilder out = new StringBuilder();
      for (ShortcutInfo s : m.getManifestShortcuts()) out.append(s.getId() + " " + s.getShortLabel() + " " + s.getLongLabel() + " " + s.getIntents().length + " " + s.getIntent().getAction() + " " + s.getIntent().getData()
          + " " + Integer.toHexString(s.getIntents()[0].getFlags()) + " " + s.getActivity().getShortClassName() + " " + s.isDynamic() + s.isImmutable() + s.isEnabled() + " " + s.getCategories() + " " + s.getRank() + "; ");
      try { m.setDynamicShortcuts(Arrays.asList(new ShortcutInfo.Builder(context, "write").setShortLabel("W").setIntent(new Intent("w")).build())); } catch (IllegalArgumentException e) { out.append(e.getMessage()); }
      return out.append(" " + m.getShortcuts(ShortcutManager.FLAG_MATCH_MANIFEST).size() + m.getDynamicShortcuts().size());
    });
    fact("shortcut.bad", () -> new ShortcutInfo.Builder(context, "a").setIntent(new Intent()));
  }

  private static String round(float... all) {
    StringBuilder out = new StringBuilder();
    for (float f : all) out.append(Math.round(f * 1000) / 1000f).append(' ');
    return out.toString();
  }
}
