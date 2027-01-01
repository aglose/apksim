// C++ and Objective-C++: libc++ and libc++abi (build.py cxx) with an app and a dylib of its own (CxxLib.cpp), exceptions of
// both languages through each other's code, C++ instance variables, static objects and exit handlers.
#include <charconv>
#include <algorithm>
#include <any>
#include <atomic>
#include <chrono>
#include <complex>
#include <condition_variable>
#include <deque>
#include <filesystem>
#include <format>
#include <fstream>
#include <future>
#include <iomanip>
#include <iostream>
#include <list>
#include <locale>
#include <map>
#include <mutex>
#include <numeric>
#include <optional>
#include <random>
#include <regex>
#include <set>
#include <shared_mutex>
#include <sstream>
#include <thread>
#include <unordered_map>
#include <variant>
#include <cxxabi.h>
#include <mach-o/dyld.h>
#include "CxxLib.h"
#include "Check.h"
using namespace std::string_literals;

__attribute__((objc_exception)) @interface NSException : NSObject
+ (NSException *)exceptionWithName:(NSString *)n reason:(NSString *)r;
- (NSString *)name; - (NSString *)reason;
@end
@interface OtherException : NSException @end
@implementation OtherException @end
static int exceptions_made, exceptions_freed;
@interface Counting : NSException @end
@implementation Counting
- (instancetype)init { exceptions_made++; return [super init]; }
- (void)dealloc { exceptions_freed++; }
@end

// ---- operator new of the app's: libc++ must use it as well, or one side frees what the other allocated ----
static std::atomic<long> live;
static bool bad_delete;
static void *tagged(size_t n, size_t align) {
  size_t head = align < 16 ? 16 : align;
  char *p = (char *)aligned_alloc(head, (n + head + head - 1) & ~(head - 1));
  if (!p) throw std::bad_alloc();
  memcpy(p + head - 8, "APXTAGGD", 8);
  live++;
  return p + head;
}
static void untag(void *p, size_t align) {
  if (!p) return;
  if (memcmp((char *)p - 8, "APXTAGGD", 8)) { bad_delete = true; return; }
  memset((char *)p - 8, 0, 8);
  live--;
  free((char *)p - (align < 16 ? 16 : align));
}
void *operator new(size_t n) { return tagged(n, 16); }
void *operator new(size_t n, std::align_val_t a) { return tagged(n, (size_t)a); }
void operator delete(void *p) noexcept { untag(p, 16); }
void operator delete(void *p, size_t) noexcept { untag(p, 16); }
void operator delete(void *p, std::align_val_t a) noexcept { untag(p, (size_t)a); }
void operator delete(void *p, size_t, std::align_val_t a) noexcept { untag(p, (size_t)a); }

// ---- Static objects ----
static Announced first_static("app static 1");
static int constructor_saw;
__attribute__((constructor)) static void constructed(void) { constructor_saw = (int)lib_order().size(); }
static Announced second_static("app static 2");
static std::map<std::string, int> static_map = {{"one", 1}, {"two", 2}};
inline Announced shared_inline("inline variable");

struct Slow {
  static inline std::atomic<int> made;
  Slow() { std::this_thread::sleep_for(std::chrono::milliseconds(20)); made++; }
};
static Slow &slow(void) { static Slow s; return s; }
static int fragile(bool fail) { static int v = fail ? throw 5 : 7; return v; }
static void statics(void) {
  auto &o = lib_order();
  CHECK(o.size() == 4 && o[0] == "lib static"s && o[1] == "inline variable"s && o[2] == "app static 1"s && o[3] == "app static 2"s);
  CHECK(constructor_saw >= 1);  // the library's
  CHECK(static_map.at("two") == 2);
  std::vector<std::thread> t;
  std::atomic<Slow *> seen{nullptr};
  std::atomic<int> same{0};
  for (int i = 0; i < 8; i++) t.emplace_back([&] { Slow *s = &slow(), *none = nullptr; if (seen.compare_exchange_strong(none, s) || none == s) same++; });
  for (auto &x : t) x.join();
  CHECK(Slow::made == 1 && same == 8);
  int caught = 0;
  try { fragile(true); } catch (int e) { caught = e; }  // the next call tries again
  CHECK(caught == 5 && fragile(false) == 7 && fragile(true) == 7);
}

