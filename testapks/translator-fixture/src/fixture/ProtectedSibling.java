package fixture;

import fixture.hidden.ProtectedBase;

/**
 * A class calling a protected method of its superclass, which is in another package, on another subclass's instance:
 * play-services-wearable's {@code DataItemRef} calls {@code DataBufferRef.getString} on a {@code DataItemAssetRef}, a
 * shape javac refuses. ART asks only whether the caller is a subclass of the class that declares the method; HotSpot
 * also wants the class the call names to be the caller's own or related to it (IllegalAccessError). Likewise a protected
 * field: play-services-measurement's {@code zzgv} reads {@code zzjk.zzs} of a {@code zzgw}. Only the D8 build has the fields so: R8 names the
 * declaring class in each access.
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

    /** What RetargetSuper turns into ProtectedBase's note and count. */
    public String stubNote = "wrong";
    public long stubCount = -1;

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

    /** Reads and writes both fields, one of them two registers wide. */
    public String fieldsOfSibling(Asset other) {
      String before = other.stubNote + " " + other.stubCount;
      other.stubNote = "changed";
      other.stubCount += 1L << 40;
      return before + ", " + other.stubNote + " " + other.stubCount;
    }
  }

  /** Not public, so {@code fixture.hidden.Neighbour}, a subclass of a subclass, may not name it. */
  static class Unnamed extends ProtectedBase {
    Unnamed(String value) {
      super(value);
    }
  }

  public static class Left extends Unnamed {
    public Left(String value) {
      super(value);
    }
  }

  public static class Right extends Unnamed {
    public Right(String value) {
      super(value);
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

    /** Reads and writes both fields, one of them two registers wide. */
    public String fieldsOfSibling(Asset other) {
      String before = other.stubNote + " " + other.stubCount;
      other.stubNote = "changed";
      other.stubCount += 1L << 40;
      return before + ", " + other.stubNote + " " + other.stubCount;
    }
  }
}
