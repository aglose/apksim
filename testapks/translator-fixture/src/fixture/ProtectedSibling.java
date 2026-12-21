package fixture;

import fixture.hidden.ProtectedBase;

/**
 * Models GMS {@code play-services-wearable} {@code DataItemRef.getAssets()} calling {@code protected}
 * {@code DataBufferRef.getString(String)} on a sibling subclass {@code DataItemAssetRef} from another
 * package. ART permits it; HotSpot throws {@code IllegalAccessError} unless {@code ClassTranslator}
 * widens {@code ACC_PROTECTED} methods to {@code ACC_PUBLIC}.
 */
public class ProtectedSibling {
  public static class Asset extends ProtectedBase {
    public Asset(String value) {
      super(value);
    }

    public String stubReadValue() {
      return "wrong";
    }
  }

  public static class Item extends ProtectedBase {
    public Item(String value) {
      super(value);
    }

    public String readSibling(Asset other) {
      // RetargetSuper rewrites this to invokevirtual fixture/ProtectedSibling$Asset.readValue()Ljava/lang/String;
      return other.stubReadValue();
    }
  }
}
