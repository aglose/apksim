// WebKitGTK WebProcess extension for apksim Linux WebView.
// 1. Hosts the persistent "apksim" isolated WebKitScriptWorld (g_watch_world), injects PageScripts.WATCH
//    into every frame (main + same/cross-origin iframes) via window-object-cleared, and bridges
//    window.webkit.messageHandlers.apksim.postMessage() back to the UI process via WebKitUserMessage("page").
// 2. Rewrites subresource file:// requests to apksim-file:// so every local asset, resource, or file
//    goes through apksim's PageFiles handler while preserving file:// as location.href for main-frame loads.
// 3. Tags outgoing HTTP/HTTPS requests with X-Apksim-View when shouldInterceptRequest is active (nativeMark).
//    Reads <rules_dir>/mark-<page_id> so even a freshly swapped WebProcess has the mark on its very first request.
// 4. Evaluates JavaScript without forcing user activation via WebKitUserMessage("eval"), and classifies
//    main-frame vs subframe navigations via WebKitUserMessage("is-subframe").
// 5. Has a script that sets document.cookie wait until the network process has the cookie (COOKIE_SET).

#include <webkit2/webkit-web-extension.h>
#include <libsoup/soup.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static char *g_rules_dir = NULL;
static char *g_watch_script = NULL;
static WebKitScriptWorld *g_watch_world = NULL;
static GHashTable *g_pages = NULL;  // uint64_t* page_id -> WebKitWebPage* (weak)

typedef struct PageState {
  char *mark;
} PageState;

static void free_page_state(gpointer data) {
  PageState *st = (PageState *)data;
  if (!st) return;
  g_free(st->mark);
  g_free(st);
}

static PageState *page_state(WebKitWebPage *page) {
  PageState *st = g_object_get_data(G_OBJECT(page), "apksim-state");
  if (!st) {
    st = g_new0(PageState, 1);
    g_object_set_data_full(G_OBJECT(page), "apksim-state", st, free_page_state);
  }
  return st;
}

static void on_page_weak_gone(gpointer data, GObject *where_the_object_was) {
  (void)where_the_object_was;
  guint64 *pid = (guint64 *)data;
  if (g_pages) g_hash_table_remove(g_pages, pid);
  g_free(pid);
}

static void js_apksim_post(const char *msg, gpointer user_data) {
  guint64 *pid = (guint64 *)user_data;
  if (!g_pages || !pid || !msg) return;
  WebKitWebPage *page = g_hash_table_lookup(g_pages, pid);
  if (!page) return;
  WebKitUserMessage *um = webkit_user_message_new("page", g_variant_new_string(msg));
  webkit_web_page_send_message_to_view(page, um, NULL, NULL, NULL);
}

static void on_watch_world_cleared(WebKitScriptWorld *world, WebKitWebPage *page,
                                   WebKitFrame *frame, gpointer user_data) {
  (void)user_data;
  JSCContext *ctx = webkit_frame_get_js_context_for_script_world(frame, world);
  if (!ctx) return;

  guint64 *pid = g_new(guint64, 1);
  *pid = webkit_web_page_get_id(page);
  JSCValue *fn = jsc_value_new_function(ctx, "__apksimPost", G_CALLBACK(js_apksim_post),
                                        pid, g_free, G_TYPE_NONE, 1, G_TYPE_STRING);
  jsc_context_set_value(ctx, "__apksimPost", fn);
  g_object_unref(fn);

  static const char *BRIDGE_SETUP =
      "window.webkit = { messageHandlers: { apksim: { postMessage: function(m) { __apksimPost(String(m)); } } } };";
  JSCValue *r0 = jsc_context_evaluate(ctx, BRIDGE_SETUP, -1);
  if (r0) g_object_unref(r0);

  if (g_watch_script && g_watch_script[0]) {
    JSCValue *r1 = jsc_context_evaluate(ctx, g_watch_script, -1);
    if (r1) g_object_unref(r1);
    if (jsc_context_get_exception(ctx)) jsc_context_clear_exception(ctx);
  }
  g_object_unref(ctx);
}

