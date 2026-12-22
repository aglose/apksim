package fixture;

import fixture.hidden.ProtectedBase;

/**
 * A class calling a protected method of its superclass, which is in another package, on another subclass's instance:
 * play-services-wearable's {@code DataItemRef} calls {@code DataBufferRef.getString} on a {@code DataItemAssetRef}, a
 * shape javac refuses. ART asks only whether the caller is a subclass of the class that declares the method; HotSpot
 * also wants the class the call names to be the caller's own or related to it (IllegalAccessError).
 */
public class ProtectedSibling {
  /** What Item is a sibling of; R8 leaves such classes between the declaring one and both siblings. */
  public static class Middle extends ProtectedBase {
    public Middle(String value) {
      super(value);
    }
  }

  public static class Asset extends Middle {
    public Asset(String value) {
      super(value);
    }

    public String stubReadValue() {
      return "wrong";
    }
  }

  public static class Overriding extends Asset {
    public Overriding(String value) {
      super(value);
    }

    @Override protected String readValue() {
      return "overridden " + super.readValue();
    }
  }

  public static class Item extends Middle {
    public Item(String value) {
      super(value);
    }

    /** Its own override must not run for the sibling. */
    @Override protected String readValue() {
      return "Item's";
    }

    public String readSibling(Asset other) {
      // RetargetSuper makes this fixture/ProtectedSibling$Asset.readValue.
      return other.stubReadValue();
    }
  }

  /** The same from a class that shares only the declaring one with the sibling. */
  public static class Distant extends ProtectedBase {
    public Distant(String value) {
      super(value);
    }

    public String readSibling(Asset other) {
      return other.stubReadValue();
    }
  }
}
