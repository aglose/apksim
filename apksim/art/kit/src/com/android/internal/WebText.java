package com.android.internal;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.net.Uri;
import android.text.Html;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.method.LinkMovementMethod;
import android.text.style.BulletSpan;
import android.text.style.ClickableSpan;
import android.text.style.URLSpan;
import android.util.Base64;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** What a WebView shows of a page the app itself brings: its text, headings, lists, links and pictures, without styles. */
public final class WebText {
  private static final String ASSET = "file:///android_asset/", RES = "file:///android_res/";
  private WebText() {}

  /** The page is its markup. One a script builds, or that only frames or a canvas fill, is not. */
  public static boolean shows(String html) { return !Pattern.compile("<(script|canvas|iframe|frame|video|form|svg|object|embed)\\b", Pattern.CASE_INSENSITIVE).matcher(html).find(); }

  /** The text of a page in the app's files or assets. Null for any other page. */
  public static String read(Context context, String url) {
    String path = url.replaceAll("[?#].*", "");
    if (!path.startsWith("file:///") || !path.matches("(?i).*\\.(html?|xhtml|txt)")) return null;
    try (InputStream in = open(context, path)) {
      if (in == null) return null;
      String text = new String(all(in), StandardCharsets.UTF_8);
      return path.toLowerCase().endsWith(".txt") ? plain(text) : text;
    } catch (IOException e) { return null; }
  }
  /** The page in what an app gives to loadData. */
  public static String data(String data, String mime, String encoding) {
    if (data == null) return "";
    String type = mime == null ? "text/html" : mime.replaceAll(";.*", "").trim();
    if (!type.startsWith("text/")) return null;
    if ("base64".equals(encoding)) data = new String(Base64.decode(data, Base64.DEFAULT), StandardCharsets.UTF_8);
    return type.equals("text/html") ? data : plain(data);
  }
  public static String plain(String text) { return "<p>" + Html.escapeHtml(text).replace("\n", "<br>") + "</p>"; }
  private static InputStream open(Context context, String url) throws IOException {
    if (url.startsWith(ASSET)) return context.getAssets().open(Uri.decode(url.substring(ASSET.length())));
    if (url.startsWith(RES)) return null;
    File f = new File(Uri.decode(url.substring("file://".length())));
    return f.isFile() ? new FileInputStream(f) : null;
  }
  private static byte[] all(InputStream in) throws IOException {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    byte[] b = new byte[8192];
    for (int n; (n = in.read(b)) > 0;) out.write(b, 0, n);
    return out.toByteArray();
  }

  public static String title(String html) {
    Matcher m = Pattern.compile("<title[^>]*>(.*?)</title>", Pattern.CASE_INSENSITIVE | Pattern.DOTALL).matcher(html);
    return m.find() ? Html.fromHtml(m.group(1)).toString().trim() : null;
  }

  public static View show(WebView web, String html, String base, int background) {
    Context c = web.getContext();
    float dp = c.getResources().getDisplayMetrics().density;
    int width = web.getWidth() > 0 ? web.getWidth() : c.getResources().getDisplayMetrics().widthPixels, margin = Math.round(8 * dp);
    String body = html.replaceAll("(?s)<!--.*?-->", "").replaceAll("(?is)<(style|title|head)\\b.*?</\\1>", "").replaceAll("(?is)<hr\\b[^>]*>", "<p>\u2500\u2500\u2500\u2500</p>");
    Spanned read = Html.fromHtml(body, Html.FROM_HTML_SEPARATOR_LINE_BREAK_LIST_ITEM | Html.FROM_HTML_SEPARATOR_LINE_BREAK_LIST, src -> picture(c, resolve(base, src), dp, width - 2 * margin), null);
    SpannableStringBuilder text = new SpannableStringBuilder(read);
    for (URLSpan s : text.getSpans(0, text.length(), URLSpan.class)) {
      int from = text.getSpanStart(s), to = text.getSpanEnd(s);
      String url = resolve(base, s.getURL());
      text.removeSpan(s);
      text.setSpan(new ClickableSpan() { @Override public void onClick(View v) { follow(web, url); } }, from, to, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
    }
    for (BulletSpan s : text.getSpans(0, text.length(), BulletSpan.class)) {
      int from = text.getSpanStart(s), to = text.getSpanEnd(s), how = text.getSpanFlags(s);
      text.removeSpan(s);
      text.setSpan(new BulletSpan(Math.round(12 * dp)), from, to, how);
    }
    int end = text.length();
    while (end > 0 && text.charAt(end - 1) == '\n') end--;
    text.delete(end, text.length());
    TextView view = new TextView(c);
    boolean dark = background >>> 24 > 127 && (background >> 16 & 255) * 3 + (background >> 8 & 255) * 6 + (background & 255) < 1100;
    view.setTextColor(dark ? 0xffffffff : 0xff000000);
    view.setLinkTextColor(dark ? 0xff9e9eff : 0xff0000ee);
    view.setTextSize(16);
    view.setPadding(margin, margin, margin, margin);
    view.setText(text);
    view.setMovementMethod(LinkMovementMethod.getInstance());
    ScrollView scroll = new ScrollView(c);
    scroll.addView(view, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
    return scroll;
  }
  private static Drawable picture(Context c, String url, float dp, int most) {
    byte[] bytes = null;
    try {
      if (url.startsWith("data:") && url.contains(";base64,")) bytes = Base64.decode(url.substring(url.indexOf(";base64,") + 8), Base64.DEFAULT);
      else if (url.startsWith("file:///")) try (InputStream in = open(c, url)) { if (in != null) bytes = all(in); }
    } catch (IOException | IllegalArgumentException e) { bytes = null; } // a picture that is not there, as in any browser
    Bitmap b = bytes == null ? null : BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
    if (b == null) return null;
    float by = Math.min(dp, (float) most / b.getWidth());
    Drawable d = new BitmapDrawable(c.getResources(), b);
    d.setBounds(0, 0, Math.round(b.getWidth() * by), Math.round(b.getHeight() * by));
    return d;
  }
  private static String resolve(String base, String url) {
    if (url == null) return "";
    try { return base == null || base.isEmpty() || base.startsWith("about:") || url.contains(":") ? url : URI.create(base).resolve(url).toString().replaceFirst("^file:/(?!/)", "file:///"); }
    catch (IllegalArgumentException e) { return url; }
  }
  /** A tapped link asks the app first. */
  private static void follow(WebView web, String url) {
    WebViewClient client = web.getWebViewClient();
    Uri to = Uri.parse(url);
    WebResourceRequest request = new WebResourceRequest() {
      @Override public Uri getUrl() { return to; }
      @Override public boolean isForMainFrame() { return true; }
      @Override public boolean isRedirect() { return false; }
      @Override public boolean hasGesture() { return true; }
      @Override public String getMethod() { return "GET"; }
      @Override public Map<String, String> getRequestHeaders() { return Collections.emptyMap(); }
    };
    if (client == null || !client.shouldOverrideUrlLoading(web, request)) web.loadUrl(url);
  }
}
