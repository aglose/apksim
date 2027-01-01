package dev.apksim.peer;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/**
 * An exported manifest receiver for dev.apksim.peer.PING, an explicit broadcast from another app (docs/multi-app.md
 * phase 4). It reads the URI the sender granted it (the sender's own provider, which this app could not reach
 * otherwise), tries one of its URIs that was not granted, and answers with dev.apksim.peer.PONG for the sender's package, saying who sent the ping and what it read.
 */
public class PingReceiver extends BroadcastReceiver {
  @Override
  public void onReceive(Context context, Intent intent) {
    String read;
    Uri uri = intent.getData();
    if (uri == null) {
      read = "no uri";
    } else {
      try (InputStream in = context.getContentResolver().openInputStream(uri)) {
        read = in == null ? "null stream" : new String(in.readAllBytes(), StandardCharsets.UTF_8);
      } catch (Exception e) {
        read = "failed: " + e.getClass().getSimpleName();
      }
    }
    // A URI of the same provider that was not granted: the provider's app must refuse it (SecurityException).
    String other;
    if (uri == null) {
      other = "no uri";
    } else {
      try (InputStream in = context.getContentResolver().openInputStream(uri.buildUpon().path("not-granted.txt").build())) {
        other = "read, which a device refuses";
      } catch (SecurityException e) {
        other = "refused";
      } catch (Exception e) {
        other = "failed: " + e.getClass().getSimpleName();
      }
    }
    String from = getSentFromPackage();
    Intent pong = new Intent("dev.apksim.peer.PONG").setPackage(from != null ? from : "dev.apksim.composeapp")
        .putExtra("from", context.getPackageName())
        .putExtra("sender", String.valueOf(from))
        .putExtra("n", intent.getIntExtra("n", 0) + 1)
        .putExtra("read", read)
        .putExtra("other", other);
    context.sendBroadcast(pong);
  }
}
