// Runs in the page's process (WPE's web process extension): the messages of a page with the frame that sent them, scripts in any frame and world,
// what can be read on the page, and which frame a navigation belongs to. The helper checks everything that comes from here: a page that has taken
// over this process can say anything.
#include <wpe/webkit-web-process-extension.h>
#include "names.h"
#include "values.h"
#include "frames.js.h"

typedef struct { WebKitFrame *frame; guint64 page; JSCValue *own; bool old; } Frame;      // `own`: what frames.js gave; `old`: of the document before, which the engine may keep
static GHashTable *frames;                  // id -> Frame
static GHashTable *worlds;                  // name -> WebKitScriptWorld; "" is the page's
static WebKitScriptWorld *own_world;
static WebKitWebProcessExtension *extension;

static GVariant *bytes_of(ApxWebOut *o)
{
    GVariant *v = g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, o->p, o->n, 1);
    free(o->p);
    return v;
}

// --- messages from a page ---
// Whose document it is. A page can keep a function of a document that its frame no longer shows, and call it when another site is there: so this is
// taken when the function is made, and nothing asks the frame for it again.
typedef struct { guint64 frame, page; bool is_main; char *address, *origin; } Whose;
static void whose(Whose *w, WebKitFrame *frame)
{
    guint64 id = webkit_frame_get_id(frame);
    g_autoptr(JSCContext) ours = webkit_frame_get_js_context_for_script_world(frame, own_world);        // `own` is there from now on
    Frame *f = g_hash_table_lookup(frames, &id);
    g_autoptr(JSCValue) own = f && f->own ? g_object_ref(f->own) : NULL;
    const char *uri = webkit_frame_get_uri(frame);
    *w = (Whose){ id, f ? f->page : 0, webkit_frame_is_main_frame(frame), g_strdup(uri ? uri : ""), NULL };
    g_autoptr(JSCValue) origin = own ? jsc_value_object_invoke_methodv(own, "origin", 0, NULL) : NULL;
    w->origin = origin && !threw(jsc_value_get_context(own)) && jsc_value_is_string(origin) ? jsc_value_to_string(origin) : g_strdup("null");
}
static void whose_free(Whose *w) { g_free(w->address); g_free(w->origin); }
// A document's address changes with its fragment and by pushState, within its origin. To be freed.
static char *address_now(const Whose *w)
{
    Frame *f = g_hash_table_lookup(frames, &w->frame);
    const char *uri = f ? webkit_frame_get_uri(f->frame) : NULL;
    size_t n = strlen(w->origin), plain = strcspn(w->address, "#");
    bool same = uri && ((!strncmp(uri, w->origin, n) && (!uri[n] || strchr("/?#", uri[n]))) || (strcspn(uri, "#") == plain && !strncmp(uri, w->address, plain)));
    return g_strdup(same ? uri : w->address);
}
typedef struct { Whose from; char *handler, *world; bool replies; } Post;
static void free_post(gpointer p, GClosure *c) { Post *m = p; (void)c; whose_free(&m->from); g_free(m->handler); g_free(m->world); g_free(m); }
// A message whose sender waits for a REPLY: what settles its promise
typedef struct { JSCValue *resolve, *reject; } Settle;
static GHashTable *waiting;                 // number -> Settle
static guint64 last_wait;
static guint64 now_waiting;                 // the number that `posted` gives to the message that it sends
static void free_settle(gpointer p) { Settle *s = p; g_object_unref(s->resolve); g_object_unref(s->reject); g_free(s); }
static void settles(JSCValue *resolve, JSCValue *reject, gpointer data)
{
    guint64 *number = data;
    Settle *s = g_new0(Settle, 1);
    *s = (Settle){ g_object_ref(resolve), g_object_ref(reject) };
    g_hash_table_insert(waiting, g_memdup2(number, sizeof *number), s);
}
static JSCValue *posted(JSCValue *value, gpointer data);
static void posted_only(JSCValue *value, gpointer data) { g_autoptr(JSCValue) none = posted(value, data); }
static JSCValue *posted(JSCValue *value, gpointer data)
{
    Post *m = data;
    ApxWebOut o = { 0 };
    g_autofree char *address = address_now(&m->from);       // before put_value: getters of the page run in there, and may take the frame away
    if (!put_value(&o, value, 0)) {
        free(o.p);
        jsc_context_throw_with_name(jsc_context_get_current(), "DataCloneError", "The object can not be cloned.");
        return NULL;
    }
    WebKitWebPage *page = webkit_web_process_extension_get_page(extension, m->from.page);
    if (!page) { free(o.p); return NULL; }
    now_waiting = m->replies ? ++last_wait : 0;
    JSCValue *promise = m->replies ? jsc_value_new_promise(jsc_context_get_current(), settles, &now_waiting) : NULL;
    webkit_web_page_send_message_to_view(page, webkit_user_message_new("message", g_variant_new("(sstbsst@ay)", m->handler, m->world, m->from.frame,
        m->from.is_main, address, m->from.origin, now_waiting, bytes_of(&o))), NULL, NULL, NULL);
    return promise;
}
// `list`: name, world, "reply" or "" of each. The page's `webkit.messageHandlers` then holds these and no others.
static void put_handlers(const char *world, WebKitFrame *frame, char **list)
{
    g_autoptr(JSCContext) c = webkit_frame_get_js_context_for_script_world(frame, g_hash_table_lookup(worlds, world));
    g_autoptr(JSCValue) all = NULL;
    for (char **p = list; *p && p[1] && p[2]; p += 3) {
        if (strcmp(p[1], world)) continue;
        if (!all) all = jsc_value_new_object(c, NULL, NULL);
        Post *m = g_new0(Post, 1);
        *m = (Post){ { 0 }, g_strdup(p[0]), g_strdup(world), *p[2] != 0 };
        whose(&m->from, frame);
        g_autoptr(JSCValue) post = jsc_value_new_function(c, "postMessage", m->replies ? G_CALLBACK(posted) : G_CALLBACK(posted_only), m, (GDestroyNotify)(void *)free_post, m->replies ? JSC_TYPE_VALUE : G_TYPE_NONE, 1, JSC_TYPE_VALUE);
        g_autoptr(JSCValue) one = jsc_value_new_object(c, NULL, NULL);
        jsc_value_object_set_property(one, "postMessage", post);
        jsc_value_object_set_property(all, p[0], one);
    }
    g_autoptr(JSCValue) global = jsc_context_get_global_object(c);
    g_autoptr(JSCValue) webkit = jsc_value_object_get_property(global, "webkit");
    if (!jsc_value_is_object(webkit)) {
        if (!all) return;
        g_clear_object(&webkit);
        webkit = jsc_value_new_object(c, NULL, NULL);
        jsc_value_object_define_property_data(global, "webkit", JSC_VALUE_PROPERTY_CONFIGURABLE, webkit);
    }
    if (!all) all = jsc_value_new_object(c, NULL, NULL);
    jsc_value_object_define_property_data(webkit, "messageHandlers", JSC_VALUE_PROPERTY_CONFIGURABLE | JSC_VALUE_PROPERTY_ENUMERABLE, all);
    threw(c);
}
static void prepared(WebKitScriptWorld *world, WebKitWebPage *page, WebKitFrame *frame, gpointer name);
static Frame *there(guint64 id);
static WebKitScriptWorld *world_of(const char *name)
{
    WebKitScriptWorld *w = g_hash_table_lookup(worlds, name);
    if (!w) {
        char *key = g_strdup(name);         // for ever, like the world
        g_hash_table_insert(worlds, key, w = webkit_script_world_new_with_name(name));
        g_signal_connect(w, "window-object-cleared", G_CALLBACK(prepared), key);
    }
    return w;
}
static void set_handlers(guint64 id, char **list)
{
    for (char **p = list; *p && p[1] && p[2]; p += 3) world_of(p[1]);
    g_autoptr(GList) names = g_hash_table_get_keys(worlds);
    for (GList *l = names; l; l = l->next) {
        Frame *f = there(id);           // each time: `webkit` may be a getter of the page, that takes the frame away
        if (!f) return;
        g_autoptr(WebKitFrame) frame = g_object_ref(f->frame);
        put_handlers(l->data, frame, list);
    }
}
// How the handlers get into a document before any script: a view may get another process at any navigation, whose extension knows nothing of the view, but
// its user scripts go with it. So the first user script of each world with handlers is `__apksimHandlers([...])`, which removes itself; it is of that same
// world, as the engine keeps no order between the scripts of two. A page's world always has that script, so that no page sees the function.
typedef struct { GWeakRef frame; char *world; } Place;
static void free_place(gpointer p, GClosure *c) { Place *l = p; (void)c; g_weak_ref_clear(&l->frame); g_free(l->world); g_free(l); }
// Dialogs: the engine tells the helper of one, but not whose it is. So in the page's world these three say it first, and then do as ever. While a
// dialog is up nothing else runs in this process, so that what was said last is about it.
typedef struct { Whose from; JSCValue *real; } Asks;
static void free_asks(gpointer p, GClosure *c) { Asks *a = p; (void)c; whose_free(&a->from); g_object_unref(a->real); g_free(a); }
static JSCValue *asks(GPtrArray *arguments, gpointer data)
{
    Asks *a = data;
    g_autofree char *address = address_now(&a->from);
    WebKitWebPage *page = webkit_web_process_extension_get_page(extension, a->from.page);
    if (page) webkit_web_page_send_message_to_view(page, webkit_user_message_new("asks", g_variant_new("(tbss)", a->from.frame, a->from.is_main, address, a->from.origin)), NULL, NULL, NULL);
    return jsc_value_function_callv(a->real, arguments->len, (JSCValue **)arguments->pdata);
}
static void say_who_asks(JSCContext *c, WebKitFrame *frame)
{
    static const char *const names[] = { "alert", "confirm", "prompt" };
    g_autoptr(JSCValue) global = jsc_context_get_global_object(c);
    for (int i = 0; i < 3; i++) {
        g_autoptr(JSCValue) real = jsc_value_object_get_property(global, names[i]);
        if (threw(c) || !real || !jsc_value_is_function(real)) continue;
        Asks *a = g_new0(Asks, 1);
        a->real = g_object_ref(real);
        whose(&a->from, frame);
        g_autoptr(JSCValue) f = jsc_value_new_function_variadic(c, names[i], G_CALLBACK(asks), a, (GDestroyNotify)(void *)free_asks, JSC_TYPE_VALUE);
        jsc_value_object_set_property(global, names[i], f);
        threw(c);
    }
}
static void handlers(char **list, gpointer data)
{
    Place *l = data;
    g_autoptr(WebKitFrame) frame = g_weak_ref_get(&l->frame);
    if (!frame) return;
    g_autoptr(JSCContext) c = webkit_frame_get_js_context_for_script_world(frame, g_hash_table_lookup(worlds, l->world));
    g_autoptr(JSCValue) global = jsc_context_get_global_object(c);
    jsc_value_object_delete_property(global, HANDLERS);
    if (!*l->world) say_who_asks(c, frame);
    if (!list) return;
    put_handlers(l->world, frame, list);
}
static void prepared(WebKitScriptWorld *world, WebKitWebPage *page, WebKitFrame *frame, gpointer name)
{
    (void)page;
    g_autoptr(JSCContext) c = webkit_frame_get_js_context_for_script_world(frame, world);
    Place *l = g_new0(Place, 1);
    g_weak_ref_init(&l->frame, frame);
    l->world = g_strdup(name);
    g_autoptr(JSCValue) f = jsc_value_new_function(c, HANDLERS, G_CALLBACK(handlers), l, (GDestroyNotify)(void *)free_place, G_TYPE_NONE, 1, G_TYPE_STRV);
    g_autoptr(JSCValue) global = jsc_context_get_global_object(c);
    jsc_value_object_define_property_data(global, HANDLERS, JSC_VALUE_PROPERTY_CONFIGURABLE, f);
}

