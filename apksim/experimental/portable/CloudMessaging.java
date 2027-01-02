package pilot;

import dev.apksim.plugin.PortablePlugin.Endpoint;
import java.io.IOException;
import java.io.UncheckedIOException;

/** Offline acknowledgement channel used by the Firebase receiver. Never issues registration tokens. */
public final class CloudMessaging extends PlayServices implements Endpoint {
  @Override public void install(Registry registry) {
    register(registry, "com.google.android.c2dm.intent.REGISTER", GMS + ".gcm.GcmService", this);
  }

  @Override public String interfaceDescriptor() { return "android.os.IMessenger"; }

  @Override public boolean transact(int code, Input in, Output out, int flags) {
    if (code != FIRST_CALL_TRANSACTION) return false;
    in.enforceInterface(interfaceDescriptor());
    if (in.readInt() == 0) return false;
    MessageData m = in.readMessage();
    if (m == null || m.replyTo() == null) return false;
    BundleData answer = new BundleData();
    if (m.what() == 2) answer.putBoolean("ack", true);
    else answer.putBoolean("unsupported", true);
    try {
      m.replyTo().sendMessage(new MessageData(0, m.arg1(), 0, null, answer, null));
    } catch (IOException e) { throw new UncheckedIOException(e); }
    return true;
  }
}
