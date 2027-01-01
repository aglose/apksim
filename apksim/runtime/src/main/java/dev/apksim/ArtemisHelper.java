package dev.apksim;

import android.content.ComponentName;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Point;
import android.graphics.Rect;
import android.view.Display;
import android.view.WindowManager;
import dev.apksim.serve.Http;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.StringReader;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Base64;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;
import org.xmlpull.v1.XmlPullParser;

/** The ARTEMIS accessibility helper's HTTP v2 interface, only on an adb forward. No service APK code runs. */
final class ArtemisHelper {
  static final String PACKAGE = "com.artemis.helper";
  static volatile boolean reserved;
  private static volatile Session session;

  private record Session(Packages.Installed helper, byte[] token) {}

  private ArtemisHelper() {}

  static void installed() {
    reserved = true;
  }

  static synchronized void removed(Packages.Installed helper) {
    if (session != null && session.helper == helper) session = null;
  }

  static boolean receiver(Intent in) {
    return (PACKAGE + ".SET_TOKEN").equals(in.getAction())
        && new ComponentName(PACKAGE, PACKAGE + ".TokenReceiver").equals(in.getComponent());
  }

  static synchronized boolean setToken(String token) {
    Packages.Installed helper = Packages.get(PACKAGE);
    if (helper == null || token == null || !token.matches("[0-9a-fA-F]{1,256}")) return false;
    session = new Session(helper, token.getBytes(StandardCharsets.US_ASCII));
    return true;
  }

  /** A request owns one stream. Never put a request body, URI or token into an error or log. */
  static void serve(AdbServer.Stream s) {
    try {
      Packages.Installed helper = Packages.get(PACKAGE);
      if (helper == null || !AdbServer.frameworkStarted()) return;
      Http.Request r = Http.read(s.in, s.deadline);
      if (r == null) return;
      boolean get = r.method().equals("GET");
      String path = r.path();
      boolean action = path.equals("/action") && r.method().equals("POST");
      byte[] body = null;
      if (action) {
        long size = r.contentLength();
        if (size <= 0 || size > 1_048_576 || r.headers().containsKey("transfer-encoding")) {
          fail(s, size > 1_048_576 ? 413 : 400);
          return;
        }
        body = s.in.readNBytes((int) size);
        if (body.length != size) return;
      }
      // Check after the last read too: the client may have stalled through a reinstall or token change.
      if (s.isClosed() || System.nanoTime() - s.deadline >= 0 || helper != Packages.get(PACKAGE)) return;
      Session current = session;
      boolean set = current != null && current.helper == helper;
      String token = r.headers().getOrDefault("x-artemis-token", r.query().get("token"));
      boolean auth = set && token != null && MessageDigest.isEqual(current.token, token.getBytes(StandardCharsets.UTF_8));
      if (get && path.equals("/ping")) {
        json(s, new JSONObject().put("success", true).put("service", "ArtemisAccessibilityService")
            .put("version_code", helper.versionCode()).put("version_name", helper.versionName())
            .put("port", 18888).put("protocol_version", 2).put("auth_required", true)
            .put("token_set", set).put("authenticated", auth));
      } else if (!auth) {
        fail(s, 401);
      } else if (action) {
        JSONObject request = new JSONObject(new String(body, StandardCharsets.UTF_8));
        boolean ok = dispatch(request, s, current);
        JSONObject result = new JSONObject().put("success", ok);
        if (!ok) result.put("error", "action unavailable");
        json(s, result);
      } else if (get && (path.equals("/dump_xml") || path.equals("/hierarchy.xml")
          || path.equals("/dump") && "xml".equals(r.query().get("format")))) {
        AdbShell.awaitTree();
        String xml = AdbShell.onMain(() -> UiDump.xml(false, false));
        if (xml == null) fail(s, 503);
        else Http.respond(s.out, 200, "application/xml; charset=utf-8", xml.getBytes(StandardCharsets.UTF_8));
      } else if (get && (path.equals("/snapshot") || path.equals("/dump"))) {
        boolean image = path.equals("/snapshot");
        String fields = r.query().getOrDefault("fields", image ? "xml" : "xml,elements");
        json(s, capture(image, List.of(fields.split(",")).contains("elements")));
      } else {
        fail(s, 404);
      }
    } catch (IOException ignored) {
      // The adb client disconnected or exceeded the stream deadline.
    } catch (Exception e) {
      try {
        fail(s, e instanceof IllegalArgumentException || e instanceof org.json.JSONException ? 400 : 503);
      } catch (IOException ignored) {
        // Gone.
      }
    } finally {
      s.close();
    }
  }

  private static void json(AdbServer.Stream s, JSONObject data) throws IOException {
    Http.respond(s.out, 200, "application/json", data.toString().getBytes(StandardCharsets.UTF_8));
  }

  private static void fail(AdbServer.Stream s, int status) throws IOException {
    Http.respond(s.out, status, "application/json",
        "{\"success\":false,\"error\":\"request refused\"}".getBytes(StandardCharsets.UTF_8));
  }

  private record Screen(int w, int h, int rotation, String xml, Bitmap frame) {}

