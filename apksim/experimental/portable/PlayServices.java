package pilot;

import dev.apksim.plugin.PortablePlugin;
import dev.apksim.plugin.PortablePlugin.*;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.util.Base64;
import java.util.List;
import java.util.function.Consumer;

/** Package discovery and the broker shared by unmodified Play services clients. */
abstract class PlayServices implements PortablePlugin {
  static final String GMS = "com.google.android.gms";
  static final int UID = 10901;
  static final String BROKER = GMS + ".common.internal.IGmsServiceBroker";

  // Valid X.509 certificate for synthetic com.google.android.gms PackageInfo.
  private static final String GMS_CERTIFICATE =
      "MIIEQzCCAyugAwIBAgIJAMLgh0ZkSjCNMA0GCSqGSIb3DQEBBAUAMHQxCzAJBgNVBAYTAlVTMRMwEQYD"
          + "VQQIEwpDYWxpZm9ybmlhMRYwFAYDVQQHEw1Nb3VudGFpbiBWaWV3MRQwEgYDVQQKEwtHb29nbGUgSW5j"
          + "LjEQMA4GA1UECxMHQW5kcm9pZDEQMA4GA1UEAxMHQW5kcm9pZDAeFw0wODA4MjEyMzEzMzRaFw0zNjAx"
          + "MDcyMzEzMzRaMHQxCzAJBgNVBAYTAlVTMRMwEQYDVQQIEwpDYWxpZm9ybmlhMRYwFAYDVQQHEw1Nb3Vu"
          + "dGFpbiBWaWV3MRQwEgYDVQQKEwtHb29nbGUgSW5jLjEQMA4GA1UECxMHQW5kcm9pZDEQMA4GA1UEAxMH"
          + "QW5kcm9pZDCCASAwDQYJKoZIhvcNAQEBBQADggENADCCAQgCggEBAKtWLgDYO6IIrgqWbxJOKdoR8qtW"
          + "0I9Y4sypEwPpt1TTcvZApxsdyxMJZ2JORland2qSGT2y5b+3JKkedxiLDmpHpDsz2WCbdxgxRczfey5Y"
          + "ZnTJ4VZbH0xqWVW/8lGmPav5xVwnIiJS6HXk+BVKZF+JcWjAsb/GEuq/eFdpuzSqeYTcfi6idkyugwfY"
          + "wXFU1+5fZKUaRKYCwkkFQVfcAs1fXA5V+++FGfvjJ/CxURaSxaBvGdGDhfXE28LWuT9ozCl5xw4Yq5OG"
          + "azvV24mZVSoOO0yZ31j7kYvtwYK6NeADwbSxDdJEqO4k//0zOHKrUiGYXtqw/A0LFFtqoZKFjnkCAQOj"
          + "gdkwgdYwHQYDVR0OBBYEFMd9jMIhF1Ylmn/Tgt9r45jk14alMIGmBgNVHSMEgZ4wgZuAFMd9jMIhF1Yl"
          + "mn/Tgt9r45jk14aloXikdjB0MQswCQYDVQQGEwJVUzETMBEGA1UECBMKQ2FsaWZvcm5pYTEWMBQGA1UE"
          + "BxMNTW91bnRhaW4gVmlldzEUMBIGA1UEChMLR29vZ2xlIEluYy4xEDAOBgNVBAsTB0FuZHJvaWQxEDAO"
          + "BgNVBAMTB0FuZHJvaWSCCQDC4IdGZEowjTAMBgNVHRMEBTADAQH/MA0GCSqGSIb3DQEBBAUAA4IBAQBt"
          + "0lLO74UwLDYKqs6Tm8/yzKkEu116FmH4rkaymUIE0P9KaMftGlMexFlaYjzmB2OxZyl6euNXEsQH8gjw"
          + "yxCUKRJNexBiGcCEyj6z+a1fuHHvkiaai+KL8W1EyNmgjmyy8AW7P+LLlkR+ho5zEHatRbM/YAnqGcFh"
          + "5iZBqpknHf1SKMXFh4dd239FJ1jWYfbMDMy3NS5CTMQ2XFI1MvcyUTdZPErjQfTbQe3aDQsQcafEQPD+"
          + "nqActifKZ0Np0IS9L9kR/wbNvyz6ENwPiTrjV2KRkEjH78ZMcUQXg0L3BYHJ3lc69Vs5Ddf9uUGGMYld"
          + "X3WfMBEmh/9iFBDAaTCK";

