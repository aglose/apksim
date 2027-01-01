package fixture.hidden;

/** A public class with a protected method, for a subclass in another package to reach reflectively. */
public class Base {
  protected String prot() {
    return "protected";
  }
}
