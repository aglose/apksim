// The runner's side alone, for hostile.py: client_test PROGRAM [ARGUMENT...]. It opens a view, does what a runner does with every message, and prints
// how it ended. Built with sanitizers.
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "../client.h"
int main(int argc, char **argv)
{
    static ApxWebClient c;
    ApxWebPictures p = { .fd = -1 };
    const char *none[] = { NULL }, *schemes[] = { "app", NULL };
    if (argc < 2) return 64;
    bool quits = argc > 2 && !strcmp(argv[2], "quit"), flood = argc > 2 && (!strcmp(argv[2], "deaf") || !strcmp(argv[2], "tidies"));
    unsigned long messages = 0, frames = 0, sum = 0;
    if (apxweb_start(&c, argv[1], (const char *const *)argv + 2, "test", none, schemes, -1, 3)) {
        ApxWebMessage m;
        ApxWebOut o = apxweb_begin(APXWEB_OPEN, 1, 0);
        apxweb_put_u32(&o, 0);
        apxweb_send(&c, &o, -1);
        apxweb_size(&c, 1, &p, 40, 30, 2);
        static const char text[] = "<body style='margin:0;background:rgb(0,0,200)'>";
        o = apxweb_begin(APXWEB_LOAD_DATA, 1, 0);
        apxweb_put_bytes(&o, text, sizeof text - 1); apxweb_put_text(&o, "text/html"); apxweb_put_text(&o, "utf-8"); apxweb_put_text(&o, "https://a.test/");
        apxweb_send(&c, &o, -1);
        while (flood && c.state == APXWEB_RUNS) {
            static uint8_t page[1 << 20];
            o = apxweb_begin(APXWEB_DATA, 0, 1); apxweb_put_bytes(&o, page, sizeof page); apxweb_send(&c, &o, -1);
        }
        apxweb_ping(&c);
        bool answered = false;
        for (int got; (got = apxweb_receive(&c, &m, 2)) >= 0;) {
            if (!got) { if (quits) break; if (!answered) { apxweb_kill(&c, APXWEB_HANGS, "no PONG"); break; } answered = false; apxweb_ping(&c); continue; }
            messages++;
            if (m.op == APXWEB_PONG && m.id == c.pings) answered = true;
            if (m.op == APXWEB_POLICY) { o = apxweb_begin(APXWEB_DECIDE, 1, m.id); apxweb_put_u32(&o, 1); apxweb_put_u32(&o, 0); apxweb_send(&c, &o, -1); }
            ApxWebFrame f;
            if (m.op == APXWEB_FRAME && apxweb_frame(&c, &p, &m, &f)) {
                frames++;
                for (uint32_t y = f.y; y < f.y + f.height; y++) for (uint32_t x = f.x; x < f.x + f.width; x++) sum += f.pixels[(y * p.width + x) * 4];      // blue
            }
        }
    }
    ApxWebState s = c.state;
    apxweb_stop(&c, 2);
    if (s == APXWEB_RUNS) s = c.state;
    apxweb_pictures_free(&p);
    static const char *const names[] = { "runs", "not started", "other api", "hostile", "hangs", "crashed", "quit" };
    printf("%s: %s [%s, %lu messages, %lu frames, %lu]\n", names[s], c.why, c.version, messages, frames, sum);
    return 0;
}