// --- frames ---
// A page's frames by their ids: whoever runs JavaScript, or only asks for a context, may find frames gone or added afterwards
static GArray *ids_of(guint64 page)
{
    GArray *ids = g_array_new(FALSE, FALSE, sizeof(guint64));
    GHashTableIter i;
    gpointer id, f;
    g_hash_table_iter_init(&i, frames);
    while (g_hash_table_iter_next(&i, &id, &f)) if (((Frame *)f)->page == page) g_array_append_vals(ids, id, 1);
    return ids;
}
static char *told_path(Frame *f, const char *function, const char *address)
{
    if (!f->own) return NULL;
    g_autoptr(JSCValue) own = g_object_ref(f->own);         // `f` may go meanwhile
    g_autoptr(JSCValue) r = address ? jsc_value_object_invoke_method(own, function, G_TYPE_STRING, address, G_TYPE_NONE) : jsc_value_object_invoke_methodv(own, function, 0, NULL);
    if (threw(jsc_value_get_context(own)) || !r || !jsc_value_is_string(r)) return NULL;
    return jsc_value_to_string(r);
}
// NULL if it is not in the page any more. WPE's object can outlive the frame, as long as a script holds something of it, and to ask that for a context
// ends the process.
static Frame *there(guint64 id)
{
    Frame *f = g_hash_table_lookup(frames, &id);
    g_autofree char *s = f ? told_path(f, "there", NULL) : NULL;
    return s && *s ? g_hash_table_lookup(frames, &id) : NULL;
}
// The frame of a path ("0,2") in the page, 0 if there is none; its address too.
static guint64 frame_of(guint64 page, const char *path, const char **address)
{
    *address = "";
    g_autoptr(GArray) ids = ids_of(page);
    for (guint i = 0; i < ids->len; i++) {
        gpointer id = &g_array_index(ids, guint64, i);
        Frame *f = g_hash_table_lookup(frames, id);
        g_autofree char *p = f && *path ? told_path(f, "path", NULL) : NULL;
        if (!(f = g_hash_table_lookup(frames, id))) continue;
        if (*path ? p && !strcmp(p, path) : webkit_frame_is_main_frame(f->frame)) {
            const char *u = webkit_frame_get_uri(f->frame);
            *address = u ? u : "";
            return webkit_frame_get_id(f->frame);
        }
    }
    return 0;
}
static guint frames_of(guint64 page)
{
    guint n = 0;
    GHashTableIter i;
    gpointer f;
    g_hash_table_iter_init(&i, frames);
    while (g_hash_table_iter_next(&i, NULL, &f)) n += ((Frame *)f)->page == page && !((Frame *)f)->old;
    return n;
}
// (kind, address, source, its address, target, is that the main frame, its address, "" or "new" or "?", can it be nobody else)
static GVariant *told(guint64 page, const char *kind, const char *address, const char *from, const char *to, bool alone)
{
    const char *from_address, *to_address = "", *how = !strcmp(to, "new") ? "new" : strchr(to, '?') ? "?" : "";
    guint64 source = frame_of(page, from, &from_address), target = *how ? 0 : frame_of(page, to, &to_address);
    return g_variant_new("(sststbssb)", kind, address, source, from_address, target, target && !*to, to_address, how, alone);
}
// Frames that came back with a document that the engine had kept
static bool frame_holds(WebKitWebPage *page)
{
    const char *address;
    guint64 id = frame_of(webkit_web_page_get_id(page), "", &address);
    Frame *f = id ? g_hash_table_lookup(frames, &id) : NULL;
    g_autoptr(JSCContext) c = f ? webkit_frame_get_js_context_for_script_world(f->frame, own_world) : NULL;
    g_autoptr(JSCValue) n = c ? jsc_context_evaluate(c, "window.length", -1) : NULL;
    return !n || jsc_value_to_int32(n) > 0;
}
static void tell(const char *kind, const char *address, const char *from, const char *to, gpointer data)
{
    WebKitWebPage *page = data;
    guint64 id = webkit_web_page_get_id(page);
    bool alone = !*from && frames_of(id) <= 1 && !frame_holds(page);
    webkit_web_page_send_message_to_view(page, webkit_user_message_new("told", told(id, kind, address, from, to, alone)), NULL, NULL, NULL);
}
// One frame can get another object of WPE's, with the same id
static void promises_over(guint64 frame);
static void frame_gone(gpointer id, GObject *was)
{
    Frame *f = g_hash_table_lookup(frames, id);
    if (f && (GObject *)f->frame == was) { promises_over(*(guint64 *)id); g_hash_table_remove(frames, id); }
    g_free(id);
}
static void free_frame(gpointer p) { Frame *f = p; g_clear_object(&f->own); g_free(f); }

