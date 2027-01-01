package dev.apksim.art;

import dev.apksim.net.BrowserJson;
import java.util.*;

/** One scripted peripheral. GATT values and clocks belong to the scanner's lock.
 * Advertisement snapshots never reference mutable characteristic or descriptor data. */
final class BlePeripheral {
  static final UUID CCC = uuid("2902");
  String address, name;
  int rssi = -60, intervalMs = 1000, mtu = 517, latencyMs;
  Integer txPower;
  boolean connectable = true, bondable = true, advName = true;
  final List<UUID> advServiceUuids = new ArrayList<>();
  final Map<Integer, byte[]> manufacturerData = new LinkedHashMap<>();
  final Map<UUID, byte[]> serviceData = new LinkedHashMap<>();
  final List<Service> services = new ArrayList<>();

  static final class Service {
    UUID uuid;
    boolean primary = true;
    int handle;
    final List<Characteristic> characteristics = new ArrayList<>();
  }

  static final class Characteristic {
    UUID uuid;
    int properties, handle, timelineEveryMs, writes;
    byte[] value = new byte[0], lastWritten;
    final List<Descriptor> descriptors = new ArrayList<>();
    List<byte[]> timeline;
    boolean timelineLoop = true, ticking;
    long timelineStart, valueAt;
  }

  static final class Descriptor {
    UUID uuid;
    int handle;
    byte[] value = new byte[0];
  }

  static BlePeripheral preset(BleScanner.Peripheral packet, boolean heart) {
    BlePeripheral p = new BlePeripheral();
    p.address = packet.address();
    p.name = packet.name();
    p.rssi = packet.rssi();
    p.advServiceUuids.addAll(packet.data().services);
    if (heart) {
      Service hr = p.service("180D");
      Characteristic pulse = characteristic(hr, "2A37", 16, "0048");
      pulse.timelineEveryMs = 1000;
      pulse.timeline = List.of(hex("0048"), hex("004A"), hex("004C"), hex("004E"),
          hex("0050"), hex("004E"), hex("004C"), hex("004A"));
      characteristic(hr, "2A38", 2, "01");
      characteristic(hr, "2A39", 8, "");
    }
    Characteristic level = characteristic(p.service("180F"), "2A19", 2 | 16, "64");
    if (!heart) {
      level.timelineEveryMs = 60000;
      level.timelineLoop = false;
      level.timeline = List.of(hex("63"), hex("62"), hex("61"), hex("60"));
    }
    p.assignHandles();
    return p;
  }

  static List<BlePeripheral> parse(String json) {
    String spec = json == null ? "" : json.trim();
    Map<?, ?> root = BrowserJson.parseObject(spec.startsWith("[") ? "{\"peripherals\":" + spec + "}" : spec);
    List<?> values = root.containsKey("peripherals") ? list(root, "peripherals") : List.of(root);
    List<BlePeripheral> result = new ArrayList<>();
    for (Object item : values) {
      BlePeripheral p = new BlePeripheral();
      p.read(object(item));
      p.assignHandles();
      p.packet(); // Reject invalid AD structures before the caller installs any of the batch.
      result.add(p);
    }
    return result;
  }

