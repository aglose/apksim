package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;

/** Only an explicit launcher argument may name a host file. The guest and control
 * channel pass the peripheral descriptions themselves to the scanner. */
final class BlePeripheralInput {
  private static final int LIMIT = 1024 * 1024;
  private BlePeripheralInput() {}

  static String launch(String value) {
    if (value.equals("battery") || value.startsWith("battery:") || value.equals("heart-rate")
        || value.startsWith("heart-rate:") || value.startsWith("[") || value.startsWith("{")) return value;
    Path path = Path.of(value).toAbsolutePath();
    try {
      if (!Files.isRegularFile(path)) throw new IOException("expected a preset or a JSON file");
      try (InputStream in = Files.newInputStream(path)) { return read(in); }
    } catch (IOException e) {
      throw new IllegalArgumentException("--ble " + e.getMessage(), e);
    }
  }

  static String read(InputStream in) throws IOException {
    byte[] data = in.readNBytes(LIMIT + 1);
    if (data.length > LIMIT) throw new IOException("BLE file exceeds 1 MiB");
    String json = new String(data, StandardCharsets.UTF_8).strip();
    if (!json.startsWith("[") && !json.startsWith("{")) throw new IOException("expected a BLE JSON object or array");
    return json;
  }
}