// WebKit sends a script's cookie to the network process from a queue's thread and waits for nothing, so what the page
// tells the app next (a call, a dialog, an evaluation's value) could overtake it, and CookieManager did not have it yet
// (issue 1677). The setter waits here, as Chromium's does: a synchronous question on the same connection is answered
// after the cookie is in. The size of a new Blob is one; document.cookie and navigator.cookieEnabled are answered in the
// page's own process. Not at each call of the app instead: WebKit goes through all Blobs not yet collected whenever a
// dialog opens, so those calls would get slower and slower. A Proxy, so that the setter still reads as native code.
static const char *COOKIE_SET =
    "(function() {"
    "  var of = Object.getOwnPropertyDescriptor, apply = Reflect.apply, B = Blob;"
    "  var d = of(Document.prototype, 'cookie'), size = of(B.prototype, 'size').get;"
    "  d.set = new Proxy(d.set, { apply: function(set, self, args) {"
    "    apply(set, self, args);"
    "    try { apply(size, new B(), []); } catch (e) {}"  // a document whose frame has gone
    "  } });"
    "  Object.defineProperty(Document.prototype, 'cookie', d);"
    "})()";

static void on_page_world_cleared(WebKitScriptWorld *world, WebKitWebPage *page,
                                  WebKitFrame *frame, gpointer user_data) {
  (void)page;
  (void)user_data;
  JSCContext *ctx = webkit_frame_get_js_context_for_script_world(frame, world);
  if (!ctx) return;
  JSCValue *r = jsc_context_evaluate(ctx, COOKIE_SET, -1);
  if (r) g_object_unref(r);
  if (jsc_context_get_exception(ctx)) jsc_context_clear_exception(ctx);
  g_object_unref(ctx);
}

static char *read_small_file(const char *path, gboolean remove_after) {
  char *contents = NULL;
  gsize len = 0;
  if (!g_file_get_contents(path, &contents, &len, NULL)) return NULL;
  if (remove_after) unlink(path);
  while (len > 0 && (contents[len - 1] == '\n' || contents[len - 1] == '\r')) contents[--len] = '\0';
  return contents;
}

static const char *get_page_mark(WebKitWebPage *page, PageState *st) {
  if (!st->mark && g_rules_dir) {
    char *path = g_strdup_printf("%s/mark-%" G_GUINT64_FORMAT, g_rules_dir, webkit_web_page_get_id(page));
    st->mark = read_small_file(path, FALSE);
    g_free(path);
  }
  return st->mark;
}

static gboolean consume_main_file_match(WebKitWebPage *page, const char *uri) {
  if (!g_rules_dir || !uri) return FALSE;
  char *path = g_strdup_printf("%s/file-%" G_GUINT64_FORMAT, g_rules_dir, webkit_web_page_get_id(page));
  char *expected = read_small_file(path, FALSE);
  gboolean match = (expected && g_strcmp0(expected, uri) == 0);
  if (match) unlink(path);
  g_free(expected);
  g_free(path);
  return match;
}

static gboolean is_underscore_https(const char *uri) {
  if (g_ascii_strncasecmp(uri, "https://", 8) != 0) return FALSE;
  const char *p = uri + 8;
  while (*p && *p != '/' && *p != ':') {
    if (*p == '_') return TRUE;
    p++;
  }
  return FALSE;
}

