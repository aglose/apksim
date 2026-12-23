package dev.apksim;

import android.app.Application;
import android.content.pm.ProviderInfo;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.CancellationSignal;
import android.os.Environment;
import android.os.FileUtils;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.provider.DocumentsContract.Path;
import android.provider.DocumentsContract.Root;
import com.android.internal.content.FileSystemProvider;
import java.io.File;
import java.io.FileNotFoundException;
import java.util.List;
import java.util.Locale;
import org.robolectric.util.ReflectionHelpers;

/**
 * The device's own storage as documents: com.android.externalstorage.documents over the instance's /sdcard, with a
 * device's ids ({@code primary:Documents/a.pdf}). The URIs of a folder or a file chosen with ACTION_OPEN_DOCUMENT_TREE or
 * ACTION_CREATE_DOCUMENT (ActivityResults) are its. All but the folder it is over is the framework's own
 * FileSystemProvider, which the provider of a device extends too.
 *
 * <p>Robolectric makes it from its {@link ProviderInfo#name} the first time something asks for its authority, on
 * whichever thread that is; a launch only registers it. What it refuses is a device's behaviour, not a protection: the
 * app reads and writes the same files with java.io.File.
 */
public final class DeviceDocuments extends FileSystemProvider {
  static final String AUTHORITY = DocumentsContract.EXTERNAL_STORAGE_PROVIDER_AUTHORITY;
  private static final String PACKAGE = "com.android.externalstorage";
  private static final String VOLUME = "primary";
  private static final String[] ROOT_COLUMNS = {Root.COLUMN_ROOT_ID, Root.COLUMN_FLAGS, Root.COLUMN_ICON, Root.COLUMN_TITLE,
      Root.COLUMN_DOCUMENT_ID, Root.COLUMN_AVAILABLE_BYTES};
  private static final String[] DOCUMENT_COLUMNS = {Document.COLUMN_DOCUMENT_ID, Document.COLUMN_MIME_TYPE,
      Document.COLUMN_DISPLAY_NAME, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_FLAGS, Document.COLUMN_SIZE};

  /**
   * Its package in the PackageManager, with the filter DocumentsContract.isDocumentUri looks for. It runs in the app's
   * process but does not get the app's uid: the PackageManager would name this package for it, and an app that checks
   * who calls it by uid would refuse itself.
   */
  static void register(Application app) {
    try {
      android.content.pm.PackageInfo pi = new android.content.pm.PackageInfo();
      pi.packageName = PACKAGE;
      pi.versionName = "17";
      pi.signatures = new android.content.pm.Signature[0];
      pi.applicationInfo = new android.content.pm.ApplicationInfo();
      pi.applicationInfo.packageName = PACKAGE;
      pi.applicationInfo.nonLocalizedLabel = "External Storage";
      pi.applicationInfo.enabled = true;
      pi.applicationInfo.flags = android.content.pm.ApplicationInfo.FLAG_SYSTEM | android.content.pm.ApplicationInfo.FLAG_INSTALLED;
      ProviderInfo info = new ProviderInfo();
      info.packageName = PACKAGE;
      info.name = DeviceDocuments.class.getName();
      info.authority = AUTHORITY;
      info.exported = true;
      info.enabled = true;
      info.grantUriPermissions = true;
      info.readPermission = info.writePermission = android.Manifest.permission.MANAGE_DOCUMENTS;
      info.applicationInfo = pi.applicationInfo;
      org.robolectric.shadows.ShadowPackageManager spm = org.robolectric.Shadows.shadowOf(app.getPackageManager());
      spm.installPackage(pi);
      spm.addOrUpdateProvider(info);
      spm.addIntentFilterForProvider(new android.content.ComponentName(PACKAGE, info.name),
          new android.content.IntentFilter(DocumentsContract.PROVIDER_INTERFACE));
    } catch (Exception | Error e) {
      System.err.println("[apksim] the device's documents: " + e);
    }
  }

  /** /sdcard, by the path the app knows it by. */
  static File root() {
    return Environment.getExternalStorageDirectory();
  }

  /**
   * Where a path under /sdcard (or another of its names) is from there: "" for /sdcard itself, null for a path that is
   * nowhere on the device's storage.
   */
  static String relative(String path) {
    String p = java.nio.file.Path.of(path).normalize().toString();
    for (String at : new String[] {root().getPath(), DevicePaths.ROOT, "/sdcard", "/storage/self/primary", "/mnt/sdcard"}) {
      if (p.equals(at)) return "";
      if (p.startsWith(at + "/")) return p.substring(at.length() + 1);
    }
    return null;
  }

  /** The file or folder at a {@link #relative} path. */
  static File at(String relative) {
    return relative.isEmpty() ? root() : new File(root(), relative);
  }

  /** The file a name and MIME type give in a folder, if nothing there has it: "note" of text/plain is note.txt, as on a device. */
  static File target(String folder, String type, String name) {
    return FileUtils.buildNonUniqueFile(at(folder), type, FileUtils.buildValidFatFilename(name));
  }

  /** The id of the document at a {@link #relative} path. */
  static String id(String relative) {
    return VOLUME + ":" + relative;
  }

  /** The {@link #relative} path of a document of this provider, or null: "primary:Documents/a.pdf" is "Documents/a.pdf". */
  static String relativeOfId(String id) {
    if (!id.startsWith(VOLUME + ":")) return null;
    // Of an app's own making it may have a slash too many, which must not get Download past blockedFromTree.
    List<String> names = new java.util.ArrayList<>(List.of(id.substring(VOLUME.length() + 1).split("/")));
    names.removeIf(n -> n.isEmpty() || n.equals("."));
    return names.contains("..") ? null : String.join("/", names);
  }