  Host host;

  void register(Registry registry, String action, String name, Endpoint service) {
    host = registry.host();
    Component component = new Component(GMS, name);
    ServiceSpec spec = new ServiceSpec(component, null, true, true, List.of(IntentFilterSpec.ofAction(action)));
    List<byte[]> certs = List.of(Base64.getDecoder().decode(GMS_CERTIFICATE));
    int flags = APP_FLAG_SYSTEM | APP_FLAG_INSTALLED;
    registry.addPackage(new PackageSpec(GMS, 264832038, "26.48.32", certs, UID, 35, flags, true, List.of(spec)));
    registry.addPackage(new PackageSpec("com.android.vending", 85501940, "55.0.19", certs, UID + 1, 35, flags, true, List.of()));
    registry.addBoundService(spec, r -> r.component() != null ? component.equals(r.component())
        : action.equals(r.action()) && (r.packageName() == null || GMS.equals(r.packageName())), r -> service);
  }

  static Endpoint broker(Endpoint service, Consumer<Output> connectionInfo) {
    return new Endpoint() {
      @Override public String interfaceDescriptor() { return BROKER; }
      @Override public boolean transact(int code, Input in, Output out, int flags) {
        if (code != 46) return false;
        in.enforceInterface(BROKER);
        RemoteBinder callbacks = in.readStrongBinder();
        send(callbacks, connectionInfo == null ? 1 : 3, p -> {
          p.writeInterfaceToken(GMS + ".common.internal.IGmsCallbacks");
          p.writeInt(0);
          p.writeStrongBinder(service);
          p.writeInt(1);
          if (connectionInfo == null) p.writeBundle(BundleData.empty());
          else connectionInfo.accept(p);
        });
        if (out != null) out.writeNoException();
        return true;
      }
    };
  }

  static void send(RemoteBinder callback, int code, Consumer<Output> body) {
    if (callback == null) return;
    try {
      if (!callback.transact(code, body, Input::readException, 0))
        throw new IllegalStateException("Unsupported callback " + code);
    } catch (IOException e) {
      throw new UncheckedIOException(e);
    }
  }

  // SafeParcelable fields are sized in bytes. Backpatch each length after its contents.
  static void object(Output p, Consumer<Output> body) { field(p, 0x4f45, body); }

  static void field(Output p, int id, Consumer<Output> body) {
    p.writeInt(0xffff0000 | id);
    sized(p, body);
  }

  static void sized(Output p, Consumer<Output> body) {
    int size = p.dataPosition();
    p.writeInt(0);
    body.accept(p);
    int end = p.dataPosition();
    p.setDataPosition(size);
    p.writeInt(end - size - 4);
    p.setDataPosition(end);
  }

  static void number(Output p, int id, int value) {
    p.writeInt(0x40000 | id);
    p.writeInt(value);
  }

  static void string(Output p, int id, String text) {
    if (text != null) field(p, id, out -> out.writeString(text));
  }

  static int end(Input in, int header, int limit) {
    int length = (header >>> 16) == 0xffff ? in.readInt() : header >>> 16;
    if (length < 0 || length > limit - in.dataPosition()) throw new IllegalArgumentException("Invalid field length");
    return in.dataPosition() + length;
  }

  static void fields(Input in, java.util.function.BiConsumer<Integer, Integer> read) {
    int header = in.readInt();
    if ((header & 0xffff) != 0x4f45) throw new IllegalArgumentException("Missing SafeParcelable header");
    int limit = end(in, header, in.dataSize());
    while (in.dataPosition() < limit) {
      if (limit - in.dataPosition() < 4) throw new IllegalArgumentException("Truncated SafeParcelable");
      int tag = in.readInt();
      int next = end(in, tag, limit);
      if (next > in.dataPosition()) read.accept(tag & 0xffff, next);
      in.setDataPosition(next);
    }
  }
}