// ---- Strings, containers, algorithms ----
static void strings(void) {
  // Apple's arm64 layout: the characters first, the length in the last byte. to_string is code of libc++'s.
  std::string s = "abc", made = std::to_string(1234567);
  auto byte = [](const std::string &x, int i) { return ((const unsigned char *)&x)[i]; };
  CHECK(sizeof s == 24 && byte(s, 0) == 'a' && byte(s, 23) == 3 && byte(made, 0) == '1' && byte(made, 23) == 7 && s.capacity() == 22);
  std::string also = "=", big(1000, 'y'), r = lib_join("left", "right", also);
  CHECK(r == "left/right" && also == "=+++++++++" && byte(r, 0) == 'l');
  r = lib_join(big, big, also);
  CHECK(r.size() == 2001 && r[1000] == '/' && also.size() == 2010 && r.find('/', 1001) == std::string::npos);
  r.replace(0, 1000, "z").erase(5).append(3, '!').resize(6);
  CHECK(r == "z/yyy!" && r.substr(1, 2) == "/y" && r < "zz" && r.compare("z/yyy!") == 0);
  std::wstring w = L"gr\u00fc\u00dfe";
  w += std::to_wstring(-42);
  CHECK(w == L"gr\u00fc\u00dfe-42" && std::u16string(u"\U0001F600").size() == 2 && std::to_wstring(2.5) == L"2.500000");
  CHECK(std::stoi("  -17x") == -17 && std::stoul("ff", nullptr, 16) == 255 && std::stod("1e3") == 1000 && std::stold("0.25") == 0.25L);
  static_assert(sizeof(long double) == 8 && sizeof(wchar_t) == 4);
  CHECK(std::hash<std::string>()("a") == std::hash<std::string_view>()("a"));
}
static void containers(void) {
  std::vector<std::string> v;
  for (int i = 0; i < 1000; i++) v.push_back("item " + std::to_string(i));
  v.insert(v.begin() + 3, "new");
  v.erase(v.begin());
  CHECK(v.size() == 1000 && v[2] == "new" && v.back() == "item 999");
  std::map<std::string, std::vector<int>> m;
  std::unordered_map<std::string, int> u;
  for (int i = 0; i < 1000; i++) { m[v[i].substr(0, 6)].push_back(i); u[v[i]] = i; }
  CHECK(m.size() == 10 && m.begin()->first == "item 1" && u.size() == 1000 && u["item 500"] == 500 && !u.count("item 0"));
  std::set<int> s = {5, 1, 3, 1};
  std::deque<int> d(s.begin(), s.end());
  std::list<int> l(d.rbegin(), d.rend());
  d.push_front(9);
  CHECK(s.size() == 3 && l.front() == 5 && d == std::deque<int>({9, 1, 3, 5}));
  std::vector<int> n(200000);
  std::mt19937 gen(1);
  CHECK(gen() == 1791095845u);
  for (int &x : n) x = (int)gen();
  std::vector<int> stable = n;
  std::sort(n.begin(), n.end());
  std::stable_sort(stable.begin(), stable.end());
  CHECK(std::is_sorted(n.begin(), n.end()) && n == stable && std::binary_search(n.begin(), n.end(), n[777]));
  std::iota(n.begin(), n.end(), 1);
  CHECK(std::accumulate(n.begin(), n.end(), 0ll) == 20000100000ll);
  std::optional<std::string> o;
  std::variant<int, std::string> var = "text"s;
  std::any any = 2.5;
  CHECK(!o && std::get<std::string>(var) == "text" && std::any_cast<double>(any) == 2.5);
  int wrong = 0;
  try { (void)std::get<int>(var); } catch (const std::bad_variant_access &) { wrong++; }
  try { (void)std::any_cast<int>(any); } catch (const std::bad_cast &) { wrong++; }
  try { (void)o.value(); } catch (const std::bad_optional_access &) { wrong++; }
  try { (void)v.at(5000); } catch (const std::out_of_range &e) { wrong += e.what() == "vector"s; }
  CHECK(wrong == 4);
  CHECK(std::random_device()() != std::random_device()() || std::random_device()() != 0);
}

