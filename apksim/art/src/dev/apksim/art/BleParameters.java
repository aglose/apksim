package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Parameters are copied on build. Interval is in 625 microsecond units, power in dBm. */
final class BleParameters {
  static final String TYPE = "Landroid/bluetooth/le/AdvertisingSetParameters;";
  static final String BUILDER = "Landroid/bluetooth/le/AdvertisingSetParameters$Builder;";
  boolean connectable, scannable, legacy, anonymous, power, discoverable = true;
  int primary = 1, secondary = 1, interval = 160, dbm = -7;

  BleParameters() {}

  private BleParameters(BleParameters b) {
    if (b.legacy && b.anonymous) throw invalid("anonymous legacy advertising");
    if (b.legacy ? b.power || b.connectable && !b.scannable : b.connectable && (b.scannable || b.anonymous))
      throw new Vm.Thrown(new IllegalStateException("incompatible advertising parameters"));
    connectable = b.connectable;
    scannable = b.scannable;
    legacy = b.legacy;
    anonymous = b.anonymous;
    power = b.power;
    discoverable = b.discoverable;
    primary = b.primary;
    secondary = b.secondary;
    interval = b.interval;
    dbm = b.dbm;
  }

  private static Vm.Thrown invalid(String text) { return new Vm.Thrown(new IllegalArgumentException(text)); }

  static Object call(Vm vm, Obj self, String method, Object[] args) {
    if (method.equals("<init>()V")) { self.data = new BleParameters(); return null; }
    BleParameters p = (BleParameters) self.data;
    int value = args.length == 1 && args[0] instanceof Integer i ? i : 0;
    switch (method) {
      case "setConnectable(Z)" + BUILDER -> p.connectable = value != 0;
      case "setScannable(Z)" + BUILDER -> p.scannable = value != 0;
      case "setLegacyMode(Z)" + BUILDER -> p.legacy = value != 0;
      case "setAnonymous(Z)" + BUILDER -> p.anonymous = value != 0;
      case "setIncludeTxPower(Z)" + BUILDER -> p.power = value != 0;
      case "setDiscoverable(Z)" + BUILDER -> p.discoverable = value != 0;
      case "setPrimaryPhy(I)" + BUILDER -> {
        if (value != 1 && value != 3) throw invalid("invalid primary PHY");
        p.primary = value;
      }
      case "setSecondaryPhy(I)" + BUILDER -> {
        if (value < 1 || value > 3) throw invalid("invalid secondary PHY");
        p.secondary = value;
      }
      case "setInterval(I)" + BUILDER -> {
        if (value < 160 || value > 0xffffff) throw invalid("invalid advertising interval");
        p.interval = value;
      }
      case "setTxPowerLevel(I)" + BUILDER -> {
        if (value < -127 || value > 20) throw invalid("invalid TX power");
        p.dbm = value;
      }
      case "build()" + TYPE -> {
        Obj result = vm.allocate(TYPE);
        result.data = new BleParameters(p);
        return result;
      }
      case "isConnectable()Z" -> { return p.connectable ? 1 : 0; }
      case "isScannable()Z" -> { return p.scannable ? 1 : 0; }
      case "isLegacy()Z" -> { return p.legacy ? 1 : 0; }
      case "isAnonymous()Z" -> { return p.anonymous ? 1 : 0; }
      case "includeTxPower()Z" -> { return p.power ? 1 : 0; }
      case "isDiscoverable()Z" -> { return p.discoverable ? 1 : 0; }
      case "getPrimaryPhy()I" -> { return p.primary; }
      case "getSecondaryPhy()I" -> { return p.secondary; }
      case "getInterval()I" -> { return p.interval; }
      case "getTxPowerLevel()I" -> { return p.dbm; }
      default -> { return Platform.MISSING; }
    }
    return self;
  }
}
