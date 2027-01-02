// Only this dependency has a constructor. Its side effect must be visible to the parent.
static volatile int offset;
__attribute__((constructor)) static void init(void) { offset = 5; }

int adjust(int reading) { return reading * 3 + offset; }
