// C++ in an app that never throws a C++ exception: it must load, and an Objective-C exception must pass through it.
struct Guard { int *closed; ~Guard() { ++*closed; } };
static __attribute__((noinline)) int checked(int n) { if (n < 0) throw n; return n; }
extern "C" int cxx_quiet(int n) {
  try { return checked(n) + 1; } catch (int e) { return e; } catch (...) { return -1; }
}
extern "C" void cxx_through(void (*fn)(void), int *closed) {
  Guard g{closed};
  fn();
}
