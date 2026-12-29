package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import static dev.apksim.art.BleAdvertising.*;

/** Snapshot of an advertising payload. Neither getter arrays nor the builder can mutate a scan result. */
final class BleAdvertisingData {
  static final BleAdvertisingData EMPTY = new BleAdvertisingData();
  private final Map<Integer, byte[]> companies = new LinkedHashMap<>();
  private final Map<UUID, byte[]> serviceData = new LinkedHashMap<>();
  final List<UUID> services = new ArrayList<>();
  boolean name, power;

  static BleAdvertisingData of(Object data) {
    return data == null ? EMPTY : (BleAdvertisingData) ((Obj) data).data;
  }

  static BleAdvertisingData combine(BleAdvertisingData first, BleAdvertisingData second) {
    BleAdvertisingData result = new BleAdvertisingData();
    for (BleAdvertisingData part : List.of(first, second)) {
      result.services.addAll(part.services);
      result.companies.putAll(part.companies);
      result.serviceData.putAll(part.serviceData);
      result.name |= part.name;
      result.power |= part.power;
    }
    return result;
  }

  private static int width(UUID uuid) {
    long high = uuid.getMostSignificantBits();
    if (uuid.getLeastSignificantBits() != 0x800000805f9b34fbL || (high & 0xffffffffL) != 0x1000) return 16;
    return high >>> 48 == 0 ? 2 : 4;
  }

  // Bluetooth uses little endian for UUIDs, including the 128-bit form.
  private static void write(ByteArrayOutputStream out, UUID uuid, int size) {
    long high = uuid.getMostSignificantBits();
    if (size == 16) for (int i = 0; i < 8; i++) out.write((byte) (uuid.getLeastSignificantBits() >>> (i * 8)));
    else high >>>= 32;
    for (int i = 0; i < Math.min(8, size); i++) out.write((byte) (high >>> (i * 8)));
  }

  // An individual AD length is still one byte, even in an extended packet.
  byte[] encode(boolean flags, String model, int dbm, int limit) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    if (flags) out.writeBytes(new byte[]{2, 1, 6});
    for (int width : new int[]{2, 4, 16}) {
      ByteArrayOutputStream group = new ByteArrayOutputStream();
      for (UUID uuid : services) if (width(uuid) == width) {
        if (group.size() + width > 254) return null;
        write(group, uuid, width);
      }
      if (group.size() > 0) {
        out.write(group.size() + 1);
        out.write(width == 2 ? 3 : width == 4 ? 5 : 7);
        out.writeBytes(group.toByteArray());
      }
    }
    for (var e : serviceData.entrySet()) {
      int n = width(e.getKey());
      if (e.getValue().length > 254 - n || out.size() > limit) return null;
      out.write(1 + n + e.getValue().length);
      out.write(n == 2 ? 0x16 : n == 4 ? 0x20 : 0x21);
      write(out, e.getKey(), n);
      out.writeBytes(e.getValue());
    }
    for (var e : companies.entrySet()) {
      if (e.getValue().length > 252 || out.size() > limit) return null;
      out.write(3 + e.getValue().length);
      out.write(0xff);
      out.write(e.getKey());
      out.write(e.getKey() >>> 8);
      out.writeBytes(e.getValue());
    }
    if (power) out.writeBytes(new byte[]{2, 10, (byte) dbm});
    if (name) {
      if (model.length() > 254) return null;
      byte[] text = model.getBytes(StandardCharsets.UTF_8);
      if (text.length > 254) return null;
      out.write(text.length + 1);
      out.write(9);
      out.writeBytes(text);
    }
    return out.size() > limit ? null : out.toByteArray();
  }

  private static byte[] copy(byte[] bytes) { return bytes == null ? null : bytes.clone(); }

  private static Obj parcel(Vm vm, UUID key) {
    Obj result = vm.allocate(Binders.UUID);
    result.data = key;
    return result;
  }

  Object read(Vm vm, String method, Object[] args) {
    switch (method) {
      case "getManufacturerSpecificData(I)[B" -> { return copy(companies.get(args[0])); }
      case "getServiceData(" + Binders.UUID + ")[B" -> {
        return args[0] == null ? null : copy(serviceData.get(((Obj) args[0]).data));
      }
      case "getManufacturerSpecificData()Landroid/util/SparseArray;" -> {
        Obj result = vm.construct("Landroid/util/SparseArray;");
        companies.forEach((key, value) -> vm.call(result, "put", "(ILjava/lang/Object;)V", key, value.clone()));
        return result;
      }
      case "getServiceData()Ljava/util/Map;" -> {
        Map<Obj, byte[]> result = new LinkedHashMap<>();
        serviceData.forEach((key, value) -> result.put(parcel(vm, key), value.clone()));
        return result;
      }
      default -> { return Platform.MISSING; }
    }
  }

  static Object call(Vm vm, Obj self, String method, Object[] args) {
    if (method.equals("<init>()V")) { self.data = new BleAdvertisingData(); return null; }
    BleAdvertisingData data = (BleAdvertisingData) self.data;
    switch (method) {
      case "addServiceUuid(" + Binders.UUID + ")" + DATA_BUILDER -> {
        if (args[0] == null) throw invalid("null UUID");
        data.services.add((UUID) ((Obj) args[0]).data);
      }
      case "setIncludeDeviceName(Z)" + DATA_BUILDER -> data.name = (int) args[0] != 0;
      case "setIncludeTxPowerLevel(Z)" + DATA_BUILDER -> data.power = (int) args[0] != 0;
      case "addServiceData(" + Binders.UUID + "[B)" + DATA_BUILDER -> {
        if (args[0] == null || args[1] == null) throw invalid("invalid service data");
        data.serviceData.put((UUID) ((Obj) args[0]).data, ((byte[]) args[1]).clone());
      }
      case "addManufacturerData(I[B)" + DATA_BUILDER -> {
        if ((int) args[0] < 0 || (int) args[0] > 65535 || args[1] == null) throw invalid("invalid manufacturer data");
        data.companies.put((int) args[0], ((byte[]) args[1]).clone());
      }
      case "build()" + DATA -> {
        Obj result = vm.allocate(DATA);
        result.data = combine(data, EMPTY);
        return result;
      }
      case "getIncludeDeviceName()Z" -> { return data.name ? 1 : 0; }
      case "getIncludeTxPowerLevel()Z" -> { return data.power ? 1 : 0; }
      case "getServiceUuids()Ljava/util/List;" -> { return data.services.stream().map(uuid -> parcel(vm, uuid)).toList(); }
      default -> { return data.read(vm, method, args); }
    }
    return self;
  }
}