  /**
   * A folder no app may be given as a whole, as a device has it since Android 11: the storage itself, Download and
   * Android. The documents app honours it for an app with a targetSdk of 30 or more ({@link #blocks}).
   */
  static boolean blockedFromTree(String relative) {
    return relative.isEmpty() || relative.equalsIgnoreCase(Environment.DIRECTORY_DOWNLOADS) || relative.equalsIgnoreCase("Android");
  }

  /** Whether [app] is refused the folder at a {@link #relative} path. */
  static boolean blocks(android.content.Context app, String relative) {
    return hidden(relative) || blockedFromTree(relative) && app.getApplicationInfo().targetSdkVersion >= 30;
  }

  /** The other apps' folders, which a device's documents leave out: Android/data, Android/obb and what is in them. */
  static boolean hidden(String relative) {
    String p = relative.toLowerCase(Locale.ROOT) + "/";
    return p.startsWith("android/data/") || p.startsWith("android/obb/") || p.startsWith("android/sandbox/");
  }

  /** As PickedFiles': javac does not see the accessor Robolectric adds. Each class above has a field, the lowest is the one used. */
  public Object $$robo$getData() {
    for (Class<?> c = FileSystemProvider.class; c != Object.class; c = c.getSuperclass()) {
      try {
        Object data = c.getDeclaredField("__robo_data__").get(this);
        if (data != null) return data;
      } catch (ReflectiveOperationException e) {
        // not one of the instrumented ones
      }
    }
    return null;
  }

  @Override
  public boolean onCreate() {
    // super.onCreate(columns) sets these two, the handler for the thread it runs on; the first use may be on one with
    // no looper, where making it throws.
    ReflectionHelpers.setField(FileSystemProvider.class, this, "mHandler", new Handler(Looper.getMainLooper()));
    ReflectionHelpers.setField(FileSystemProvider.class, this, "mDefaultProjection", DOCUMENT_COLUMNS);
    return true;
  }

  @Override
  protected File getFileForDocId(String id, boolean visible) throws FileNotFoundException {
    String rel = relativeOfId(id);
    if (rel == null) throw new FileNotFoundException("No root for " + id);
    File f = at(rel);
    if (!f.exists()) throw new FileNotFoundException("Missing file for " + id + " at " + f);
    return f;
  }

  @Override
  protected String getDocIdForFile(File f) throws FileNotFoundException {
    String rel = relative(f.getAbsolutePath());
    if (rel == null) throw new FileNotFoundException("Failed to find root that contains " + f);
    return id(rel);
  }

  @Override
  protected Uri buildNotificationUri(String id) {
    return DocumentsContract.buildChildDocumentsUri(AUTHORITY, id);
  }

  @Override
  protected boolean shouldHideDocument(String id) {
    String rel = relativeOfId(id);
    return rel != null && hidden(rel);
  }

  @Override
  protected boolean shouldBlockDirectoryFromTree(String id) {
    String rel = relativeOfId(id);
    return rel != null && blockedFromTree(rel);
  }

  /** A folder's watcher looks at it every few seconds on a Mac: tell who watches it at once. */
  @Override
  protected void onDocIdChanged(String id) {
    String rel = relativeOfId(id);
    if (rel == null || rel.isEmpty()) return;
    String parent = rel.contains("/") ? rel.substring(0, rel.lastIndexOf('/')) : "";
    getContext().getContentResolver().notifyChange(buildNotificationUri(id(parent)), null, 0);
  }

  @Override
  protected void onDocIdDeleted(String id, boolean revoke) {
    onDocIdChanged(id);
  }

  /**
   * The framework reads through MediaStore, which here answers for the app and not for this provider: a file adb pushed
   * would be refused without READ_MEDIA_*, where a device opens it. The file itself is what both would open.
   */
  @Override
  public ParcelFileDescriptor openDocument(String id, String mode, CancellationSignal signal) throws FileNotFoundException {
    if (ParcelFileDescriptor.parseMode(mode) != ParcelFileDescriptor.MODE_READ_ONLY) return super.openDocument(id, mode, signal);
    return ParcelFileDescriptor.open(getFileForDocId(id, false), ParcelFileDescriptor.MODE_READ_ONLY);
  }

  @Override
  public Path findDocumentPath(String parent, String child) throws FileNotFoundException {
    List<String> ids = findDocumentPath(parent == null ? root() : getFileForDocId(parent, false), getFileForDocId(child, false));
    return new Path(parent == null ? VOLUME : null, ids);
  }

  @Override
  public Cursor queryRoots(String[] projection) {
    MatrixCursor c = new MatrixCursor(projection != null ? projection : ROOT_COLUMNS);
    c.newRow().add(Root.COLUMN_ROOT_ID, VOLUME).add(Root.COLUMN_TITLE, "Internal storage").add(Root.COLUMN_DOCUMENT_ID, id(""))
        .add(Root.COLUMN_AVAILABLE_BYTES, root().getUsableSpace())
        .add(Root.COLUMN_FLAGS, Root.FLAG_SUPPORTS_CREATE | Root.FLAG_SUPPORTS_IS_CHILD | Root.FLAG_LOCAL_ONLY);
    return c;
  }
}
