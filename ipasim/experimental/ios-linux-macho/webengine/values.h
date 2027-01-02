// JavaScript's values to and from the bytes of protocol.h. Used in the page's process, so a getter of the page may run in here and may throw.
#include <jsc/jsc.h>
#include "protocol.h"

static bool threw(JSCContext *c)
{
    if (!jsc_context_get_exception(c)) return false;
    jsc_context_clear_exception(c);
    return true;
}
static bool is_a(JSCValue *v, const char *type)
{
    bool yes = jsc_value_object_is_instance_of(v, type);
    return !threw(jsc_value_get_context(v)) && yes;
}
// false: it holds what cannot leave the page (a function, a node, a promise, a symbol), goes too deep (a cycle too), or is too long
static bool put_value(ApxWebOut *o, JSCValue *v, int depth)
{
    JSCContext *c = jsc_value_get_context(v);
    if (depth > APXWEB_DEPTH || o->n > APXWEB_LIMIT / 2) return false;
    if (jsc_value_is_undefined(v)) apxweb_put_u8(o, APXWEB_UNDEFINED);
    else if (jsc_value_is_null(v)) apxweb_put_u8(o, APXWEB_NULL);
    else if (jsc_value_is_boolean(v)) apxweb_put_u8(o, jsc_value_to_boolean(v) ? APXWEB_TRUE : APXWEB_FALSE);
    else if (jsc_value_is_number(v)) { apxweb_put_u8(o, APXWEB_NUMBER); apxweb_put_f64(o, jsc_value_to_double(v)); }
    else if (jsc_value_is_string(v)) {
        g_autoptr(GBytes) b = jsc_value_to_string_as_bytes(v);
        if (!g_bytes_get_size(b)) {     // empty, or it has half of a surrogate pair, which has no UTF-8
            g_autoptr(JSCValue) mend = jsc_context_evaluate(c, "(s => s.toWellFormed())", -1);
            g_autoptr(JSCValue) whole = jsc_value_function_call(mend, JSC_TYPE_VALUE, v, G_TYPE_NONE);
            if (!threw(c) && jsc_value_is_string(whole)) { g_bytes_unref(b); b = jsc_value_to_string_as_bytes(whole); }
        }
        gsize n;
        const char *s = g_bytes_get_data(b, &n);
        if (n > APXWEB_LIMIT / 2) return false;
        apxweb_put_u8(o, APXWEB_TEXT_);
        if (apxweb_utf8((const uint8_t *)s, n, true)) apxweb_put_bytes(o, s, n);
        else { g_autofree char *valid = g_utf8_make_valid(s, (gssize)n); apxweb_put_bytes(o, valid, strlen(valid)); }
    } else if (!jsc_value_is_object(v) || jsc_value_is_function(v) || is_a(v, "Node") || is_a(v, "Promise") || is_a(v, "Window")) return false;
    else if (is_a(v, "Date")) {
        g_autoptr(JSCValue) t = jsc_value_object_invoke_methodv(v, "getTime", 0, NULL);
        if (threw(c) || !jsc_value_is_number(t)) return false;
        apxweb_put_u8(o, APXWEB_DATE); apxweb_put_f64(o, jsc_value_to_double(t));
    } else if (jsc_value_is_array(v)) {
        g_autoptr(JSCValue) length = jsc_value_object_get_property(v, "length");
        double n = threw(c) ? -1 : jsc_value_to_double(length);
        if (!(n >= 0 && n <= APXWEB_LIMIT / 2)) return false;
        apxweb_put_u8(o, APXWEB_ARRAY); apxweb_put_u32(o, (uint32_t)n);
        for (guint i = 0; i < n; i++) {
            g_autoptr(JSCValue) item = jsc_value_object_get_property_at_index(v, i);
            if (threw(c) || !put_value(o, item, depth + 1)) return false;
        }
    } else {
        g_auto(GStrv) names = jsc_value_object_enumerate_properties(v);
        if (threw(c)) return false;
        guint n = names ? g_strv_length(names) : 0;
        apxweb_put_u8(o, APXWEB_DICTIONARY); apxweb_put_u32(o, n);
        for (guint i = 0; i < n; i++) {
            g_autoptr(JSCValue) item = jsc_value_object_get_property(v, names[i]);
            if (threw(c)) return false;
            g_autofree char *name = g_utf8_make_valid(names[i], -1);
            apxweb_put_text(o, name);
            if (!put_value(o, item, depth + 1)) return false;
        }
    }
    return true;
}
// Of bytes that apxweb_is_value() has accepted.
static JSCValue *get_value(JSCContext *c, ApxWebIn *in)
{
    unsigned tag = apxweb_u8(in);
    switch (tag) {
    case APXWEB_NULL: return jsc_value_new_null(c);
    case APXWEB_FALSE: case APXWEB_TRUE: return jsc_value_new_boolean(c, tag == APXWEB_TRUE);
    case APXWEB_NUMBER: return jsc_value_new_number(c, apxweb_f64(in));
    case APXWEB_DATE: {
        g_autoptr(JSCValue) make = jsc_context_evaluate(c, "Date", -1);
        return jsc_value_constructor_call(make, G_TYPE_DOUBLE, apxweb_f64(in), G_TYPE_NONE);
    }
    case APXWEB_TEXT_: {
        ApxWebText t = apxweb_text(in);
        g_autoptr(GBytes) b = g_bytes_new(t.p, t.n);
        return jsc_value_new_string_from_bytes(c, b);
    }
    case APXWEB_ARRAY: {
        g_autoptr(GPtrArray) items = g_ptr_array_new_with_free_func(g_object_unref);
        for (uint32_t n = apxweb_u32(in); n && !in->bad; n--) g_ptr_array_add(items, get_value(c, in));
        return jsc_value_new_array_from_garray(c, items);
    }
    case APXWEB_DICTIONARY: {
        JSCValue *d = jsc_value_new_object(c, NULL, NULL);
        for (uint32_t n = apxweb_u32(in); n && !in->bad; n--) {
            ApxWebText t = apxweb_text(in);
            g_autofree char *name = g_strndup(t.p, t.n);
            g_autoptr(JSCValue) item = get_value(c, in);
            jsc_value_object_set_property(d, name, item);
        }
        return d;
    }
    }
    return jsc_value_new_undefined(c);
}
