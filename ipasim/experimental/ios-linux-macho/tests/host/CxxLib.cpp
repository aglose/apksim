#include "CxxLib.h"
#include <cstdio>
#include <exception>

Named::~Named() = default;
Shape::~Shape() = default;
Circle::~Circle() = default;
double Circle::area() const { return 3 * r * r; }
std::string Circle::name() const { return "circle"; }
LibError::LibError(int code, const std::string &what) : std::runtime_error(what), code(code) {}
LibError::~LibError() = default;

std::unique_ptr<Shape> lib_circle(double r) { return std::make_unique<Circle>(r); }
std::string lib_join(const std::string &a, std::string b, std::string &also) {
  also.append(a.size() + b.size(), '+');
  b.insert(0, a + "/");
  return b;
}
int lib_apply(const std::function<int(int)> &f, int x) { return f(f(x)); }
std::shared_ptr<std::vector<std::string>> lib_shared() {
  return std::make_shared<std::vector<std::string>>(std::vector<std::string>{"short", "a string that does not fit into the object itself"});
}
void lib_throw(const std::string &what) { throw LibError(42, what); }

namespace { struct Guard { int &closed; ~Guard() { closed++; } }; }
void lib_through(void (*fn)(), int &closed, bool rethrow) {
  Guard outer{closed};
  std::string keeps(100, 'x');
  if (!rethrow) { Guard inner{closed}; fn(); return; }
  try { Guard inner{closed}; fn(); } catch (...) { closed += 10; throw; }
}
const char *lib_swallow(void (*fn)()) {
  try { fn(); } catch (const std::exception &e) { return "std::exception"; } catch (int) { return "int"; }
  catch (...) { return std::current_exception() ? "something" : "something foreign"; }
  return "nothing";
}
std::vector<const char *> &lib_order() { static std::vector<const char *> order; return order; }
Announced::Announced(const char *who) : who(who) { lib_order().push_back(who); }
Announced::~Announced() { printf("~%s\n", who); }
static Announced lib_static("lib static");