  private static JSONObject capture(boolean image, boolean elements) throws Exception {
    AdbShell.awaitTree();
    // One main-loop turn for both observations. Encode the private bitmap on the forward thread.
    Screen screen = AdbShell.onMain(() -> {
      Display display = AdbShell.app().getSystemService(WindowManager.class).getDefaultDisplay();
      Point size = new Point();
      display.getRealSize(size);
      return new Screen(size.x, size.y, display.getRotation(), UiDump.xml(false, false),
          image && Host.hiddenBy() == null ? Host.runningScreen() : null);
    });
    Bitmap frame = screen.frame;
    try {
      JSONObject result = new JSONObject().put("success", screen.xml != null)
          .put("width", frame == null ? screen.w : frame.getWidth()).put("height", frame == null ? screen.h : frame.getHeight())
          .put("rotation", screen.rotation).put("xml", screen.xml == null ? "" : screen.xml);
      if (elements && screen.xml != null) result.put("elements", elements(screen.xml));
      if (image) {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        boolean ok = frame != null && frame.compress(Bitmap.CompressFormat.JPEG, 85, bytes);
        result.put("has_screenshot", ok);
        if (ok) result.put("screenshot_base64", Base64.getEncoder().encodeToString(bytes.toByteArray()));
      }
      return result;
    } finally {
      if (frame != null) frame.recycle();
    }
  }

  /** Derive optional flat records from this capture's XML, never a second walk of the live screen. */
  private static JSONArray elements(String xml) throws Exception {
    XmlPullParser parser = android.util.Xml.newPullParser();
    parser.setInput(new StringReader(xml));
    JSONArray out = new JSONArray();
    while (parser.next() != XmlPullParser.END_DOCUMENT) {
      if (parser.getEventType() != XmlPullParser.START_TAG || !parser.getName().equals("node")) continue;
      JSONObject element = new JSONObject();
      for (int i = 0; i < parser.getAttributeCount(); i++) {
        String k = parser.getAttributeName(i), v = parser.getAttributeValue(i);
        switch (k) {
          case "clickable", "long-clickable", "focused", "focusable", "enabled", "scrollable",
              "checked", "checkable", "password", "selected" -> element.put(k, Boolean.parseBoolean(v));
          case "bounds" -> {
            element.put(k, v);
            Rect b = Rect.unflattenFromString(v.replaceAll("[^0-9-]+", " ").trim());
            if (b != null) element.put("parsed_bounds", new JSONObject().put("left", b.left).put("top", b.top)
                .put("right", b.right).put("bottom", b.bottom));
          }
          default -> element.put(k, v);
        }
      }
      out.put(element.put("visible-to-user", true));
    }
    return out;
  }

  private static String coordinate(JSONObject request, String key) throws Exception {
    double v = request.getDouble(key);
    if (!(v >= 0 && v <= Integer.MAX_VALUE)) throw new IllegalArgumentException();
    return Double.toString(v);
  }

  /** Like a control edit, wait behind earlier input. Keep the payload out of command arguments and logs. */
  static final class Edit extends Control.Pending {
    private final AdbServer.Stream stream;
    private final Session owner;
    private final String text;  // null for clear
    private final boolean append;

    private Edit(AdbServer.Stream stream, Session owner, String text, boolean append) {
      super(new String[] {"helper-edit"});
      this.stream = stream;
      this.owner = owner;
      this.text = text;
      this.append = append;
    }

    boolean apply() {
      // The client may have disconnected or reinstalled the helper while the input drained.
      if (stream.isClosed() || System.nanoTime() - stream.deadline >= 0 || owner != session
          || owner.helper != Packages.get(PACKAGE)) return false;
      if (text == null) return Host.clearEditor(null) != null;
      Nodes.Node n = Host.focusedEditor(null);
      if (n == null || append && n.info.isPassword()) return false;  // never write masking characters back
      if (n.info.isPassword()) FlightRecorder.leftOutValue(text);  // Compose exposes only bullets to the recorder
      return n.setText((append && !n.info.isShowingHintText() ? n.text() : "") + text);
    }
  }

  private static boolean dispatch(JSONObject request, AdbServer.Stream stream, Session owner) throws Exception {
    String cmd = request.getString("cmd");
    return switch (cmd) {
      case "tap", "double_tap", "long_press", "swipe" -> {
        boolean swipe = cmd.equals("swipe");
        String x = coordinate(request, swipe ? "x1" : "x"), y = coordinate(request, swipe ? "y1" : "y");
        if (swipe || cmd.equals("long_press")) {
          int ms = Math.clamp(request.optInt("duration", swipe ? 300 : 1000), swipe ? 50 : 500, 5000);
          String x2 = swipe ? coordinate(request, "x2") : x, y2 = swipe ? coordinate(request, "y2") : y;
          yield "ok".equals(AdbShell.delivered(AdbShell.control("swipe", x, y, x2, y2, Integer.toString(ms)), ms));
        }
        boolean ok = "ok".equals(AdbShell.delivered(AdbShell.control("tap", x, y), 0));
        if (ok && cmd.equals("double_tap")) {
          Thread.sleep(80);
          ok = "ok".equals(AdbShell.delivered(AdbShell.control("tap", x, y), 0));
        }
        yield ok;
      }
      case "type", "clear" -> "ok".equals(AdbShell.control(new Edit(stream, owner,
          cmd.equals("clear") ? null : request.getString("text"), request.optBoolean("append", false))));
      case "clipboard" -> "ok".equals(AdbShell.control("clipboard", "set", request.getString("text")));
      case "global" -> switch (request.getString("action")) {
        case "back" -> "ok".equals(AdbShell.delivered(AdbShell.control("back"), 0));
        case "home" -> "ok".equals(AdbShell.control("home"));
        default -> false;  // no phone recents, notification shade or quick settings UI
      };
      default -> false;
    };
  }
}
