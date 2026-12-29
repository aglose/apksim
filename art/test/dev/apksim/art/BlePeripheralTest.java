package dev.apksim.art;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.UUID;

import static dev.apksim.art.BlePeripheral.*;

/** Scripted GATT data and scanner snapshots, with no host Bluetooth or network access. */
final class BlePeripheralTest {
  private static final String ADDRESS = "C0:FF:EE:00:00:61";
  private static final UUID CUSTOM = UUID.fromString("6e400003-b5a3-f393-e0a9-e50e24dcca9e");
  private static final String SCRIPT = """
      {"address":"c0:ff:ee:00:00:61","name":"sensor","txPower":-4,"intervalMs":500,
       "mtu":247,"latencyMs":30,"bondable":false,
       "advertisement":{"serviceUuids":["180D","FFEE1234","6e400003-b5a3-f393-e0a9-e50e24dcca9e"],
          "manufacturerData":{"0x0059":"01:02"},"serviceData":{"FFEE1234":"0xAB"}},
       "services":[{"uuid":"FFEE1234","secondary":true,"characteristics":[
          {"uuid":"6e400003-b5a3-f393-e0a9-e50e24dcca9e","properties":["indicate","read"],"value":"10",
           "descriptors":[{"uuid":"2901","value":"54 58"}],
           "timeline":{"everyMs":50,"loop":false,"values":["11","12"]}},
          {"uuid":"FFF2","properties":["write-no-response","notify"],"descriptors":[{"uuid":"2902","value":"0000"}]},
          {"uuid":"FFF3"}]}]}
      """;

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void reject(Runnable action) {
    try { action.run(); throw new AssertionError("accepted invalid BLE input"); }
    catch (IllegalArgumentException expected) { }
  }

  static void run() {
    BlePeripheral p = parse("{\"peripherals\":[" + SCRIPT + "]}").get(0);
    expect(ADDRESS, p.address);
    expect(247, p.mtu);
    expect(30, p.latencyMs);
    expect(false, p.bondable);
    expect(false, p.services.get(0).primary);
    expect(UUID.fromString("ffee1234-0000-1000-8000-00805f9b34fb"), p.services.get(0).uuid);
    Characteristic c = p.characteristic(CUSTOM);
    expect(c, p.characteristic(3));
    expect(34, c.properties);
    expect("5458", hex(((Descriptor) p.descriptor(4)[1]).value));
    expect(c, p.descriptor(5)[0]);
    expect(CCC, c.descriptors.get(1).uuid);
    expect("0000", hex(c.descriptors.get(1).value));
    expect(20, p.characteristic(7).properties);
    expect(1, p.characteristic(7).descriptors.size()); // Explicit CCC is not duplicated.
    expect(2, p.characteristic(10).properties);

    var snapshot = p.packet();
    expect(-4, snapshot.params().dbm);
    expect(800, snapshot.params().interval);
    expect(List.of(uuid("180D"), uuid("FFEE1234"), CUSTOM), snapshot.data().services);
    String wire = hex(snapshot.bytes());
    expect(true, wire.contains("03030D18"));
    expect(true, wire.contains("05053412EEFF"));
    expect(true, wire.contains("11079ECADC240EE5A9E093F3A3B50300406E"));
    expect(true, wire.contains("06203412EEFFAB"));
    expect(true, wire.contains("05FF59000102"));
    p.manufacturerData.get(0x59)[0] = 9;
    p.serviceData.get(uuid("FFEE1234"))[0] = 0;
    p.advServiceUuids.clear();
    expect("0102", hex(snapshot.data().companies.get(0x59)));
    expect("AB", hex(snapshot.data().serviceData.get(uuid("FFEE1234"))));
    expect(3, snapshot.data().services.size());
    expect(wire, hex(snapshot.bytes()));
    for (boolean heart : List.of(true, false)) {
      var original = BleAdvertising.preset(ADDRESS, heart);
      var packet = preset(original, heart).packet();
      expect(original.name(), packet.name());
      expect(true, Arrays.equals(original.bytes(), packet.bytes()));
    }
    for (String bad : List.of("[", "{}", "{\"peripherals\":false}", SCRIPT.replace("indicate", "unknown"),
        SCRIPT.replace("FFEE1234", "ZZZZ"), SCRIPT.replace("01:02", "012"), SCRIPT.replace("54 58", "XY"),
        SCRIPT.replace("01:02", "00".repeat(253)), SCRIPT.replace("sensor", "é".repeat(128)),
        SCRIPT.replace("50,", "1.5,"), SCRIPT.replace("\"11\",\"12\"", "null"))) reject(() -> parse(bad));
    isolation();
    try { launch(); }
    catch (IOException e) { throw new AssertionError(e); }
  }

  private static void isolation() {
    long[] now = {1000};
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.clock = () -> now[0];
    BleScanner scanner = new BleScanner(vm);
    expect("ok", scanner.command("add [" + SCRIPT + "]"));
    BleGatt.Preset peer = scanner.gatt.devices.get(ADDRESS);
    Characteristic c = peer.script.characteristic(CUSTOM);
    now[0] += 49;
    expect("10", hex(peer.value(c)));
    now[0]++;
    expect("11", hex(peer.value(c)));
    now[0] += 17; // Write between ticks without shifting the next one.
    expect("ok", scanner.command("set " + ADDRESS + " " + CUSTOM + " 21"));
    expect("21", hex(peer.value(c)));
    expect("10", hex(parse(SCRIPT).get(0).characteristic(CUSTOM).value));
    // A late failure must not replace a live peripheral, its values or its timeline.
    String invalid = "[" + SCRIPT + "," + SCRIPT.replace("sensor", "x".repeat(255)) + "]";
    expect(true, scanner.command("add " + invalid).startsWith("error:"));
    expect(peer, scanner.gatt.devices.get(ADDRESS));
    now[0] += 32;
    expect("21", hex(peer.value(c)));
    now[0]++;
    expect("12", hex(peer.value(c)));
    now[0] += 500;
    expect("12", hex(peer.value(c)));
    String hidden = SCRIPT.replace("\"serviceUuids\"", "\"includeName\":false,\"connectable\":false,\"serviceUuids\"");
    expect("ok", scanner.command("add " + hidden));
    var packet = scanner.gatt.devices.get(ADDRESS).packet;
    expect(null, packet.name());
    expect("sensor", scanner.name(ADDRESS));
    expect(false, packet.params().connectable);
    expect(4, packet.bytes()[2] & 255);
    expect("sensor", peer.packet.name());
  }

  private static void launch() throws IOException {
    expect("battery", BlePeripheralInput.launch("battery"));
    expect(SCRIPT, BlePeripheralInput.launch(SCRIPT));
    Path path = Files.createTempFile("art-ble-", ".json");
    try {
      int limit = 1024 * 1024;
      Files.writeString(path, SCRIPT + " ".repeat(limit - SCRIPT.length()));
      expect(SCRIPT.strip(), BlePeripheralInput.launch(path.toString()));
      Files.writeString(path, " ", java.nio.file.StandardOpenOption.APPEND);
      reject(() -> BlePeripheralInput.launch(path.toString()));
      Files.writeString(path, "battery");
      reject(() -> BlePeripheralInput.launch(path.toString()));
      // The guest input reader consumes at most one byte beyond the limit.
      var in = new ByteArrayInputStream(new byte[limit + 2]);
      try { BlePeripheralInput.read(in); throw new AssertionError("accepted oversized guest file"); }
      catch (IOException expected) { expect(1, in.available()); }
    } finally { Files.deleteIfExists(path); }
  }
}