static gboolean on_send_request(WebKitWebPage *page, WebKitURIRequest *request,
                                WebKitURIResponse *redirected_response, gpointer user_data) {
  (void)user_data;
  const char *uri = webkit_uri_request_get_uri(request);
  if (!uri) return FALSE;
  PageState *st = page_state(page);

  if (g_ascii_strncasecmp(uri, "file://", 7) == 0) {
    if (consume_main_file_match(page, uri)) return FALSE;
    char *rewritten = g_strconcat("apksim-file://", uri + 7, NULL);
    webkit_uri_request_set_uri(request, rewritten);
    g_free(rewritten);
    return FALSE;
  }

  SoupMessageHeaders *hdrs = webkit_uri_request_get_http_headers(request);
  if (hdrs) {
    const char *dest = soup_message_headers_get_one(hdrs, "Sec-Fetch-Dest");
    if (redirected_response != NULL || (dest && g_ascii_strcasecmp(dest, "document") != 0)) {
      soup_message_headers_remove(hdrs, "X-Apksim-Post");
    }
  }

  const char *mark = get_page_mark(page, st);
  if (mark && mark[0] && (g_ascii_strncasecmp(uri, "http://", 7) == 0 || g_ascii_strncasecmp(uri, "https://", 8) == 0)) {
    const char *host = strstr(uri, "://");
    if (host && host[3] != '[' && !is_underscore_https(uri)) {
      if (hdrs) {
        const char *dest = soup_message_headers_get_one(hdrs, "Sec-Fetch-Dest");
        gboolean is_main = dest && g_ascii_strcasecmp(dest, "document") == 0;
        if (!dest) {
          const char *page_uri = webkit_web_page_get_uri(page);
          is_main = !page_uri || !page_uri[0] || g_strcmp0(uri, page_uri) == 0;
        }
        char *val = g_strdup_printf("%s.%d", mark, is_main ? 1 : 0);
        soup_message_headers_replace(hdrs, "X-Apksim-View", val);
        g_free(val);
      }
    }
  }
  return FALSE;
}

static const char *SUBFRAME_CHECK_JS =
    "(function(u, isForm) {"
    "  function strip(s) { var i = s.indexOf('#'); return i < 0 ? s : s.slice(0, i); }"
    "  var uBase = strip(u), hasHash = u.indexOf('#') >= 0;"
    "  if (!window.__apksimSeenBlank) window.__apksimSeenBlank = new WeakSet();"
    "  var as = document.querySelectorAll('a[download]');"
    "  for (var j = 0; j < as.length; j++) if (as[j].href === u || as[j].getAttribute('href') === u) return 'download';"
    "  function check(doc) {"
    "    var fs = doc.querySelectorAll('iframe, frame');"
    "    for (var i = 0; i < fs.length; i++) {"
    "      var f = fs[i];"
    "      var raw = f.getAttribute('src');"
    "      if (u === 'about:blank' && (!raw || raw === 'about:blank') && !f.hasAttribute('srcdoc')) {"
    "        if (!window.__apksimSeenBlank.has(f)) { window.__apksimSeenBlank.add(f); return 'sub'; }"
    "      }"
    "      try {"
    "        var fhref = f.contentWindow && f.contentWindow.location && f.contentWindow.location.href;"
    "        if (hasHash && fhref && strip(fhref) === uBase) return 'sub-same';"
    "      } catch (e) {}"
    "      if (raw !== null && (f.src === u || raw === u)) return 'sub';"
    "      if (raw !== null && hasHash && (strip(f.src) === uBase || strip(raw) === uBase)) return 'sub-same';"
    "      try { if (f.contentDocument) { var r = check(f.contentDocument); if (r !== 'main') return r; } } catch (e) {}"
    "    }"
    "    return 'main';"
    "  }"
    "  var r = check(document);"
    "  if (r !== 'main') return r;"
    "  if (isForm) {"
    "    var getAttr = Element.prototype.getAttribute;"
    "    var forms = document.querySelectorAll('form');"
    "    for (var k = 0; k < forms.length; k++) {"
    "      var fm = forms[k];"
    "      var m = (getAttr.call(fm, 'method') || '').toLowerCase();"
    "      if (m !== 'post') continue;"
    "      var rawAct = getAttr.call(fm, 'action');"
    "      var resolved = '';"
    "      try { resolved = new URL(rawAct || '', document.baseURI).href; } catch (e) { resolved = rawAct || ''; }"
    "      if (resolved === u || (rawAct !== null && rawAct === u)) {"
    "        var tgt = (getAttr.call(fm, 'target') || '').trim();"
    "        if (tgt && !/^_(self|top|parent|blank)$/i.test(tgt)) {"
    "          var frames = document.querySelectorAll('iframe[name], frame[name]');"
    "          for (var fi = 0; fi < frames.length; fi++) {"
    "            if (getAttr.call(frames[fi], 'name') === tgt) return 'sub';"
    "          }"
    "        }"
    "        var pairs = [], els = fm.elements || [];"
    "        for (var ei = 0; ei < els.length; ei++) {"
    "          var el = els[ei];"
    "          if (!el.name || el.disabled) continue;"
    "          var t = (el.type || '').toLowerCase();"
    "          if ((t === 'checkbox' || t === 'radio') && !el.checked) continue;"
    "          if (t === 'submit' || t === 'button' || t === 'reset' || t === 'file') continue;"
    "          pairs.push(encodeURIComponent(el.name).replace(/%20/g, '+') + '=' + encodeURIComponent(el.value || '').replace(/%20/g, '+'));"
    "        }"
    "        return 'post\\n' + pairs.join('&');"
    "      }"
    "    }"
    "  }"
    "  if (/^(file|content):/i.test(u) && /^(file|content):/i.test(location.href)) {"
    "    var ifs = document.querySelectorAll('iframe, frame');"
    "    var hasWebFrame = false;"
    "    for (var m = 0; m < ifs.length; m++) if (/^https?:/i.test(ifs[m].src || '')) { hasWebFrame = true; break; }"
    "    if (hasWebFrame) {"
    "      var ownLink = false;"
    "      var ls = document.querySelectorAll('a[href]');"
    "      for (var n = 0; n < ls.length; n++) if (ls[n].href === u || ls[n].getAttribute('href') === u) { ownLink = true; break; }"
    "      if (!ownLink) return 'from-web';"
    "    }"
    "  }"
    "  return 'main';"
    "})";