static void cleared(WebKitScriptWorld *world, WebKitWebPage *page, WebKitFrame *frame, gpointer data)
{
    (void)data;
    guint64 id = webkit_frame_get_id(frame);
    Frame *f = g_hash_table_lookup(frames, &id);
    if (!f || f->frame != frame) {
        f = g_new0(Frame, 1);
        *f = (Frame){ frame, webkit_web_page_get_id(page), NULL, false };
        g_hash_table_replace(frames, g_memdup2(&id, sizeof id), f);
        g_object_weak_ref(G_OBJECT(frame), frame_gone, g_memdup2(&id, sizeof id));
    }
    f->old = false;
    promises_over(id);          // of the document before: nobody settles them any more
    g_autoptr(JSCContext) c = webkit_frame_get_js_context_for_script_world(frame, world);
    g_autoptr(JSCValue) t = jsc_value_new_function(c, "tell", G_CALLBACK(tell), page, NULL, G_TYPE_NONE, 4, G_TYPE_STRING, G_TYPE_STRING, G_TYPE_STRING, G_TYPE_STRING);
    jsc_context_set_value(c, "tell", t);
    JSCValue *own = jsc_context_evaluate_with_source_uri(c, FRAMES_JS, -1, "apksim:frames.js", 1);
    JSCException *e = jsc_context_get_exception(c);
    if (e) { g_autofree char *s = jsc_exception_report(e); g_printerr("apksim-web: %s\n", s); jsc_context_clear_exception(c); g_clear_object(&own); }
    g_clear_object(&f->own);
    f->own = own;
    if (webkit_frame_is_main_frame(frame)) {
        GHashTableIter i;
        gpointer other;
        g_hash_table_iter_init(&i, frames);
        while (g_hash_table_iter_next(&i, NULL, &other)) if (other != f && ((Frame *)other)->page == f->page) ((Frame *)other)->old = true;
    }
}
// --- answers ---
static void answer(WebKitUserMessage *m, unsigned kind, ApxWebOut *o, const char *text, guint line, guint column, const char *address)
{
    if (kind) { free(o->p); *o = (ApxWebOut){ 0 }; apxweb_put_u8(o, APXWEB_UNDEFINED); }
    webkit_user_message_send_reply(m, webkit_user_message_new("result", g_variant_new("(u@aysuus)", kind, bytes_of(o), text ? text : "", line, column, address ? address : "")));
}
static void answer_value(WebKitUserMessage *m, JSCValue *v)
{
    ApxWebOut o = { 0 };
    bool ok = put_value(&o, v, 0);
    answer(m, ok ? APXWEB_RESULT_VALUE : APXWEB_RESULT_UNSUPPORTED, &o, ok ? "" : "JavaScript execution returned a result of an unsupported type", 0, 0, "");
}
static bool answer_exception(WebKitUserMessage *m, JSCContext *c, guint before)
{
    JSCException *e = jsc_context_get_exception(c);
    if (!e) return false;
    ApxWebOut o = { 0 };
    g_autofree char *text = jsc_exception_to_string(e);
    guint line = jsc_exception_get_line_number(e), column = jsc_exception_get_column_number(e);
    if (line == 1 && column > before) column -= before;
    answer(m, APXWEB_RESULT_EXCEPTION, &o, text, line, column, jsc_exception_get_source_uri(e));
    jsc_context_clear_exception(c);
    return true;
}
typedef struct { WebKitUserMessage *message; int uses; bool done; guint64 frame; } Promise;
static GList *promises;         // all that are not freed
static void nobody(Promise *p)
{
    if (p->done) return;
    p->done = true;
    ApxWebOut o = { 0 };
    answer(p->message, APXWEB_RESULT_EXCEPTION, &o, "Completion handler for function call is no longer reachable", 0, 0, "");
}
static void promises_over(guint64 frame) { for (GList *l = promises; l; l = l->next) if (((Promise *)l->data)->frame == frame) nobody(l->data); }
static void resolved(JSCValue *v, gpointer data) { Promise *p = data; if (!p->done) { p->done = true; answer_value(p->message, v); } }
static void rejected(JSCValue *v, gpointer data)
{
    Promise *p = data;
    if (p->done) return;
    p->done = true;
    ApxWebOut o = { 0 };
    JSCContext *c = jsc_value_get_context(v);
    g_autofree char *text = jsc_value_to_string(v);
    threw(c);
    guint at[2] = { 0, 0 };
    if (jsc_value_is_object(v)) {
        const char *const names[] = { "line", "column" };
        for (int i = 0; i < 2; i++) { g_autoptr(JSCValue) n = jsc_value_object_get_property(v, names[i]); if (!threw(c) && jsc_value_is_number(n)) at[i] = (guint)jsc_value_to_int32(n); }
    }
    answer(p->message, APXWEB_RESULT_EXCEPTION, &o, text ? text : "", at[0], at[1], "");
}
static void drop_promise(gpointer data)
{
    Promise *p = data;
    if (--p->uses) return;
    nobody(p);
    promises = g_list_remove(promises, p);
    g_object_unref(p->message);
    g_free(p);
}
static void answer_later(WebKitUserMessage *m, JSCValue *promise, guint64 frame)
{
    JSCContext *c = jsc_value_get_context(promise);
    Promise *p = g_new0(Promise, 1);
    *p = (Promise){ g_object_ref(m), 2, false, frame };
    promises = g_list_prepend(promises, p);
    g_autoptr(JSCValue) yes = jsc_value_new_function(c, NULL, G_CALLBACK(resolved), p, drop_promise, G_TYPE_NONE, 1, JSC_TYPE_VALUE);
    g_autoptr(JSCValue) no = jsc_value_new_function(c, NULL, G_CALLBACK(rejected), p, drop_promise, G_TYPE_NONE, 1, JSC_TYPE_VALUE);
    JSCValue *both[] = { yes, no };
    g_autoptr(JSCValue) r = jsc_value_object_invoke_methodv(promise, "then", 2, both);
    threw(c);
}

