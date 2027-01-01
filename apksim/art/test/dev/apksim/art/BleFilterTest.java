package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import static dev.apksim.art.BleScanner.*;

/** ScanFilter.matches and registration apply the same filter to an immutable packet. */
final class BleFilterTest {
  private static final String UUID = Binders.UUID;
  private static final String COMPANY = "(I[B)" + FILTER_BUILDER, SERVICE = "(" + UUID + "[B)" + FILTER_BUILDER;
  private static final String MASKED_UUID = "(" + UUID + UUID + ")" + FILTER_BUILDER;
  private static final String MASKED_COMPANY = "(I[B[B)" + FILTER_BUILDER, MASKED_SERVICE = "(" + UUID + "[B[B)" + FILTER_BUILDER;
  private static final String MATCH = "(" + RESULT + ")Z";
  private final Vm vm;

  static void run(Apk apk) throws Exception {
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.networkAllowed = vm.network = false;
    vm.framework.manifest = apk.manifest();
    vm.framework.clock = () -> 1000;
    List<String> permissions = List.of("android.permission.BLUETOOTH_SCAN", "android.permission.ACCESS_FINE_LOCATION");
    for (String name : permissions) vm.framework.manifest.startTag("uses-permission", Map.of("android:name", name));
    vm.framework.context.permissions.answer(permissions, true);
    try (var threads = vm.threads) { new BleFilterTest(vm).filters(); }
  }

  private BleFilterTest(Vm vm) { this.vm = vm; }
  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static void invalid(Runnable action) {
    try { action.run(); throw new AssertionError("expected invalid filter"); }
    catch (Vm.Thrown e) { if (!(e.value instanceof IllegalArgumentException)) throw e; }
  }

  private Object uuid(String text) {
    return vm.callStatic(UUID, "fromString", "(Ljava/lang/String;)" + UUID, text);
  }

  private Object build(Object builder) { return vm.call(builder, "build", "()" + FILTER); }

  private void filters() {
    Object service = uuid("0000180d-0000-1000-8000-00805f9b34fb");
    Object wanted = uuid("12340000-0000-0000-0000-0000000000ab");
    Object mask = uuid("ffff0000-0000-0000-0000-0000000000ff");
    Object builder = vm.construct(FILTER_BUILDER);
    invalid(() -> vm.call(builder, "setServiceUuid", MASKED_UUID, null, mask));
    invalid(() -> vm.call(builder, "setServiceData", SERVICE, null, new byte[0]));
    invalid(() -> vm.call(builder, "setServiceData", MASKED_SERVICE, service, new byte[1], new byte[0]));
    invalid(() -> vm.call(builder, "setManufacturerData", COMPANY, -1, new byte[0]));
    invalid(() -> vm.call(builder, "setManufacturerData", MASKED_COMPANY, 4, null, new byte[1]));
    invalid(() -> vm.call(builder, "setManufacturerData", MASKED_COMPANY, 4, new byte[1], new byte[2]));

    byte[] data = {(byte) 0xa0, 5}, bits = {(byte) 0xf0, 15};
    vm.call(builder, "setServiceUuid", MASKED_UUID, wanted, mask);
    vm.call(builder, "setManufacturerData", MASKED_COMPANY, 0x59, data, bits);
    vm.call(builder, "setServiceData", MASKED_SERVICE, service, data, bits);
    Object filter = build(builder);
    data[0] = bits[0] = 1;
    for (String name : List.of("getServiceData", "getManufacturerData", "getServiceDataMask", "getManufacturerDataMask")) {
      byte[] exposed = (byte[]) vm.call(filter, name, "()[B");
      expect(name.endsWith("Mask") ? 240 : 160, exposed[0] & 255);
      exposed[0] = 1;
    }
    expect(0x59, vm.call(filter, "getManufacturerId", "()I"));
    expect(mask, vm.call(filter, "getServiceUuidMask", "()" + UUID));
    expect(service, vm.call(filter, "getServiceDataUuid", "()" + UUID));
    expect(0, vm.call(filter, "matches", MATCH, (Object) null));
    vm.call(builder, "setServiceUuid", "(" + UUID + ")" + FILTER_BUILDER, wanted);
    Object exact = build(builder);
    expect(null, vm.call(exact, "getServiceUuidMask", "()" + UUID));

    // Reject a mismatch in either half of the UUID and in either masked field.
    String script = """
        add {"address":"C0:FF:EE:00:00:01","advertisement":{
          "serviceUuids":["1234abcd-0000-1000-8000-00805f9b34ab"],
          "manufacturerData":{"0059":"A1B5FF"},"serviceData":{"180D":"AE55FF"}}}
        """;
    List<Object> results = new ArrayList<>();
    Obj callback = vm.allocate(CALLBACK);
    callback.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onScan"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect("onScanResult(I" + RESULT + ")V", key);
        results.add(words[2]);
        return null;
      }
    };
    Object scanner = vm.allocate(SCANNER);
    Object settings = vm.call(vm.construct(BUILDER), "build", "()" + SETTINGS);
    vm.call(scanner, "startScan", "(Ljava/util/List;" + SETTINGS + CALLBACK + ")V", List.of(filter), settings, callback);
    for (String sensor : List.of(script.replace("1234", "1244"), script.replace("34ab", "34ac"),
        script.replace("A1B5FF", "A1B6FF"), script.replace("AE55FF", "CE55FF"), script.replace("A1B5FF", "A1"), script))
      expect("ok", Bluetooth.ble(vm, sensor));
    for (int i = 0; i < 100 && vm.framework.loopers.dispatch(1000); i++) {}
    vm.call(scanner, "stopScan", "(" + CALLBACK + ")V", callback);
    expect(1, results.size());
    Object result = results.get(0);
    expect(1, vm.call(filter, "matches", MATCH, result));
    expect(0, vm.call(exact, "matches", MATCH, result));

    vm.call(builder, "setServiceUuid", "(" + UUID + ")" + FILTER_BUILDER, (Object) null);
    vm.call(builder, "setManufacturerData", COMPANY, 0x59, new byte[0]);
    vm.call(builder, "setServiceData", SERVICE, service, new byte[]{(byte) 0xae});
    Object prefix = build(builder);
    expect(null, vm.call(prefix, "getServiceDataMask", "()[B"));
    expect(null, vm.call(prefix, "getManufacturerDataMask", "()[B"));
    expect(1, vm.call(prefix, "matches", MATCH, result));
    vm.call(builder, "setManufacturerData", COMPANY, 0x58, new byte[0]);
    expect(0, vm.call(build(builder), "matches", MATCH, result));
  }
}
