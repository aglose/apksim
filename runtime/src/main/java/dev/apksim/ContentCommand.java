package dev.apksim;

import android.app.Application;
import android.content.ContentProvider;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.pm.ProviderInfo;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Map;
import org.robolectric.Shadows;
import org.robolectric.shadows.ShadowBinder;
import org.robolectric.shadows.ShadowContentResolver;

/**
 * `adb shell content`: asks a content provider as the shell user and in the words of a device's, which ends with 0 whatever went wrong. It runs
 * away from the main thread, as a provider's calls from another process do (but for a test's executeShellCommand, which runs where the test does).
 */
final class ContentCommand {
  private final Application app;
  private final OutputStream out;
  private final ContentArgs args;
  private final Uri uri;

  private ContentCommand(Application app, ContentArgs args, OutputStream out) {
    this.app = app;
    this.args = args;
    this.out = out;
    uri = Uri.parse(args.uri);
  }

  static int shell(Application app, List<String> a, OutputStream out) throws IOException {
    ContentCommand command;
    try {
      command = new ContentCommand(app, ContentArgs.parse(a), out);
    } catch (IllegalArgumentException e) {
      out.write(e.getMessage().getBytes(StandardCharsets.UTF_8));
      return 0;
    }
    try {
      command.ask();
    } catch (RuntimeException | FileNotFoundException e) {
      command.print("Error while accessing provider:" + command.uri.getAuthority() + "\n" + e + "\n");
    }
    return 0;
  }

  private void print(String s) throws IOException {
    out.write(s.getBytes(StandardCharsets.UTF_8));
  }

  /** The provider sees the shell as its caller, as on a device. */
  private void ask() throws IOException {
    ContentProvider provider = provider();
    ShadowBinder.CallingIdentity before = ShadowBinder.setCallingIdentityForCurrentThread(ShadowBinder.CallingIdentity.newBuilder()
        .setUid(android.os.Process.SHELL_UID).setPid((int) ProcessHandle.current().pid()).setUserHandle(android.os.Process.myUserHandle()).build());
    Shadows.shadowOf(app.getPackageManager()).setPackagesForUid(android.os.Process.SHELL_UID, ContentArgs.SHELL_PACKAGE);  // getCallingPackage checks it
    Object caller = RemoteProviders.callingAs(provider, ContentArgs.SHELL_PACKAGE);
    try {
      answer(provider);
    } finally {
      RemoteProviders.restoreCalling(provider, caller);
      ShadowBinder.setCallingIdentityForCurrentThread(before);
    }
  }

  /**
   * The provider that answers. Without one Robolectric's resolver makes up an answer (a new row's URI, one row changed), and another scheme would
   * be a file of the computer's.
   */
  private ContentProvider provider() {
    String authority = uri.getAuthority();
    ContentProvider provider = ContentResolver.SCHEME_CONTENT.equals(uri.getScheme()) && authority != null ? ShadowContentResolver.getProvider(uri) : null;
    if (provider == null) throw new IllegalStateException("Could not find provider: " + authority);
    ProviderInfo info = app.getPackageManager().resolveContentProvider(authority, 0);
    if (info != null && !info.exported) {  // one of apksim's own is in no manifest
      throw new SecurityException("Permission Denial: opening provider " + info.name + " from (null) (pid=" + ProcessHandle.current().pid()
          + ", uid=2000) that is not exported from UID " + info.applicationInfo.uid);
    }
    if (provider instanceof RemoteProviders.Remote remote && remote.process != null) throw new IllegalStateException(ContentArgs.elsewhere(info.name, remote.process));
    return provider;
  }

  /** Asks the provider itself: some of the resolver's calls go through its Transport, which puts the app in the shell's place. */
  private void answer(ContentProvider provider) throws IOException {
    switch (args.op) {
      case "insert" -> provider.insert(uri, values(), extras());
      case "update" -> provider.update(uri, values(), extras());
      case "delete" -> provider.delete(uri, extras());
      case "query" -> {
        try (Cursor c = provider.query(uri, args.projection, extras(), null)) {
          rows(c);
        }
      }
      case "gettype" -> print("Result: " + provider.getType(uri) + "\n");
      case "read" -> {
        ParcelFileDescriptor file = provider.openFile(uri, "r", null);
        if (file == null) throw new FileNotFoundException("the provider opened nothing for " + uri);
        try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(file)) {
          in.transferTo(out);
        }
      }
      default -> {
        Bundle result = provider.call(uri.getAuthority(), args.method, args.arg, extras());
        if (result != null) result.size();  // unparcels it, so that it prints its entries
        print("Result: " + result + "\n");
      }
    }
  }

  private void rows(Cursor c) throws IOException {
    if (c == null || !c.moveToFirst()) {
      print("No result found.\n");
      return;
    }
    int row = 0;
    do {
      StringBuilder line = new StringBuilder("Row: ").append(row++).append(' ');
      for (int i = 0; i < c.getColumnCount(); i++) {
        if (i > 0) line.append(", ");
        line.append(c.getColumnName(i)).append('=').append(switch (c.getType(i)) {
          case Cursor.FIELD_TYPE_NULL -> "NULL";
          case Cursor.FIELD_TYPE_BLOB -> "BLOB";
          case Cursor.FIELD_TYPE_FLOAT -> String.valueOf(c.getFloat(i));
          case Cursor.FIELD_TYPE_INTEGER -> String.valueOf(c.getLong(i));
          default -> c.getString(i);
        });
      }
      print(line.append('\n').toString());
    } while (c.moveToNext());
  }

  private ContentValues values() {
    ContentValues values = new ContentValues();
    args.values.forEach(values::putObject);
    return values;
  }

  private Bundle extras() {
    Bundle bundle = new Bundle();
    for (Map.Entry<String, Object> e : args.extras.entrySet()) bundle.putObject(e.getKey(), e.getValue());
    return bundle;
  }
}
