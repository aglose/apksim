// libFuzzer: whatever bytes come, apxweb_check() must stay inside them, and what it lets through must be readable by its format to the last byte.
#include "../protocol.h"
static void walk(ApxWebIn *in, const char *f)
{
    for (; *f; f++)
        switch (*f) {
        case 'u': case 'i': apxweb_u32(in); break;
        case 'q': apxweb_u64(in); break;
        case 'd': apxweb_f64(in); break;
        case 's': case 'b': { ApxWebText t = apxweb_text(in); volatile char last = t.n ? t.p[t.n - 1] : 0; (void)last; break; }
        case 'v': { const uint8_t *from = in->at; ApxWebIn v = { from, in->end, false }; apxweb_check_value(&v, 0); if (!apxweb_is_value(from, (size_t)(v.at - from))) abort(); in->at = v.at; break; }
        case 'L': case 'P': for (uint32_t n = apxweb_u32(in); n--;) apxweb_text(in); break;
        }
}
int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    if (!size) return 0;
    uint8_t *p = malloc(size - 1);      // of the exact size, so that a byte too far is seen
    if (size > 1) memcpy(p, data + 1, size - 1);
    ApxWebMessage m;
    bool known = false;
    char to = *data & 1 ? 'e' : 'r', way;
    for (size_t at = 0; at < size - 1;) {
        int64_t n = apxweb_check(p + at, size - 1 - at, to, &m, &known);
        if (n <= 0) break;
        if ((size_t)n > size - 1 - at) abort();
        if (known) { walk(&m.in, apxweb_format(m.op, &way)); if (m.in.bad || m.in.at != m.in.end) abort(); }
        at += (size_t)n;
    }
    free(p);
    return 0;
}
