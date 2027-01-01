package fixture;

public class Checks {
  static class Base {}
  static final class Leaf extends Base { int value() { return 42; } }
  static final class Worker extends Thread { Worker(String name) { super(name); } }
  static final class Args extends Normal {
    Args(String s, int n) { super(s, n); }
  }
  static final class Child extends Normal {}
  static class Normal {
    int value;
    Normal(String s, int n) { value = s.length() + n; }
    Normal() { value = 7; }
  }

  public static String run() {
    if (new Leaf().value() != 42) return "elided constructor";
    if (!new Worker("test").getName().equals("test")) return "platform constructor";
    if (new Args("ab", 3).value != 5) return "forwarded arguments";
    if (new Child().value != 7) return "ancestor constructor";
    if (new Normal().value != 7) return "declared constructor";
    return "";
  }

  public static void main(String[] args) {
    System.out.println("result: [" + run() + "]");
  }
}