// ---- Streams, numbers, regular expressions ----
static void streams(void) {
  std::ostringstream o;
  o << 42 << ' ' << 2.5 << ' ' << std::hex << 255 << std::dec << ' ' << std::setw(6) << std::setfill('.') << 7 << ' ' << std::fixed
    << std::setprecision(3) << 3.14159 << ' ' << std::boolalpha << true << ' ' << 1.5L << ' ' << (const void *)0x10 << ' ' << std::scientific << 12345.678;
  CHECK(o.str() == "42 2.5 ff .....7 3.142 true 1.500 0x10 1.235e+04");
  std::istringstream in("12 3.75 word 0x1f\nsecond line\n99999999999999999999");
  int i, h; double d; std::string w, line;
  in >> i >> d >> w >> std::hex >> h >> std::dec;
  std::getline(in, line);
  std::getline(in, line);
  CHECK(i == 12 && d == 3.75 && w == "word" && h == 31 && line == "second line");
  long over = 0;
  in >> over;
  CHECK(in.fail() && over == std::numeric_limits<long>::max());
  std::wostringstream wide;
  wide << L"w" << 1.25 << std::put_time(std::gmtime(&(const time_t &)(time_t)0), L"%Y-%m-%d");
  CHECK(wide.str() == L"w1.251970-01-01");
  std::cout << "cout says " << 7 << std::endl;
  std::wcout << L"wcout says " << 8 << std::endl;
  std::cerr << "cerr says " << 9 << "\n";
  std::ostringstream c;
  c << std::complex<double>(1, -2) << " " << std::put_money(1234.0L);
  CHECK(c.str() == "(1,-2) 1234");
  // Digits that read back as the same number, whatever the locale.
  char b[64];
  auto text = [&](auto v) { return std::string(b, std::to_chars(b, b + sizeof b, v).ptr); };
  CHECK(text(0.1) == "0.1" && text(1e300) == "1e+300" && text(1.0f / 3) == "0.33333334" && text(-0.0) == "-0" && text(5e-324) == "5e-324" && text(1ull << 63) == "9223372036854775808");
  int parsed = 0;
  std::string_view digits = "123abc";
  CHECK(std::from_chars(digits.begin(), digits.end(), parsed).ptr == digits.begin() + 3 && parsed == 123);
  CHECK(std::format("{:>6}|{:#x}|{:.2f}|{}", "ab", 255, 2.0 / 3, true) == "    ab|0xff|0.67|true");
  // Another locale: its characters, and a thousands separator of our own.
  struct Dots : std::numpunct<char> { char do_thousands_sep() const override { return '.'; } std::string do_grouping() const override { return "\3"; } };
  std::ostringstream g;
  g.imbue(std::locale(std::locale::classic(), new Dots));
  g << 1234567;
  std::locale utf8("C.UTF-8");
  CHECK(g.str() == "1.234.567" && std::toupper(L'\u00e9', utf8) == L'\u00c9' && std::isalpha(L'\u00e9', utf8) && !std::isalpha(L'\u00e9', std::locale::classic()));
  int named = 0;
  try { std::locale("xx_NONE"); } catch (const std::runtime_error &) { named = 1; }
  CHECK(named);
  std::regex re(R"((\w+)@(\w+)\.com)");
  std::smatch match;
  std::string mail = "write to someone@example.com, now";
  CHECK(std::regex_search(mail, match, re) && match[1] == "someone" && match[2] == "example" && std::regex_replace(mail, re, "$2") == "write to example, now");
  CHECK(std::regex_match("AbC", std::regex("[a-c]+", std::regex::icase)) && !std::regex_match("abd", std::regex("[a-c]+")));
  CHECK(std::regex_match("a1 ", std::regex("[[:alpha:]][[:digit:]][[:space:]]")));
  try { std::regex("(unclosed"); CHECK(false); } catch (const std::regex_error &e) { CHECK(e.code() == std::regex_constants::error_paren); }
}
static void files(void) {
  namespace fs = std::filesystem;
  fs::path dir = fs::temp_directory_path() / "cxxcheck";
  fs::remove_all(dir);
  CHECK(fs::create_directories(dir / "a" / "b") && fs::is_directory(dir / "a"));
  { std::ofstream f(dir / "a" / "text"); f << "line 1\nline 2\n"; }
  std::ifstream f(dir / "a" / "text");
  std::string all((std::istreambuf_iterator<char>(f)), {});
  CHECK(all == "line 1\nline 2\n" && fs::file_size(dir / "a" / "text") == 14 && !std::ifstream(dir / "none"));
  fs::copy_file(dir / "a" / "text", dir / "copy");
  fs::permissions(dir / "copy", fs::perms::owner_read);
  fs::last_write_time(dir / "copy", fs::file_time_type(std::chrono::seconds(1000000000)));
  CHECK(fs::file_size(dir / "copy") == 14 && fs::last_write_time(dir / "copy").time_since_epoch() == std::chrono::seconds(1000000000));
  CHECK((fs::status(dir / "copy").permissions() & fs::perms::all) == fs::perms::owner_read);
  fs::create_symlink("copy", dir / "link");
  CHECK(fs::read_symlink(dir / "link") == "copy" && fs::equivalent(dir / "link", dir / "copy") && fs::canonical(dir / "link").filename() == "copy");
  std::set<std::string> found;
  for (auto &e : fs::recursive_directory_iterator(dir)) found.insert(e.path().lexically_relative(dir).string() + (e.is_directory() ? "/" : ""));
  CHECK(found == std::set<std::string>({"a/", "a/b/", "a/text", "copy", "link"}));
  CHECK(fs::space(dir).capacity > fs::space(dir).available && fs::space(dir).available > 0);
  std::error_code ec;
  fs::file_size(dir / "none", ec);
  CHECK(ec == std::errc::no_such_file_or_directory && ec.value() == 2);
  int thrown = 0;
  try { fs::rename(dir / "none", dir / "x"); } catch (const fs::filesystem_error &e) { thrown = e.path1() == dir / "none" && std::string(e.what()).find("No such file") != std::string::npos; }
  CHECK(thrown && fs::remove_all(dir) == 6 && !fs::exists(dir));
}