  private void read(Map<?, ?> o) {
    address = normalizeAddress(text(o.get("address")));
    if (o.get("name") != null) name = text(o.get("name"));
    rssi = number(o, "rssi", -60);
    intervalMs = Math.max(20, number(o, "intervalMs", 1000));
    mtu = Math.max(23, Math.min(517, number(o, "mtu", 517)));
    latencyMs = Math.max(0, number(o, "latencyMs", 0));
    bondable = flag(o, "bondable", true);
    if (o.containsKey("txPower")) {
      txPower = number(o, "txPower", 0);
      if (txPower < -128 || txPower > 127) throw new IllegalArgumentException("invalid advertising TX power");
    }
    Map<?, ?> ad = child(o, "advertisement");
    connectable = flag(ad, "connectable", flag(o, "connectable", true));
    advName = flag(ad, "includeName", true);
    for (Object id : list(ad, "serviceUuids")) advServiceUuids.add(uuid(text(id)));
    child(ad, "manufacturerData").forEach((key, value) -> {
      String code = text(key).replaceFirst("^0[xX]", "");
      if (!code.matches("[0-9a-fA-F]{1,4}")) throw new IllegalArgumentException("invalid manufacturer id");
      manufacturerData.put(Integer.parseInt(code, 16), hex(text(value)));
    });
    child(ad, "serviceData").forEach((key, value) -> serviceData.put(uuid(text(key)), hex(text(value))));
    for (Object item : list(o, "services")) {
      Map<?, ?> so = object(item);
      Service s = service(text(so.get("uuid")));
      s.primary = !flag(so, "secondary", false);
      for (Object attr : list(so, "characteristics")) {
        Map<?, ?> co = object(attr);
        int properties = co.containsKey("properties") ? 0 : 2;
        for (Object property : list(co, "properties")) properties |= property(text(property));
        Characteristic c = characteristic(s, text(co.get("uuid")), properties, value(co));
        for (Object d : list(co, "descriptors")) {
          Map<?, ?> descriptor = object(d);
          descriptor(c, uuid(text(descriptor.get("uuid"))), hex(value(descriptor)));
        }
        if (co.containsKey("timeline")) {
          Map<?, ?> tl = object(co.get("timeline"));
          c.timelineEveryMs = Math.max(1, number(tl, "everyMs", 1000));
          c.timelineLoop = flag(tl, "loop", true);
          if (!tl.containsKey("values")) throw new IllegalArgumentException("missing timeline values");
          List<byte[]> values = new ArrayList<>();
          for (Object v : list(tl, "values")) values.add(hex(text(v)));
          if (!values.isEmpty()) c.timeline = values;
        }
      }
    }
  }

  private Service service(String id) {
    Service s = new Service();
    s.uuid = uuid(id);
    services.add(s);
    return s;
  }

  private static Characteristic characteristic(Service service, String id, int properties, String value) {
    Characteristic c = new Characteristic();
    c.uuid = uuid(id);
    c.properties = properties;
    c.value = hex(value);
    service.characteristics.add(c);
    return c;
  }

  private static void descriptor(Characteristic c, UUID id, byte[] value) {
    Descriptor d = new Descriptor();
    d.uuid = id;
    d.value = value;
    c.descriptors.add(d);
  }

  private void assignHandles() {
    int h = 1;
    for (Service s : services) {
      s.handle = h++;
      for (Characteristic c : s.characteristics) {
        h++; // characteristic declaration
        c.handle = h++;
        if ((c.properties & (16 | 32)) != 0 && c.descriptors.stream().noneMatch(d -> d.uuid.equals(CCC)))
          descriptor(c, CCC, new byte[2]);
        for (Descriptor d : c.descriptors) d.handle = h++;
      }
    }
    if (h > 65536) throw new IllegalArgumentException("too many GATT attributes");
  }

  Characteristic characteristic(int handle) {
    for (Service s : services) for (Characteristic c : s.characteristics) if (c.handle == handle) return c;
    return null;
  }

  Characteristic characteristic(UUID uuid) {
    for (Service s : services) for (Characteristic c : s.characteristics) if (c.uuid.equals(uuid)) return c;
    return null;
  }

  Object[] descriptor(int handle) {
    for (Service s : services) for (Characteristic c : s.characteristics)
      for (Descriptor d : c.descriptors) if (d.handle == handle) return new Object[]{c, d};
    return null;
  }