static Frame *main_of(guint64 page) { const char *address; guint64 id = frame_of(page, "", &address); return id ? g_hash_table_lookup(frames, &id) : NULL; }
static void eval(WebKitWebPage *page, WebKitUserMessage *m)
{
    guint64 id;
    const char *world, *source, *address;
    g_autoptr(GVariant) args = NULL;
    ApxWebOut none = { 0 };
    g_variant_get(webkit_user_message_get_parameters(m), "(&st&s&s@ay)", &world, &id, &source, &address, &args);
    Frame *f = id ? there(id) : main_of(webkit_web_page_get_id(page));
    WebKitFrame *frame = f && f->page == webkit_web_page_get_id(page) ? f->frame : NULL;
    // The document after a load that failed may be so new that no script has touched it: then the frame is not in our list yet
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"    // the engine has no newer way to ask
    if (!frame && !id) frame = webkit_web_page_get_main_frame(page);
#pragma clang diagnostic pop
    if (!frame) { answer(m, APXWEB_RESULT_GONE, &none, "The frame is no longer there", 0, 0, ""); return; }
    g_autoptr(JSCContext) c = webkit_frame_get_js_context_for_script_world(frame, world_of(world));
    gsize n;
    const uint8_t *p = g_variant_get_fixed_array(args, &n, 1);
    ApxWebIn in = { p, p + n, !apxweb_is_value(p, n) };
    address = *address ? address : NULL;
    if (in.bad || *p == APXWEB_UNDEFINED) {
        g_autoptr(JSCValue) v = jsc_context_evaluate_with_source_uri(c, source, -1, address, 1);
        if (!answer_exception(m, c, 0)) answer_value(m, v);
        return;
    }
    // An async function whose parameters are the arguments' names
    g_autoptr(GString) code = g_string_new("(async function(");
    g_autoptr(GPtrArray) values = g_ptr_array_new_with_free_func(g_object_unref);
    if (apxweb_u8(&in) != APXWEB_DICTIONARY) in.bad = true;
    for (uint32_t left = apxweb_u32(&in); left && !in.bad; left--) {
        ApxWebText t = apxweb_text(&in);
        g_autofree char *name = g_strndup(t.p, t.n);
        if (!g_regex_match_simple("^[\\p{L}_$][\\p{L}\\p{N}_$]*$", name, 0, 0)) { answer(m, APXWEB_RESULT_EXCEPTION, &none, "SyntaxError: an argument's name is not an identifier", 0, 0, ""); return; }
        g_string_append_printf(code, "%s%s", values->len ? "," : "", name);
        g_ptr_array_add(values, get_value(c, &in));
    }
    g_string_append(code, "){");
    guint before = (guint)code->len;
    g_string_append(code, source);
    g_string_append(code, "\n})");
    g_autoptr(JSCValue) function = jsc_context_evaluate_with_source_uri(c, code->str, (gssize)code->len, address, 1);
    if (answer_exception(m, c, before)) return;
    g_autoptr(JSCValue) promise = jsc_value_function_callv(function, values->len, (JSCValue **)values->pdata);
    if (!answer_exception(m, c, before)) answer_later(m, promise, webkit_frame_get_id(frame));
}