// ---- Threads ----
static std::atomic<int> tls_made, tls_gone;
static std::vector<int> tls_order;
struct PerThread { int id; std::string text; explicit PerThread(int id) : id(id), text(50, 'x') { tls_made++; } ~PerThread() { tls_gone++; if (text.size() == 50) tls_order.push_back(id); } };
static thread_local PerThread tls_one(1), tls_two(2);
static thread_local int tls_plain = 5;
static void threads(void) {
  auto p = std::make_shared<std::string>("shared");
  std::weak_ptr<std::string> weak = p;
  std::vector<std::thread> t;
  std::mutex m;
  std::condition_variable cv;
  int turn = 0, sum = 0;
  for (int i = 0; i < 8; i++)
    t.emplace_back([&, i, p] {
      for (int k = 0; k < 2000; k++) { auto copy = p; auto other = weak.lock(); if (copy != other) abort(); }
      std::unique_lock lock(m);
      cv.wait(lock, [&] { return turn == i; });
      turn++;
      sum += i;
      cv.notify_all();
    });
  for (auto &x : t) x.join();
  CHECK(sum == 28 && turn == 8 && p.use_count() == 1);
  p.reset();
  std::unique_lock lock(m);
  auto before = std::chrono::steady_clock::now();
  CHECK(cv.wait_for(lock, std::chrono::milliseconds(30), [] { return false; }) == false);
  auto took = std::chrono::steady_clock::now() - before;
  CHECK(took >= std::chrono::milliseconds(29) && took < std::chrono::seconds(5));
  auto f = std::async(std::launch::async, [](int x) { return x * 2; }, 21);
  auto g = std::async(std::launch::async, []() -> int { lib_throw("from another thread"); return 0; });
  std::string what;
  CHECK(f.get() == 42);
  try { g.get(); } catch (const LibError &e) { what = e.what(); }
  CHECK(what == "from another thread");
  std::once_flag once;
  int ran = 0;
  for (int i = 0; i < 3; i++) std::call_once(once, [&] { ran++; });
  std::shared_mutex rw;
  std::recursive_mutex rec;
  { std::shared_lock a(rw), b(rw); std::scoped_lock c(rec); std::scoped_lock d(rec); CHECK(!rw.try_lock()); }
  CHECK(ran == 1 && rw.try_lock());
  rw.unlock();
  std::atomic<int> flag{0};
  std::thread waiter([&] { flag.wait(0); flag = 2; flag.notify_all(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(10));
  flag = 1;
  flag.notify_one();
  waiter.join();
  CHECK(flag == 2 && std::this_thread::get_id() != std::thread::id() && std::thread::hardware_concurrency() > 0);
  int made = tls_made, gone = tls_gone;
  tls_order.clear();
  std::thread([] { tls_plain++; if (tls_one.id + tls_two.id != 3 || tls_plain != 6) abort(); }).join();
  CHECK(tls_made - made == 2 && tls_gone - gone == 2 && tls_order == std::vector<int>({2, 1}) && tls_plain == 5);
  dispatch_group_t group = dispatch_group_create();
  __block std::string blocked = "a string that a block changes, on the heap";
  dispatch_group_async(group, dispatch_get_global_queue(0, 0), ^{ blocked += "!"; });
  dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
  CHECK(blocked.back() == '!');
}

// ---- Exceptions ----
static int closed;
struct Closer { ~Closer() { closed++; } };
struct Base1 { virtual ~Base1() = default; int a = 1; };
struct Base2 { virtual ~Base2() = default; int b = 2; };
struct Both : Base1, Base2 {};
static void throw_both(void) { throw Both(); }
static void throw_int(void) { throw 5; }
static void throw_lib(void) { lib_throw("a reason that is too long for the string object itself"); }
static NSException *__weak last;
static void throw_objc(void) {
  NSException *e = [Counting exceptionWithName:@"Name" reason:@"because"];
  last = e;
  @throw e;
}
@interface Thrower : NSObject
- (void)call:(void (*)(void))fn;
@end
@implementation Thrower
- (void)call:(void (*)(void))fn {
  Closer c;
  @synchronized(self) {
    @autoreleasepool {
      @try { fn(); } @finally { closed += 100; }
    }
  }
}
@end
static void cxx_exceptions(void) {
  int got = 0;
  try { throw_both(); } catch (const Base2 &b) { got = b.b; }
  CHECK(got == 2);
  try { try { throw_int(); } catch (long) { got = -1; } } catch (int e) { got = e; }
  CHECK(got == 5);
  Both both;
  try { throw (Base1 *)&both; } catch (Both *) { got = -1; } catch (const Base1 *b) { got = b->a; }
  CHECK(got == 1);
  std::string what;
  try { throw_lib(); } catch (const std::exception &e) { what = e.what(); got = dynamic_cast<const LibError &>(e).code; }
  CHECK(got == 42 && what == "a reason that is too long for the string object itself");
  try { (void)std::stoi("none"); } catch (const std::invalid_argument &e) { what = e.what(); }
  CHECK(what == "stoi: no conversion");
  try { std::string(10, 'x').substr(11); } catch (const std::logic_error &e) { what = typeid(e).name(); }
  CHECK(what == "St12out_of_range");
  volatile size_t huge = (size_t)1 << 62;
  try { ::operator delete(::operator new(huge)); } catch (const std::bad_alloc &) { got = 9; }
  CHECK(got == 9);
  try { try { throw_lib(); } catch (...) { std::throw_with_nested(std::runtime_error("outer")); } }
  catch (const std::exception &e) { try { std::rethrow_if_nested(e); } catch (const LibError &in) { got = in.code + (e.what() == "outer"s); } }
  CHECK(got == 43 && std::uncaught_exceptions() == 0 && !std::current_exception());
  std::exception_ptr kept;
  try { throw_lib(); } catch (...) { kept = std::current_exception(); }
  for (int i = 0; i < 2; i++) try { std::rethrow_exception(kept); } catch (LibError &e) { got = e.code += 1; }
  CHECK(got == 44);
  closed = 0;
  try { lib_through(throw_int, closed, false); } catch (int) { closed += 1000; }
  CHECK(closed == 1002);
  try { lib_through(throw_int, closed, true); } catch (int) { closed += 1000; }
  CHECK(closed == 2014);
  got = 0;
  for (int i = 0; i < 20000; i++) try { if (i & 1) throw i; lib_through(throw_lib, got, false); } catch (int k) { got += k == i; } catch (LibError &) { got++; }
  CHECK(got == 40000);
  CHECK(lib_swallow(throw_int) == "int"s && lib_swallow(throw_lib) == "std::exception"s && lib_swallow(throw_both) == "something"s);
}
static void mixed_exceptions(void) {
  // C++ through Objective-C.
  Thrower *t = [Thrower new];
  int got = 0;
  closed = 0;
  try { [t call:throw_lib]; } catch (const LibError &e) { got = e.code; }
  CHECK(got == 42 && closed == 101);
  const char *who = "";
  @try { @try { throw_int(); } @catch (NSException *e) { who = "NSException"; } @catch (id e) { who = "id"; } @finally { closed++; } } @catch (...) { who = "..."; }
  CHECK(who == "..."s && closed == 102);
  try { @try { throw_lib(); } @catch (...) { got = 0; @throw; } } catch (const std::exception &e) { got = (int)strlen(e.what()); }
  CHECK(got == 54);
  // Objective-C through C++.
  closed = 0;
  NSException *same = nil;
  @try { lib_through(throw_objc, closed, true); } @catch (OtherException *e) { closed = -1; } @catch (NSException *e) { same = e; }
  CHECK(closed == 12 && same && same == last && same.reason.length == 7);
  same = nil;
  @try { lib_through(throw_objc, closed, false); } @catch (id e) { same = e; }
  CHECK(closed == 14 && same == last);
  same = nil;
  CHECK(lib_swallow(throw_objc) == "something"s);
  // Handlers of both kinds in one function, and C++ syntax with Objective-C types.
  for (int i = 0; i < 3; i++) {
    int cxx = 0, objc = 0;
    try {
      @try { if (i == 0) throw_objc(); else if (i == 1) throw_lib(); else throw_int(); }
      @catch (NSException *e) { objc = 1; }
    } catch (const std::exception &) { cxx = 1; } catch (...) { cxx = 2; }
    CHECK(objc == (i == 0) && cxx == i);
  }
  try { throw_objc(); } catch (OtherException *) { got = 1; } catch (NSException *e) { got = e == last ? 2 : 3; }
  CHECK(got == 2);
  try { throw_objc(); } catch (const std::exception &) { got = 3; } catch (id e) { got = e == last ? 4 : 5; }
  CHECK(got == 4);
  // Kept and thrown again by another thread.
  std::exception_ptr kept;
  try { throw_objc(); } catch (...) { kept = std::current_exception(); }
  CHECK(kept && last);
  std::thread([&] { @try { std::rethrow_exception(kept); } @catch (NSException *e) { got = e == last ? 6 : 7; } }).join();
  kept = nullptr;
  CHECK(got == 6);
  // Thrown while the other kind is being handled.
  try { throw_int(); } catch (int outer) {
    @try { throw_objc(); } @catch (NSException *e) { got = outer; try { throw; } catch (...) { got += 10; } }
    try { throw; } catch (int again) { got += again; }
  }
  CHECK(got == 20 && !std::current_exception());
  @try { throw_objc(); } @catch (NSException *e) { try { throw_lib(); } catch (LibError &x) { got = x.code; } @try { @throw; } @catch (NSException *f) { got += f == e; } }
  CHECK(got == 43);
}
static void rtti(void) {
  struct Local : Circle { using Circle::Circle; };
  auto shape = lib_circle(2);
  Circle *c = dynamic_cast<Circle *>(shape.get());
  Named *n = dynamic_cast<Named *>(shape.get());
  Local local(1);
  Shape *up = &local;
  CHECK(c && n && c->area() == 12 && n->name() == "circle" && dynamic_cast<Shape *>(n) == shape.get() && !dynamic_cast<Local *>(shape.get()) && dynamic_cast<Local *>(up) == &local);
  Shape &made = *shape;
  CHECK(typeid(made) == typeid(Circle) && typeid(*up) != typeid(Circle) && typeid(made).name() == "6Circle"s && dynamic_cast<void *>(n) == c);
  int bad = 0;
  try { (void)dynamic_cast<Local &>(*shape); } catch (const std::bad_cast &) { bad = 1; }
  int status = -1;
  char *readable = abi::__cxa_demangle(typeid(std::vector<int>).name(), nullptr, nullptr, &status);
  CHECK(bad && !status && readable == "std::__1::vector<int, std::__1::allocator<int>>"s);
  free(readable);
  int plus = 10;
  std::function<int(int)> f = [&plus](int x) { return x + plus; };
  CHECK(lib_apply(f, 1) == 21 && lib_apply([big = std::string(100, 'c')](int x) { return x + (int)big.size(); }, 1) == 201);
  auto shared = lib_shared();
  CHECK(shared.use_count() == 1 && (*shared)[1].size() == 49);
  CHECK(std::make_error_code(std::errc::timed_out).value() == 60 && std::generic_category().message(2) == "No such file or directory");
}

// ---- C++ instance variables ----
static int counted;
struct Counted { int v = 7; Counted() { counted++; } Counted(const Counted &o) : v(o.v) { counted++; } ~Counted() { counted--; } };
@interface Holder : NSObject { @public std::string text; std::vector<Counted> many; Counted one; alignas(16) long wide; }
@property(nonatomic) std::shared_ptr<Counted> shared;
@end
@implementation Holder @end
@interface SubHolder : Holder { @public std::unique_ptr<Counted> own; std::mutex lock; } @end
@implementation SubHolder
- (instancetype)init { if ((self = [super init])) { own = std::make_unique<Counted>(); many.resize(3); text.assign(100, 't'); } return self; }
@end
static void ivars(void) {
  @autoreleasepool {
    Holder *h = [Holder new];
    CHECK(counted == 1 && h->one.v == 7 && h->text.empty() && !h.shared && !((uintptr_t)&h->wide & 15));
    SubHolder *s = [SubHolder new];
    s.shared = std::make_shared<Counted>();
    h.shared = s.shared;
    std::lock_guard lock(s->lock);
    CHECK(counted == 7 && s->text.size() == 100 && s->many.size() == 3 && h.shared.use_count() == 3);
  }
  CHECK(counted == 0);
}

// ---- dyld ----
static std::vector<const mach_header *> told;
static void images(void) {
  _dyld_register_func_for_add_image([](const mach_header *h, intptr_t slide) { told.push_back(h); });
  uint32_t n = _dyld_image_count();
  CHECK(n >= 4 && told.size() == n && _dyld_get_image_header(0)->filetype == 2 && _dyld_get_image_header(0)->magic == 0xfeedfacf);
  std::set<std::string> names;
  bool agree = true;
  for (uint32_t i = 0; i < n; i++) {
    std::string name = _dyld_get_image_name(i);
    names.insert(name.substr(name.rfind('/') + 1));
    agree &= _dyld_get_image_header(i) == told[i];
  }
  CHECK(agree && names.count("CxxCheck") && names.count("CxxLib.dylib") && names.count("libc++.1.dylib") && !_dyld_get_image_name(n) && !_dyld_get_image_header(n));
  extern const mach_header mine __asm__("___dso_handle");
  CHECK(&mine == _dyld_get_image_header(0));
}

static void on_exit_one(void) { puts("atexit 1"); }
static void on_exit_two(void) { puts("atexit 2"); atexit([] { puts("atexit from atexit"); }); }
__attribute__((noinline)) static void must_not_throw(void) noexcept { throw_lib(); }
int main(void) {
  const char *mode = getenv("HOSTCHECK_CRASH");
  if (crash_wanted("return") || crash_wanted("exit")) {
    static thread_local Announced here("thread_local");
    CHECK(here.who);
    atexit(on_exit_one);
    atexit(on_exit_two);
    if (*mode == 'e') std::thread([] { exit(3); }).join();
    return 3;
  }
  if (crash_wanted("throw")) lib_through(throw_lib, closed, false);
  if (crash_wanted("throw-int")) lib_through(throw_int, closed, true);
  if (crash_wanted("throw-objc")) lib_through(throw_objc, closed, true);
  if (crash_wanted("noexcept")) try { must_not_throw(); } catch (...) { puts("caught"); }
  if (crash_wanted("queue")) dispatch_sync(dispatch_get_global_queue(0, 0), ^{ throw_lib(); });
  if (crash_wanted("thread")) std::thread(throw_lib).join();
  if (crash_wanted("handler")) { std::set_terminate([] { puts(std::current_exception() ? "own handler" : "?"); fflush(stdout); abort(); }); throw_int(); }
  if (crash_wanted("verbose")) std::__libcpp_verbose_abort("%s", "the library gives up");
  strings();
  containers();
  streams();
  files();
  threads();
  statics();
  cxx_exceptions();
  @autoreleasepool { mixed_exceptions(); }
  CHECK(exceptions_made == 9 && exceptions_freed == 9 && !last);
  rtti();
  ivars();
  images();
  CHECK(!bad_delete && live > 0);
  done();
}
