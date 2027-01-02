// The C++ dylib that CxxCheck.app brings along: what crosses the border between two images and libc++.
#pragma once
#include <functional>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>
#define LIB __attribute__((visibility("default")))

struct LIB Named { virtual ~Named(); virtual std::string name() const = 0; };
struct LIB Shape { virtual ~Shape(); virtual double area() const = 0; };
struct LIB Circle : Shape, virtual Named {
  double r;
  explicit Circle(double r) : r(r) {}
  ~Circle() override;
  double area() const override;
  std::string name() const override;
};
struct LIB LibError : std::runtime_error { int code; LibError(int code, const std::string &what); ~LibError() override; };

LIB std::unique_ptr<Shape> lib_circle(double r);
LIB std::string lib_join(const std::string &a, std::string b, std::string &also);
LIB int lib_apply(const std::function<int(int)> &f, int x);
LIB std::shared_ptr<std::vector<std::string>> lib_shared();
LIB void lib_throw(const std::string &what);
// Calls fn below frames with destructors, which count into `closed`: catch (...) and rethrow, or neither.
LIB void lib_through(void (*fn)(), int &closed, bool rethrow);
LIB const char *lib_swallow(void (*fn)());  // what catch (...) and std::current_exception made of it
LIB std::vector<const char *> &lib_order();  // who was constructed, in turn
struct LIB Announced { const char *who; explicit Announced(const char *who); ~Announced(); };