static Frame *child_of(guint64 page, guint64 parent, int index)
{
    Frame *f = g_hash_table_lookup(frames, &parent);
    g_autofree char *path = f ? told_path(f, "path", NULL) : NULL, *child = path ? g_strdup_printf("%s%s%d", path, *path ? "," : "", index) : NULL;
    const char *address;
    guint64 id = child ? frame_of(page, child, &address) : 0;
    return id ? g_hash_table_lookup(frames, &id) : NULL;
}
static double item(JSCValue *array, guint i) { g_autoptr(JSCValue) v = jsc_value_object_get_property_at_index(array, i); return jsc_value_to_double(v); }
static guint length_of(JSCValue *array) { g_autoptr(JSCValue) n = jsc_value_object_get_property(array, "length"); return (guint)jsc_value_to_int32(n); }

static void add_nodes(guint64 page, Frame *f, double x, double y, ApxWebOut *o, uint32_t *count, int depth)
{
    if (!f || !f->own || depth > 16) return;
    g_autoptr(JSCValue) own = g_object_ref(f->own);         // as above
    guint64 frame = webkit_frame_get_id(f->frame);
    g_autoptr(JSCValue) r = jsc_value_object_invoke_method(own, "nodes", G_TYPE_DOUBLE, x, G_TYPE_DOUBLE, y, G_TYPE_NONE);
    JSCException *e = jsc_context_get_exception(jsc_value_get_context(own));
    if (e) { g_autofree char *s = jsc_exception_report(e); g_printerr("apksim-web: %s\n", s); threw(jsc_value_get_context(own)); return; }
    g_autoptr(JSCValue) rows = jsc_value_object_get_property_at_index(r, 0);
    g_autoptr(JSCValue) kids = jsc_value_object_get_property_at_index(r, 1);
    guint n = length_of(rows);
    for (guint i = 0; i < n && o->n < APXWEB_LIMIT / 2; i++) {
        g_autoptr(JSCValue) row = jsc_value_object_get_property_at_index(rows, i);
        g_autoptr(JSCValue) id = jsc_value_new_number(jsc_value_get_context(row), (double)frame);
        jsc_value_object_set_property_at_index(row, 8, id);
        size_t was = o->n;
        if (put_value(o, row, 1)) ++*count; else o->n = was;
    }
    n = length_of(kids);
    for (guint i = 0; i < n; i++) {
        g_autoptr(JSCValue) k = jsc_value_object_get_property_at_index(kids, i);
        add_nodes(page, child_of(page, frame, (int)item(k, 0)), item(k, 1), item(k, 2), o, count, depth + 1);
    }
}
static void scroll_in(guint64 page, Frame *f, double x, double y, double left[4], int depth)
{
    if (!f || !f->own || depth > 16) return;
    g_autoptr(JSCValue) own = g_object_ref(f->own);         // as above
    guint64 frame = webkit_frame_get_id(f->frame);
    g_autoptr(JSCValue) k = jsc_value_object_invoke_method(own, "kidAt", G_TYPE_DOUBLE, x, G_TYPE_DOUBLE, y, G_TYPE_NONE);
    if (!threw(jsc_value_get_context(own)) && k && jsc_value_is_array(k)) scroll_in(page, child_of(page, frame, (int)item(k, 0)), item(k, 1), item(k, 2), left, depth + 1);
    g_autoptr(JSCValue) r = jsc_value_object_invoke_method(own, "scroll", G_TYPE_DOUBLE, x, G_TYPE_DOUBLE, y, G_TYPE_DOUBLE, left[0], G_TYPE_DOUBLE, left[1], G_TYPE_NONE);
    if (!threw(jsc_value_get_context(own)) && r && jsc_value_is_array(r)) for (guint i = 0; i < 4; i++) left[i] = item(r, i);
}

