package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.app.*;
import android.content.*;
import android.content.res.*;
import android.database.MatrixCursor;
import android.graphics.*;
import android.media.*;
import android.net.Uri;
import android.os.*;
import android.provider.ContactsContract;
import android.telephony.PhoneNumberFormattingTextWatcher;
import android.telephony.PhoneNumberUtils;
import android.telephony.SmsMessage;
import android.util.DisplayMetrics;
import android.util.TypedValue;
import java.io.File;
import java.text.AttributedCharacterIterator;
import java.util.*;

/** Phone numbers, batches of provider changes, image queues, resources by density and what else is asked now and then. */
final class Rest {
  private Rest() {}

  static void check(Activity context) {
    fact("phone.strip", () -> PhoneNumberUtils.stripSeparators("+1 (650) 555-0100,5") + " " + PhoneNumberUtils.normalizeNumber("+1 650 555 0100") + " " + PhoneNumberUtils.normalizeNumber("1-800-GOOG") + " "
        + PhoneNumberUtils.convertKeypadLettersToDigits("CALL me") + " " + PhoneNumberUtils.extractNetworkPortion("650555,12;3") + " " + PhoneNumberUtils.extractPostDialPortion("650555,12;3"));
    fact("phone.compare", () -> PhoneNumberUtils.compare("650 555 0100", "+16505550100") + " " + PhoneNumberUtils.compare("5550100", "5550101") + " " + PhoneNumberUtils.compare("12", "12") + " " + PhoneNumberUtils.toCallerIDMinMatch("+16505550100"));
    fact("phone.kinds", () -> PhoneNumberUtils.isGlobalPhoneNumber("+16505550100") + " " + PhoneNumberUtils.isGlobalPhoneNumber("65x") + " " + PhoneNumberUtils.isDialable('*') + PhoneNumberUtils.isReallyDialable('N') + PhoneNumberUtils.is12Key('#') + PhoneNumberUtils.isNonSeparator(',') + PhoneNumberUtils.isStartsPostDial('w') + PhoneNumberUtils.isISODigit('5'));
    fact("phone.format", () -> PhoneNumberUtils.formatNumber("6505550100", "US") + " " + PhoneNumberUtils.formatNumber("+16505550100", "US") + " " + PhoneNumberUtils.formatNumberToE164("(650) 555-0100", "US") + " " + PhoneNumberUtils.formatNumberToE164("12", "US"));
    fact("sms.length", () -> Arrays.toString(SmsMessage.calculateLength("hello", false)) + Arrays.toString(SmsMessage.calculateLength("h\u20acllo {", false)) + Arrays.toString(SmsMessage.calculateLength("\u4f60\u597d", false)));
    fact("ops", () -> {
      Uri u = Uri.parse("content://a.b/rows");
      ContentProviderOperation i = ContentProviderOperation.newInsert(u).withValue("name", "x").withValueBackReference("of", 0).withYieldAllowed(true).build();
      ContentProviderOperation d = ContentProviderOperation.newDelete(u).withSelection("id=?", new String[]{"1"}).withExpectedCount(1).build();
      return i.isInsert() + " " + i.isWriteOperation() + " " + i.isYieldAllowed() + " " + i.getUri() + " " + d.isDelete() + d.isReadOperation() + ContentProviderOperation.newAssertQuery(u).withValue("a", 1).build().isAssertQuery();
    });
    fact("ops.empty", () -> ContentProviderOperation.newUpdate(Uri.parse("content://a.b/rows")).build().isUpdate());
    fact("ops.apply", () -> {
      Log log = new Log();
      ArrayList<ContentProviderOperation> all = new ArrayList<>();
      Uri u = Uri.parse("content://a.b/rows");
      all.add(ContentProviderOperation.newInsert(u).withValue("name", "x").build());
      all.add(ContentProviderOperation.newInsert(u).withValue("name", "y").withValueBackReference("of", 0).build());
      all.add(ContentProviderOperation.newUpdate(u).withSelection("of=?", new String[1]).withSelectionBackReference(0, 1).withValue("n", 2).withExpectedCount(1).build());
      all.add(ContentProviderOperation.newDelete(u).withSelection("1", null).build());
      ContentProviderResult[] r = log.applyBatch(all);
      return Arrays.toString(r) + " " + log.said;
    });
    fact("ops.fail", () -> {
      ArrayList<ContentProviderOperation> all = new ArrayList<>();
      all.add(ContentProviderOperation.newDelete(Uri.parse("content://a.b/rows")).withExpectedCount(5).build());
      try { new Log().applyBatch(all); return "none"; } catch (OperationApplicationException e) { return e.getMessage() + " " + e.getNumSuccessfulYieldPoints(); }
    });
    fact("contacts", () -> ContactsContract.Contacts.getLookupUri(5, "key") + " " + ContactsContract.isProfileId(5));
    fact("exits", () -> context.getSystemService(ActivityManager.class).getHistoricalProcessExitReasons(null, 0, 5).size());
    fact("storage.state", () -> Environment.getExternalStorageState(context.getExternalFilesDir(null)) + " " + Environment.getExternalStorageState(new File("/system")) + " " + Environment.isExternalStorageRemovable(context.getExternalFilesDir(null)) + Environment.isExternalStorageEmulated(context.getExternalFilesDir(null)));
    fact("icu.fields", () -> android.icu.text.NumberFormat.Field.INTEGER + " " + android.icu.text.DateFormat.Field.YEAR + " " + android.icu.text.DateFormat.Field.ofCalendarField(2));
    fact("icu.parts", () -> {
      AttributedCharacterIterator i = android.icu.text.NumberFormat.getInstance(android.icu.util.ULocale.US).formatToCharacterIterator(1234.5);
      return i.getEndIndex() + " " + i.getAttributes().keySet();
    });
    fact("resources.own", () -> {
      DisplayMetrics m = new DisplayMetrics();
      m.setTo(context.getResources().getDisplayMetrics());
      Resources r = new Resources(context.getAssets(), m, new Configuration(context.getResources().getConfiguration()));
      return r.getString(id(context, "string", "find")) + " " + (r.getAssets() == context.getAssets());
    });
    fact("resources.density", () -> {
      TypedValue v = new TypedValue();
      context.getResources().getValueForDensity(android.R.drawable.ic_menu_add, DisplayMetrics.DENSITY_XHIGH, v, true);
      TypedValue w = new TypedValue();
      context.getResources().getValue("dev.apksim.platformfixture:string/find", w, true);
      return v.density + " " + v.string.toString().endsWith(".png") + " " + w.string + " " + context.getResources().getDrawableForDensity(android.R.drawable.ic_menu_add, DisplayMetrics.DENSITY_XXHIGH, null).getIntrinsicWidth();
    });
    fact("resources.extras", () -> {
      Bundle b = new Bundle();
      XmlResourceParser p = context.getResources().getXml(id(context, "xml", "extras"));
      while (p.next() != XmlResourceParser.START_TAG) {}
      context.getResources().parseBundleExtras(p, b);
      return b.get("a") + " " + b.get("b") + " " + b.get("c") + " " + b.get("d") + " " + b.size();
    });
    fact("reader", () -> {
      ImageReader r = ImageReader.newInstance(8, 4, PixelFormat.RGBA_8888, 2);
      String before = r.getWidth() + "x" + r.getHeight() + " " + r.getImageFormat() + " " + r.getMaxImages() + " " + r.acquireLatestImage() + " " + r.acquireNextImage() + " " + r.getSurface().isValid();
      r.close();
      return before;
    });
    fact("reader.frame", () -> {
      ImageReader r = ImageReader.newInstance(8, 4, PixelFormat.RGBA_8888, 2);
      Canvas c = r.getSurface().lockCanvas(null);
      c.drawColor(0xff102030);
      r.getSurface().unlockCanvasAndPost(c);
      Image i = r.acquireLatestImage();
      java.nio.ByteBuffer b = i.getPlanes()[0].getBuffer();
      String out = i.getWidth() + "x" + i.getHeight() + " " + i.getFormat() + " " + i.getPlanes()[0].getPixelStride() + " " + b.get(0) + "," + b.get(1) + "," + b.get(2) + "," + b.get(3) + " " + i.getCropRect();
      i.close();
      try { i.getPlanes(); } catch (IllegalStateException e) { out += " " + e.getMessage(); }
      out += " " + r.acquireNextImage();
      r.close();
      return out + " " + r.getSurface().isValid();
    });
    fact("texture.alone", () -> {
      SurfaceTexture t = new SurfaceTexture(7);
      t.setDefaultBufferSize(20, 10);
      android.view.Surface s = new android.view.Surface(t);
      Canvas c = s.lockCanvas(null);
      String out = c.getWidth() + "x" + c.getHeight() + " " + s.isValid();
      s.unlockCanvasAndPost(c);
      float[] m = new float[16];
      t.getTransformMatrix(m);
      try { t.updateTexImage(); } catch (IllegalStateException e) { out += " " + e.getMessage(); }
      t.release();
      return out + " " + Arrays.toString(m) + " " + t.isReleased();
    });
    fact("icu.dates", () -> {
      android.icu.text.SimpleDateFormat f = new android.icu.text.SimpleDateFormat("EEE, MMM d, h:mm a", android.icu.util.ULocale.US);
      f.setTimeZone(android.icu.util.TimeZone.getTimeZone("UTC"));
      AttributedCharacterIterator i = f.formatToCharacterIterator(new Date(0));
      StringBuilder out = new StringBuilder();
      for (char c = i.first(); c != AttributedCharacterIterator.DONE; c = i.setIndex(i.getRunLimit())) {
        out.append('[');
        for (int k = i.getIndex(), end = i.getRunLimit(); k < end; k++) out.append(i.setIndex(k));
        for (Object a : i.getAttributes().keySet()) out.append('|').append(((android.icu.text.DateFormat.Field) a).toString().replaceAll(".*\\(|\\)", ""));
        out.append(']');
      }
      return out;
    });
    fact("dynamics", () -> {
      android.media.audiofx.DynamicsProcessing.Config c = new android.media.audiofx.DynamicsProcessing.Config.Builder(0, 2, true, 3, false, 0, false, 0, true).setInputGainAllChannelsTo(-3).build();
      android.media.audiofx.DynamicsProcessing d = new android.media.audiofx.DynamicsProcessing(0, 5, c);
      android.media.audiofx.DynamicsProcessing.EqBand b = d.getPreEqBandByChannelIndex(0, 1);
      b.setGain(4);
      d.setPreEqBandAllChannelsTo(1, b);
      d.setEnabled(true);
      return d.getChannelCount() + " " + d.getInputGainByChannelIndex(1) + " " + Math.round(b.getCutoffFrequency()) + " " + d.getPreEqBandByChannelIndex(1, 1).getGain() + " " + d.getConfig().getMbcBandCount() + d.getConfig().isLimiterInUse() + " " + d.getLimiterByChannelIndex(0).getRatio() + " " + d.getEnabled();
    });
    fact("codec.points", () -> {
      MediaCodecInfo.VideoCapabilities.PerformancePoint p = new MediaCodecInfo.VideoCapabilities.PerformancePoint(1920, 1080, 60), q = new MediaCodecInfo.VideoCapabilities.PerformancePoint(1280, 720, 30);
      return p.covers(q) + " " + q.covers(p) + " " + p + " " + MediaCodecInfo.VideoCapabilities.PerformancePoint.UHD_30.covers(p) + " " + p.equals(new MediaCodecInfo.VideoCapabilities.PerformancePoint(1920, 1080, 60));
    });
    fact("download", () -> {
      DownloadManager.Request r = new DownloadManager.Request(Uri.parse("https://example.com/a.bin")).setTitle("a").addRequestHeader("K", "v").setNotificationVisibility(DownloadManager.Request.VISIBILITY_HIDDEN).setDestinationInExternalFilesDir(context, null, "a.bin").setAllowedOverMetered(false);
      try { new DownloadManager.Request(Uri.parse("file:///a")); return "none"; } catch (IllegalArgumentException e) { return e.getMessage() + " " + (r != null); }
    });
    fact("download.query", () -> { android.database.Cursor c = context.getSystemService(DownloadManager.class).query(new DownloadManager.Query().setFilterById(1)); return c == null ? "null" : c.getCount(); });
    fact("download.waits", () -> {
      if (context.checkSelfPermission("android.permission.INTERNET") != 0) return "no permission";
      DownloadManager m = context.getSystemService(DownloadManager.class);
      long id = m.enqueue(new DownloadManager.Request(Uri.parse("https://example.com/a.bin")).setTitle("A"));
      android.database.Cursor c = m.query(new DownloadManager.Query().setFilterById(id));
      c.moveToFirst();
      String out = c.getString(c.getColumnIndexOrThrow(DownloadManager.COLUMN_TITLE)) + " " + c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)) + " " + c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON));
      return out + " " + m.getUriForDownloadedFile(id) + " " + m.remove(id) + " " + m.query(new DownloadManager.Query()).getCount();
    });
    fact("sms.send", () -> { try { android.telephony.SmsManager.getDefault().sendTextMessage("5550100", null, "hi", null, null); return "sent"; } catch (SecurityException e) { return "refused"; } });
    fact("sms.parts", () -> { StringBuilder t = new StringBuilder(); for (int i = 0; i < 40; i++) t.append("words "); return android.telephony.SmsManager.getDefault().divideMessage(t.toString()).size() + " " + android.telephony.SmsManager.getDefault().divideMessage(t.toString()).get(0).length() + Arrays.toString(SmsMessage.calculateLength(t, false)); });
    fact("ops.mode", () -> { AppOpsManager a = context.getSystemService(AppOpsManager.class); return a.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, android.os.Process.myUid(), context.getPackageName()) + " " + AppOpsManager.permissionToOp("android.permission.CAMERA") + " " + a.noteProxyOpNoThrow(AppOpsManager.OPSTR_CAMERA, context.getPackageName()); });
    fact("remote.input", () -> {
      Intent i = new Intent();
      Bundle b = new Bundle();
      b.putCharSequence("reply", "yes");
      RemoteInput.addResultsToIntent(new RemoteInput[]{new RemoteInput.Builder("reply").build()}, i, b);
      return RemoteInput.getResultsFromIntent(i).get("reply") + " " + RemoteInput.getResultsSource(i);
    });
    fact("clip", () -> {
      ClipData c = ClipData.newPlainText("l", "text");
      c.addItem(new ClipData.Item("more", "<b>more</b>"));
      return c.getItemCount() + " " + c.getItemAt(1).getHtmlText() + " " + c.getItemAt(0).coerceToText(context) + " " + c.getItemAt(1).coerceToHtmlText(context) + " " + c.getDescription().hasMimeType("text/*") + " " + Arrays.toString(c.getDescription().filterMimeTypes("text/*")) + " " + c;
    });
  }
  private static int id(Context c, String type, String name) { return c.getResources().getIdentifier(name, type, c.getPackageName()); }

  /** Remembers what was asked of it. */
  private static final class Log extends ContentProvider {
    final List<String> said = new ArrayList<>();
    private int rows;
    @Override public boolean onCreate() { return true; }
    @Override public Uri insert(Uri u, ContentValues v) { said.add("insert " + new TreeMap<>(map(v))); return ContentUris.withAppendedId(u, ++rows + 10); }
    @Override public int delete(Uri u, String s, String[] a) { said.add("delete " + s + Arrays.toString(a)); return 2; }
    @Override public int update(Uri u, ContentValues v, String s, String[] a) { said.add("update " + map(v) + " " + s + Arrays.toString(a)); return 1; }
    @Override public android.database.Cursor query(Uri u, String[] p, String s, String[] a, String o) { return new MatrixCursor(new String[]{"a"}); }
    @Override public String getType(Uri u) { return null; }
    private static Map<String, Object> map(ContentValues v) { Map<String, Object> m = new TreeMap<>(); for (String k : v.keySet()) m.put(k, v.get(k)); return m; }
  }
}