static gboolean on_user_message(WebKitWebPage *page, WebKitUserMessage *message, gpointer user_data) {
  (void)user_data;
  const char *name = webkit_user_message_get_name(message);
  if (!name) return FALSE;
  PageState *st = page_state(page);

  if (g_strcmp0(name, "set-mark") == 0) {
    GVariant *params = webkit_user_message_get_parameters(message);
    const char *mark = NULL;
    if (params) g_variant_get(params, "(&s)", &mark);
    g_free(st->mark);
    st->mark = (mark && mark[0]) ? g_strdup(mark) : NULL;
    webkit_user_message_send_reply(message, webkit_user_message_new("ok", NULL));
    return TRUE;
  }

  if (g_strcmp0(name, "is-subframe") == 0) {
    GVariant *params = webkit_user_message_get_parameters(message);
    const char *url = "";
    gboolean is_form = FALSE;
    if (params) {
      if (g_variant_is_of_type(params, G_VARIANT_TYPE("(sb)"))) {
        g_variant_get(params, "(&sb)", &url, &is_form);
      } else {
        g_variant_get(params, "(&s)", &url);
      }
    }
    char *ans = NULL;
    WebKitFrame *frame = webkit_web_page_get_main_frame(page);
    if (frame && g_watch_world) {
      JSCContext *ctx = webkit_frame_get_js_context_for_script_world(frame, g_watch_world);
      if (ctx) {
        JSCValue *fn = jsc_context_evaluate(ctx, SUBFRAME_CHECK_JS, -1);
        if (fn && jsc_value_is_function(fn)) {
          JSCValue *arg0 = jsc_value_new_string(ctx, url);
          JSCValue *arg1 = jsc_value_new_boolean(ctx, is_form);
          JSCValue *res = jsc_value_function_call(fn, JSC_TYPE_VALUE, arg0, JSC_TYPE_VALUE, arg1, G_TYPE_NONE);
          if (res && jsc_value_is_string(res)) ans = jsc_value_to_string(res);
          if (res) g_object_unref(res);
          g_object_unref(arg0);
          g_object_unref(arg1);
        }
        if (fn) g_object_unref(fn);
        if (jsc_context_get_exception(ctx)) jsc_context_clear_exception(ctx);
        g_object_unref(ctx);
      }
    }
    webkit_user_message_send_reply(
        message, webkit_user_message_new("subframe", g_variant_new("(s)", ans ? ans : "main")));
    g_free(ans);
    return TRUE;
  }

  if (g_strcmp0(name, "eval") == 0) {
    GVariant *params = webkit_user_message_get_parameters(message);
    const char *world_name = "";
    const char *script = "";
    gboolean want_json = TRUE;
    if (params) g_variant_get(params, "(&s&sb)", &world_name, &script, &want_json);

    WebKitFrame *frame = webkit_web_page_get_main_frame(page);
    JSCContext *ctx = NULL;
    if (frame) {
      if (world_name && world_name[0] && g_watch_world) {
        ctx = webkit_frame_get_js_context_for_script_world(frame, g_watch_world);
      } else {
        ctx = webkit_frame_get_js_context(frame);
      }
    }
    char *out = NULL;
    if (ctx) {
      JSCValue *val = jsc_context_evaluate(ctx, script, -1);
      JSCException *exc = jsc_context_get_exception(ctx);
      if (exc) {
        jsc_context_clear_exception(ctx);
      } else if (val) {
        if (want_json) {
          if (!jsc_value_is_undefined(val)) out = jsc_value_to_json(val, 0);
        } else {
          if (jsc_value_is_string(val)) out = jsc_value_to_string(val);
        }
      }
      if (val) g_object_unref(val);
      g_object_unref(ctx);
    }
    webkit_user_message_send_reply(
        message, webkit_user_message_new("eval-reply", g_variant_new("(s)", out ? out : (want_json ? "null" : ""))));
    g_free(out);
    return TRUE;
  }

  return FALSE;
}