static GHashTable *reads;                   // page -> the folder that its files may be in, without links
static char *realpath_of(const char *path) { char *p = realpath(path, NULL), *q = g_strdup(p); free(p); return q; }
static void set_reads(guint64 page, const char *folder)
{
    char *plain = *folder ? realpath_of(folder) : NULL;
    if (plain) g_hash_table_replace(reads, g_memdup2(&page, sizeof page), plain); else g_hash_table_remove(reads, &page);
}
static gboolean asked(WebKitWebPage *page, WebKitUserMessage *m, gpointer data)
{
    (void)data;
    const char *name = webkit_user_message_get_name(m);
    GVariant *p = webkit_user_message_get_parameters(m);
    guint64 id = webkit_web_page_get_id(page);
    if (!strcmp(name, "eval")) eval(page, m);
    else if (!strcmp(name, "handlers")) {
        g_auto(GStrv) list = g_variant_dup_strv(p, NULL);
        g_autoptr(GArray) ids = ids_of(id);
        for (guint i = 0; i < ids->len; i++) set_handlers(g_array_index(ids, guint64, i), list);
    } else if (!strcmp(name, "reads")) set_reads(id, g_variant_get_string(p, NULL));
    else if (!strcmp(name, "reply")) {
        guint64 number;
        guint bad;
        const char *text;
        g_autoptr(GVariant) bytes = NULL;
        g_variant_get(p, "(tu&s@ay)", &number, &bad, &text, &bytes);
        gsize n;
        const uint8_t *v = g_variant_get_fixed_array(bytes, &n, 1);
        Settle *s = g_hash_table_lookup(waiting, &number);
        if (!s || !apxweb_is_value(v, n)) return TRUE;
        g_autoptr(JSCValue) settle = g_object_ref(bad ? s->reject : s->resolve);
        g_hash_table_remove(waiting, &number);
        JSCContext *c = jsc_value_get_context(settle);
        ApxWebIn in = { v, v + n, false };
        g_autoptr(JSCValue) value = NULL;
        if (bad) {
            g_autoptr(JSCValue) make = jsc_context_evaluate(c, "(t => new Error(t))", -1);
            value = jsc_value_function_call(make, G_TYPE_STRING, text, G_TYPE_NONE);
        } else value = get_value(c, &in);
        if (!threw(c)) { g_autoptr(JSCValue) r = jsc_value_function_callv(settle, 1, &value); }
        threw(c);
    } else if (!strcmp(name, "find")) {
        const char *address = g_variant_get_string(p, NULL);
        g_autofree char *to = NULL, *from = NULL;
        g_autoptr(GArray) ids = ids_of(id);
        for (guint i = 0; i < ids->len && !to; i++) {
            Frame *f = g_hash_table_lookup(frames, &g_array_index(ids, guint64, i));
            if (f && (to = told_path(f, "find", address)) && (f = g_hash_table_lookup(frames, &g_array_index(ids, guint64, i)))) from = told_path(f, "path", NULL);
        }
        bool alone = frames_of(id) <= 1;
        if (!to && alone) { to = g_strdup(""); from = g_strdup(""); }      // there is only the main frame
        webkit_user_message_send_reply(m, webkit_user_message_new("found", told(id, "found", address, from ? from : "?", to ? to : "?", alone)));
    } else if (!strcmp(name, "nodes")) {
        ApxWebOut o = { 0 };
        uint32_t count = 0;
        apxweb_put_u8(&o, APXWEB_ARRAY); apxweb_put_u32(&o, 0);
        add_nodes(id, main_of(id), 0, 0, &o, &count, 0);
        memcpy(o.p + 1, &count, 4);
        answer(m, APXWEB_RESULT_VALUE, &o, "", 0, 0, "");
    } else if (!strcmp(name, "scroll")) {
        double x, y, left[4] = { 0 };
        g_variant_get(p, "(dddd)", &x, &y, &left[0], &left[1]);
        scroll_in(id, main_of(id), x, y, left, 0);
        ApxWebOut o = { 0 };
        apxweb_put_u8(&o, APXWEB_ARRAY); apxweb_put_u32(&o, 4);
        for (int i = 0; i < 4; i++) { apxweb_put_u8(&o, APXWEB_NUMBER); apxweb_put_f64(&o, left[i]); }
        answer(m, APXWEB_RESULT_VALUE, &o, "", 0, 0, "");
    } else if (!strcmp(name, "fence")) {
        Frame *f = main_of(id);
        ApxWebOut o = { 0 };
        g_autoptr(JSCValue) r = f && f->own ? jsc_value_object_invoke_methodv(f->own, "fence", 0, NULL) : NULL;
        if (r && !threw(jsc_value_get_context(r)) && jsc_value_is_object(r)) answer_later(m, r, 0);
        else answer(m, APXWEB_RESULT_GONE, &o, "", 0, 0, "");
    } else if (!strcmp(name, "unfence")) {
        Frame *f = main_of(id);
        if (f) g_free(told_path(f, "unfence", NULL));
    } else return FALSE;
    return TRUE;
}
// --- what a page loads ---
// The runner answers all requests but those for files, which the engine reads itself, so that a page's folder is held here. (A file: page or frame is
// asked for by POLICY too.) And a request for http(s) says whose it is, which the proxy cannot know; the helper takes that out again.
static gboolean request(WebKitWebPage *page, WebKitURIRequest *r, WebKitURIResponse *redirect, gpointer data)
{
    (void)redirect; (void)data;
    guint64 id = webkit_web_page_get_id(page);
    const char *address = webkit_uri_request_get_uri(r);
    if (g_ascii_strncasecmp(address, "file:", 5)) {
        SoupMessageHeaders *h = webkit_uri_request_get_http_headers(r);
        g_autofree char *number = g_strdup_printf("%" G_GUINT64_FORMAT, id);
        if (h) soup_message_headers_replace(h, VIEW_HEADER, number);
        return FALSE;
    }
    const char *folder = g_hash_table_lookup(reads, &id);
    g_autofree char *path = g_filename_from_uri(address, NULL, NULL), *plain = path ? realpath_of(path) : NULL;
    size_t n = folder ? strlen(folder) : 0;
    return !(n && plain && !strncmp(plain, folder, n) && (!plain[n] || plain[n] == '/' || folder[n - 1] == '/'));
}
static void reads_told(GObject *page, GAsyncResult *r, gpointer data)
{
    (void)data;
    g_autoptr(WebKitUserMessage) m = webkit_web_page_send_message_to_view_finish(WEBKIT_WEB_PAGE(page), r, NULL);
    GVariant *p = m ? webkit_user_message_get_parameters(m) : NULL;
    if (p && g_variant_is_of_type(p, G_VARIANT_TYPE_STRING)) set_reads(webkit_web_page_get_id(WEBKIT_WEB_PAGE(page)), g_variant_get_string(p, NULL));
}
static void page_created(WebKitWebProcessExtension *e, WebKitWebPage *page, gpointer data)
{
    (void)e; (void)data;
    g_signal_connect(page, "user-message-received", G_CALLBACK(asked), NULL);
    g_signal_connect(page, "send-request", G_CALLBACK(request), NULL);
    // The answer is here before the first document is, which waits for a POLICY that goes the same way. Until then no file is read.
    webkit_web_page_send_message_to_view(page, webkit_user_message_new("reads?", NULL), NULL, reads_told, NULL);
}