  BleScanner.Peripheral packet() {
    BleAdvertisingData data = new BleAdvertisingData();
    data.services.addAll(advServiceUuids);
    serviceData.forEach((key, value) -> data.serviceData.put(key, value.clone()));
    manufacturerData.forEach((key, value) -> data.companies.put(key, value.clone()));
    data.name = advName && name != null;
    data.power = txPower != null;
    BleParameters params = new BleParameters();
    params.connectable = connectable;
    params.scannable = connectable;
    params.legacy = true;
    params.power = data.power;
    params.interval = (int) Math.min(Integer.MAX_VALUE, intervalMs * 8L / 5);
    if (txPower != null) params.dbm = txPower;
    byte[] bytes = data.encode(true, name, params.dbm, Integer.MAX_VALUE);
    if (bytes == null) throw new IllegalArgumentException("advertising structure exceeds its one-byte length");
    if (!connectable) bytes[2] = 4;
    return new BleScanner.Peripheral(address, data.name ? name : null, rssi, data, params, 255, bytes);
  }

  private static int property(String name) {
    return switch (name.toLowerCase(Locale.ROOT).replace('_', '-')) {
      case "broadcast" -> 1;
      case "read" -> 2;
      case "write-no-response", "writewithoutresponse", "write-without-response" -> 4;
      case "write" -> 8;
      case "notify" -> 16;
      case "indicate" -> 32;
      case "signed-write" -> 64;
      default -> throw new IllegalArgumentException("unknown characteristic property");
    };
  }

  static String normalizeAddress(String address) {
    String normalized = address.trim().toUpperCase(Locale.ROOT);
    if (!Bluetooth.address(normalized)) throw new IllegalArgumentException("invalid Bluetooth address");
    return normalized;
  }

  static UUID uuid(String text) {
    String id = text.trim().replaceFirst("^0[xX]", "");
    if (id.matches("[0-9a-fA-F]{4}([0-9a-fA-F]{4})?"))
      return new UUID((Long.parseLong(id, 16) << 32) | 0x1000L, 0x800000805f9b34fbL);
    UUID uuid = UUID.fromString(id);
    if (!uuid.toString().equalsIgnoreCase(id)) throw new IllegalArgumentException("invalid UUID");
    return uuid;
  }

  static String shortName(UUID uuid) {
    long high = uuid.getMostSignificantBits();
    if (uuid.getLeastSignificantBits() == 0x800000805f9b34fbL && (high & 0xffff0000ffffffffL) == 0x1000L)
      return String.format(Locale.ROOT, "%04X", high >>> 32);
    return uuid.toString();
  }

  static byte[] hex(String text) {
    return HexFormat.of().parseHex(text.replaceAll("[\\s:-]", "").replaceFirst("^0[xX]", ""));
  }

  static String hex(byte[] bytes) { return HexFormat.of().withUpperCase().formatHex(bytes); }

  private static Map<?, ?> object(Object value) {
    if (value instanceof Map<?, ?> map) return map;
    throw new IllegalArgumentException("expected a JSON object");
  }

  private static Map<?, ?> child(Map<?, ?> map, String key) {
    return map.containsKey(key) ? object(map.get(key)) : Map.of();
  }

  private static List<?> list(Map<?, ?> map, String key) {
    if (!map.containsKey(key)) return List.of();
    if (map.get(key) instanceof List<?> values) return values;
    throw new IllegalArgumentException("expected array for " + key);
  }

  private static String text(Object value) {
    if (value instanceof String s) return s;
    throw new IllegalArgumentException("expected a string");
  }

  private static String value(Map<?, ?> map) { return map.containsKey("value") ? text(map.get("value")) : ""; }

  private static int number(Map<?, ?> map, String key, int fallback) {
    if (!map.containsKey(key)) return fallback;
    if (map.get(key) instanceof Number n && n.doubleValue() == n.intValue()) return n.intValue();
    throw new IllegalArgumentException("expected integer for " + key);
  }

  private static boolean flag(Map<?, ?> map, String key, boolean fallback) {
    if (!map.containsKey(key)) return fallback;
    if (map.get(key) instanceof Boolean b) return b;
    throw new IllegalArgumentException("expected boolean for " + key);
  }
}