static void on_page_created(WebKitWebExtension *ext, WebKitWebPage *page, gpointer user_data) {
  (void)ext;
  (void)user_data;
  guint64 *pid = g_new(guint64, 1);
  *pid = webkit_web_page_get_id(page);
  g_hash_table_insert(g_pages, pid, page);
  guint64 *wpid = g_new(guint64, 1);
  *wpid = *pid;
  g_object_weak_ref(G_OBJECT(page), on_page_weak_gone, wpid);

  g_signal_connect(page, "send-request", G_CALLBACK(on_send_request), NULL);
  g_signal_connect(page, "user-message-received", G_CALLBACK(on_user_message), NULL);
}

G_MODULE_EXPORT void webkit_web_extension_initialize_with_user_data(WebKitWebExtension *ext, const GVariant *user_data) {
  if (user_data) {
    const char *rd = NULL, *ws = NULL;
    if (g_variant_is_of_type(user_data, G_VARIANT_TYPE("(ss)"))) {
      g_variant_get((GVariant *)user_data, "(&s&s)", &rd, &ws);
      g_rules_dir = g_strdup(rd);
      g_watch_script = g_strdup(ws);
    } else if (g_variant_is_of_type(user_data, G_VARIANT_TYPE_STRING)) {
      g_rules_dir = g_strdup(g_variant_get_string((GVariant *)user_data, NULL));
    }
  }
  g_pages = g_hash_table_new_full(g_int64_hash, g_int64_equal, g_free, NULL);
  g_watch_world = webkit_script_world_new_with_name("apksim");
  g_signal_connect(g_watch_world, "window-object-cleared", G_CALLBACK(on_watch_world_cleared), NULL);
  g_signal_connect(webkit_script_world_get_default(), "window-object-cleared", G_CALLBACK(on_page_world_cleared), NULL);
  g_signal_connect(ext, "page-created", G_CALLBACK(on_page_created), NULL);
}