static void know(GVariant *names) { g_autofree const char **l = g_variant_get_strv(names, NULL); for (const char **p = l; *p; p++) world_of(*p); }
static void told_all(WebKitWebProcessExtension *e, WebKitUserMessage *m, gpointer data)
{
    (void)e; (void)data;
    if (!strcmp(webkit_user_message_get_name(m), "worlds")) know(webkit_user_message_get_parameters(m));
}
// `data`: the names of the worlds that there are. A world has to be known here before the engine meets its name in a user script, or there are two of it.
G_MODULE_EXPORT void webkit_web_process_extension_initialize_with_user_data(WebKitWebProcessExtension *e, GVariant *data)
{
    extension = e;
    frames = g_hash_table_new_full(g_int64_hash, g_int64_equal, g_free, free_frame);
    worlds = g_hash_table_new(g_str_hash, g_str_equal);
    waiting = g_hash_table_new_full(g_int64_hash, g_int64_equal, g_free, free_settle);
    reads = g_hash_table_new_full(g_int64_hash, g_int64_equal, g_free, g_free);
    g_hash_table_insert(worlds, "", webkit_script_world_get_default());
    g_signal_connect(webkit_script_world_get_default(), "window-object-cleared", G_CALLBACK(prepared), "");
    own_world = webkit_script_world_new_with_name("apksim");
    g_signal_connect(own_world, "window-object-cleared", G_CALLBACK(cleared), NULL);
    if (data && g_variant_is_of_type(data, G_VARIANT_TYPE_STRING_ARRAY)) know(data);
    g_signal_connect(e, "page-created", G_CALLBACK(page_created), NULL);
    g_signal_connect(e, "user-message-received", G_CALLBACK(told_all), NULL);
}
