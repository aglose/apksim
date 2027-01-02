package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.app.*;
import android.app.role.RoleManager;
import android.appwidget.AppWidgetManager;
import android.content.*;
import android.content.pm.PackageManager;
import android.credentials.*;
import android.graphics.drawable.ColorDrawable;
import android.net.Uri;
import android.net.http.HttpEngine;
import android.net.http.HttpException;
import android.net.http.NetworkException;
import android.net.http.UrlRequest;
import android.net.http.UrlResponseInfo;
import android.os.*;
import android.provider.MediaStore;
import android.text.SpannableString;
import android.text.style.URLSpan;
import android.text.util.Linkify;
import android.print.PrintAttributes;
import android.widget.TextView;
import java.net.DatagramSocket;
import java.nio.ByteBuffer;
import java.time.LocalTime;
import java.util.*;
import java.util.concurrent.*;
import java.util.regex.Pattern;

/** Sign-in without a provider, the platform's HTTP client without a network, and system services asked in rarer ways. */
final class More {
  private More() {}

  static void check(Activity context) {
    PackageManager pm = context.getPackageManager();
    String me = context.getPackageName();
    int uid = android.os.Process.myUid();
    fact("credential.get", () -> {
      GetCredentialRequest r = new GetCredentialRequest.Builder(new Bundle()).addCredentialOption(new CredentialOption.Builder(Credential.TYPE_PASSWORD_CREDENTIAL, new Bundle(), new Bundle()).build()).build();
      Parcel p = Parcel.obtain();
      r.writeToParcel(p, 0);
      p.setDataPosition(0);
      GetCredentialRequest back = GetCredentialRequest.CREATOR.createFromParcel(p);
      return back.getCredentialOptions().get(0).getType() + " " + back.alwaysSendAppInfoToProvider() + " " + back.getOrigin() + " " + back.getCredentialOptions().get(0).isSystemProviderRequired();
    });
    fact("credential.empty", () -> new GetCredentialRequest.Builder(new Bundle()).build());
    fact("credential.none", () -> {
      String[] said = new String[3];
      CountDownLatch all = new CountDownLatch(3);
      CredentialManager m = context.getSystemService(CredentialManager.class);
      Executor now = Runnable::run;
      GetCredentialRequest r = new GetCredentialRequest.Builder(new Bundle()).addCredentialOption(new CredentialOption.Builder("a.b", new Bundle(), new Bundle()).build()).build();
      m.getCredential(context, r, null, now, new OutcomeReceiver<GetCredentialResponse, GetCredentialException>() {
        @Override public void onResult(GetCredentialResponse x) { said[0] = "result"; all.countDown(); }
        @Override public void onError(GetCredentialException e) { said[0] = e.getType() + ": " + e.getMessage(); all.countDown(); }
      });
      m.createCredential(context, new CreateCredentialRequest.Builder("a.b", new Bundle(), new Bundle()).build(), null, now, new OutcomeReceiver<CreateCredentialResponse, CreateCredentialException>() {
        @Override public void onResult(CreateCredentialResponse x) { said[1] = "result"; all.countDown(); }
        @Override public void onError(CreateCredentialException e) { said[1] = e.getType(); all.countDown(); }
      });
      m.clearCredentialState(new ClearCredentialStateRequest(new Bundle()), null, now, new OutcomeReceiver<Void, ClearCredentialStateException>() {
        @Override public void onResult(Void x) { said[2] = "cleared"; all.countDown(); }
        @Override public void onError(ClearCredentialStateException e) { said[2] = e.getType(); all.countDown(); }
      });
      all.await(5, TimeUnit.SECONDS);
      return Arrays.toString(said);
    });
    fact("http.offline", () -> {
      HttpEngine engine = new HttpEngine.Builder(context).setEnableQuic(true).setUserAgent("me/1").build();
      ExecutorService on = Executors.newSingleThreadExecutor();
      BlockingQueue<String> said = new LinkedBlockingQueue<>();
      UrlRequest r = engine.newUrlRequestBuilder("https://a.example/", on, new Said(said)).setPriority(UrlRequest.REQUEST_PRIORITY_LOW).addHeader("X-A", "b").build();
      String before = r.isDone() + " " + r.getHttpMethod() + " " + r.getPriority() + " " + r.getHeaders().getAsMap() + " ";
      r.start();
      String out = before + said.poll(5, TimeUnit.SECONDS) + " " + r.isDone();
      engine.shutdown();
      on.shutdown();
      return out;
    });
    fact("ops.note", () -> {
      AppOpsManager m = context.getSystemService(AppOpsManager.class);
      return m.noteOp(AppOpsManager.OPSTR_COARSE_LOCATION, uid, me) + " " + m.noteOpNoThrow(AppOpsManager.OPSTR_CAMERA, uid, me) + " " + m.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, uid, me) + " "
          + m.noteProxyOpNoThrow(AppOpsManager.OPSTR_CAMERA, me) + " " + m.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_CAMERA, uid, me) + " " + m.isOpActive(AppOpsManager.OPSTR_CAMERA, uid, me);
    });
    fact("permission.levels", () -> {
      StringBuilder out = new StringBuilder();
      for (String n : new String[]{"VIBRATE", "CAMERA", "INTERNET", "MANAGE_EXTERNAL_STORAGE", "ACCESS_LOCAL_NETWORK"}) {
        android.content.pm.PermissionInfo i = pm.getPermissionInfo("android.permission." + n, 0);
        out.append(i.getProtection()).append(i.group == null ? "" : "g").append(' ');
      }
      return out;
    });
    fact("permission.unknown", () -> pm.getPermissionInfo("android.permission.NO_SUCH", 0));
    fact("permission.checks", () -> pm.checkPermission("android.permission.INTERNET", me) + " " + pm.checkPermission("android.permission.CAMERA", me) + " " + context.checkSelfPermission("android.permission.VIBRATE") + " " + context.shouldShowRequestPermissionRationale("android.permission.CAMERA"));
    fact("contacts.denied", () -> context.getContentResolver().query(android.provider.ContactsContract.Contacts.CONTENT_URI, null, null, null, null));
    fact("pm.icon", () -> pm.getDefaultActivityIcon() != null);
    fact("pm.sessions", () -> pm.getPackageInstaller().getAllSessions().size() + " " + pm.getPackageInstaller().getMySessions().size());
    fact("pending", () -> {
      Intent i = new Intent("a.b").setPackage(me);
      PendingIntent a = PendingIntent.getBroadcast(context, 1, i, PendingIntent.FLAG_IMMUTABLE), b = PendingIntent.getBroadcast(context, 1, i, PendingIntent.FLAG_IMMUTABLE);
      PendingIntent c = PendingIntent.getActivity(context, 1, new Intent(context, Main.class), PendingIntent.FLAG_IMMUTABLE);
      Parcel p = Parcel.obtain();
      PendingIntent.writePendingIntentOrNullToParcel(a, p);
      PendingIntent.writePendingIntentOrNullToParcel(null, p);
      p.setDataPosition(0);
      return a.equals(b) + " " + a.isBroadcast() + a.isActivity() + c.isActivity() + c.isService() + a.isImmutable() + " " + a.getCreatorPackage().equals(me) + " " + a.equals(PendingIntent.readPendingIntentOrNullFromParcel(p)) + PendingIntent.readPendingIntentOrNullFromParcel(p) + " " + (a.hashCode() == b.hashCode());
    });
    fact("pending.finished", () -> {
      PendingIntent.getBroadcast(context, 2, new Intent("a.c").setPackage(me), PendingIntent.FLAG_IMMUTABLE).getIntentSender().sendIntent(context, 5, null, (s, i, code, data, extras) -> fact("pending.told", () -> (s != null) + i.getAction() + code + data), null);
      return "sent";
    });
    fact("options", () -> {
      BroadcastOptions b = BroadcastOptions.makeBasic();
      ActivityOptions a = ActivityOptions.makeCustomAnimation(context, 0, 0);
      if (Build.VERSION.SDK_INT >= 34) b.setShareIdentityEnabled(true).setDeferralPolicy(BroadcastOptions.DEFERRAL_POLICY_UNTIL_ACTIVE);
      return b.isShareIdentityEnabled() + " " + b.getDeferralPolicy() + " " + BroadcastOptions.fromBundle(b.toBundle()).isShareIdentityEnabled() + " " + a.getLaunchDisplayId() + a.getLaunchBounds();
    });
    fact("widgets", () -> {
      AppWidgetManager m = AppWidgetManager.getInstance(context);
      return m.getInstalledProviders().size() + " " + m.getAppWidgetIds(new ComponentName(context, Main.class)).length + " " + m.getAppWidgetInfo(7) + " " + m.getAppWidgetOptions(7).isEmpty();
    });
    fact("night.times", () -> {
      UiModeManager m = context.getSystemService(UiModeManager.class);
      return m.getCustomNightModeStart() + " " + m.getCustomNightModeEnd() + " " + m.getContrast();
    });
    fact("wallpaper", () -> {
      WallpaperColors c = WallpaperColors.fromDrawable(new ColorDrawable(0xff336699));
      return Integer.toHexString(c.getPrimaryColor().toArgb()) + " " + c.getSecondaryColor() + " " + new WallpaperColors(android.graphics.Color.valueOf(0xff112233), null, null).getColorHints();
    });
    fact("role", () -> {
      RoleManager m = context.getSystemService(RoleManager.class);
      Intent i = m.createRequestRoleIntent(RoleManager.ROLE_BROWSER);
      return i.getAction() + " " + i.getStringExtra("android.intent.extra.ROLE_NAME") + " " + m.isRoleHeld(RoleManager.ROLE_BROWSER);
    });
    fact("links", () -> {
      SpannableString s = new SpannableString("see #one and http://a.example/b or #two");
      boolean a = Linkify.addLinks(s, Pattern.compile("#(\\w+)"), "x://tag/", (text, from, to) -> to - from > 3, (match, url) -> match.group(1));
      List<String> urls = new ArrayList<>();
      for (URLSpan u : s.getSpans(0, s.length(), URLSpan.class)) urls.add(u.getURL());
      SpannableString t = new SpannableString("go HTTP://A.example now");
      boolean b = Linkify.addLinks(t, Pattern.compile("(?i)https?://\\S+"), "http://", new String[]{"https://"}, null, null);
      return a + " " + urls + " " + b + " " + t.getSpans(0, t.length(), URLSpan.class)[0].getURL();
    });
    fact("links.view", () -> {
      TextView v = new TextView(context);
      v.setText("one @two");
      Linkify.addLinks(v, Pattern.compile("@\\w+"), "user:");
      return ((android.text.Spanned) v.getText()).getSpans(0, 8, URLSpan.class)[0].getURL() + " " + v.getMovementMethod().getClass().getSimpleName();
    });
    fact("thumbnails", () -> String.valueOf(MediaStore.Images.Thumbnails.getThumbnail(context.getContentResolver(), 5, MediaStore.Images.Thumbnails.MINI_KIND, null)));
    fact("locales.script", () -> LocaleList.matchesLanguageAndScript(Locale.forLanguageTag("zh-Hant-TW"), Locale.forLanguageTag("zh-HK")) + " " + LocaleList.matchesLanguageAndScript(Locale.forLanguageTag("zh-CN"), Locale.forLanguageTag("zh-TW")) + " " + LocaleList.matchesLanguageAndScript(Locale.US, Locale.UK));
    fact("thumbnail.sizes", () -> MediaStore.Images.Thumbnails.getKindSize(MediaStore.Images.Thumbnails.MICRO_KIND) + " " + MediaStore.Images.Thumbnails.EXTERNAL_CONTENT_URI + " " + MediaStore.Video.Thumbnails.getContentUri("internal"));
    fact("pdf.printed", () -> {
      PrintAttributes a = new PrintAttributes.Builder().setMediaSize(PrintAttributes.MediaSize.ISO_A4).setMinMargins(new PrintAttributes.Margins(500, 500, 500, 500)).setResolution(new PrintAttributes.Resolution("r", "r", 300, 300)).build();
      android.print.pdf.PrintedPdfDocument d = new android.print.pdf.PrintedPdfDocument(context, a);
      android.graphics.pdf.PdfDocument.Page page = d.startPage(0);
      String out = d.getPageWidth() + "x" + d.getPageHeight() + " " + d.getPageContentRect() + " " + page.getInfo().getPageNumber() + " " + page.getCanvas().getWidth();
      android.graphics.Paint red = new android.graphics.Paint();
      red.setColor(0xffcc2200);
      page.getCanvas().drawRect(0, 0, 100, 50, red);
      page.getCanvas().drawText("A page", 20, 100, red);
      d.finishPage(page);
      java.io.File to = new java.io.File(context.getCacheDir(), "page.pdf");
      try (java.io.FileOutputStream o = new java.io.FileOutputStream(to)) { d.writeTo(o); }
      d.close();
      byte[] file = java.nio.file.Files.readAllBytes(to.toPath());
      String text = new String(file, "ISO-8859-1");
      int table = Integer.parseInt(text.substring(text.lastIndexOf("startxref") + 9, text.lastIndexOf("%%EOF")).trim());
      return out + " " + d.getPages().size() + " " + text.substring(0, 5) + " " + text.startsWith("xref", table);
    });
    fact("exit.info", () -> context.getSystemService(ActivityManager.class).getHistoricalProcessExitReasons(me, 0, 1));
    fact("movie", () -> android.graphics.Movie.decodeByteArray(new byte[]{1, 2}, 0, 2));
    fact("movie.frames", () -> {
      byte[] gif = android.util.Base64.decode("R0lGODlhAgABAPAAAP8AAAAA/yH5BAAUAAAALAAAAAACAAEAAAICBAoAIfkEAB4AAAAsAAAAAAIAAQAAAgJMCgA7", 0);
      android.graphics.Movie m = android.graphics.Movie.decodeByteArray(gif, 0, gif.length);
      android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(2, 1, android.graphics.Bitmap.Config.ARGB_8888);
      String out = m.width() + "x" + m.height() + " " + m.duration() + " " + m.setTime(100) + " " + m.setTime(250) + " " + m.setTime(260);
      m.draw(new android.graphics.Canvas(b), 0, 0);
      return out + " " + Integer.toHexString(b.getPixel(0, 0));
    });
    fact("clip.filter", () -> {
      ClipDescription d = new ClipDescription("l", new String[]{"text/plain", "image/png"});
      return Arrays.toString(d.filterMimeTypes("text/*")) + Arrays.toString(d.filterMimeTypes("video/*")) + " " + d.getExtras() + " " + ClipDescription.compareMimeTypes("image/png", "*/*");
    });
    fact("uri.rare", () -> Uri.parse("http://a%20b:80/c").getEncodedAuthority() + " " + Uri.parse("a:b").compareTo(Uri.parse("a:c")) + " " + ContentUris.appendId(Uri.parse("content://a/b").buildUpon(), 7).build());
    fact("filter.type", () -> { IntentFilter f = new IntentFilter("a"); f.addDataType("image/*"); return f.hasDataType("image/png") + " " + f.hasDataType("text/plain"); });
  }

  /** A callback that tells its last word. */
  static final class Said implements UrlRequest.Callback {
    private final BlockingQueue<String> said;
    final StringBuilder text = new StringBuilder();
    Said(BlockingQueue<String> said) { this.said = said; }
    @Override public void onRedirectReceived(UrlRequest r, UrlResponseInfo i, String to) { text.append("redirect ").append(i.getHttpStatusCode()).append(' '); r.followRedirect(); }
    @Override public void onResponseStarted(UrlRequest r, UrlResponseInfo i) { text.append(i.getHttpStatusCode()).append(' '); r.read(ByteBuffer.allocateDirect(64)); }
    @Override public void onReadCompleted(UrlRequest r, UrlResponseInfo i, ByteBuffer b) {
      b.flip();
      while (b.hasRemaining()) text.append((char) b.get());
      b.clear();
      r.read(b);
    }
    @Override public void onSucceeded(UrlRequest r, UrlResponseInfo i) { said.add(text + " done " + i.getUrlChain().size() + " " + i.getHeaders().getAsMap().get("x-answer")); }
    @Override public void onFailed(UrlRequest r, UrlResponseInfo i, HttpException e) { said.add(text + "failed " + (e instanceof NetworkException ? ((NetworkException) e).getErrorCode() : e.getCause())); }
    @Override public void onCanceled(UrlRequest r, UrlResponseInfo i) { said.add(text + "canceled"); }
  }
}
