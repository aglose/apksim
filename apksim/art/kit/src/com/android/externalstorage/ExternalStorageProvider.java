package com.android.externalstorage;

import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.CancellationSignal;
import android.os.Environment;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.provider.DocumentsContract.Path;
import android.provider.DocumentsContract.Root;
import android.provider.DocumentsProvider;
import android.webkit.MimeTypeMap;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

/**
 * The device's own storage as documents, with a device's ids ({@code primary:Documents/a.pdf}). What it refuses is a
 * device's behaviour, not a protection: the app reads and writes the same files with java.io.File.
 */
public final class ExternalStorageProvider extends DocumentsProvider {
  public static final String AUTHORITY = "com.android.externalstorage.documents";
  private static final String VOLUME = "primary";
  private static final String[] ROOT_COLUMNS = {Root.COLUMN_ROOT_ID, Root.COLUMN_FLAGS, Root.COLUMN_ICON, Root.COLUMN_TITLE,
      Root.COLUMN_DOCUMENT_ID, Root.COLUMN_AVAILABLE_BYTES};
  private static final String[] DOCUMENT_COLUMNS = {Document.COLUMN_DOCUMENT_ID, Document.COLUMN_MIME_TYPE,
      Document.COLUMN_DISPLAY_NAME, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_FLAGS, Document.COLUMN_SIZE};

  private static File root() { return Environment.getExternalStorageDirectory(); }

  /** Where a path under /sdcard, by any of its names, is from there: "" for /sdcard itself, null for one that is elsewhere. */
  public static String relative(String path) {
    String p;
    try { p = new File(path).getCanonicalPath(); } catch (IOException e) { return null; }
    String at = root().getPath();
    return p.equals(at) ? "" : p.startsWith(at + "/") ? p.substring(at.length() + 1) : null;
  }
  public static File at(String relative) { return relative.isEmpty() ? root() : new File(root(), relative); }
  public static String id(String relative) { return VOLUME + ":" + relative; }
  public static Uri document(String relative) { return DocumentsContract.buildDocumentUri(AUTHORITY, id(relative)); }

  /** The path from /sdcard of a document of this provider, or null. */
  public static String relativeOfId(String id) {
    if (!id.startsWith(VOLUME + ":")) return null;
    // An id of an app's own making may have a slash too many, which must not get Download past blockedFromTree.
    List<String> names = new ArrayList<>();
    for (String n : id.substring(VOLUME.length() + 1).split("/")) {
      if (n.equals("..")) return null;
      if (!n.isEmpty() && !n.equals(".")) names.add(n);
    }
    return String.join("/", names);
  }

  /** A folder that no app is given as a whole since Android 11. */
  private static boolean blockedFromTree(String relative) {
    return relative.isEmpty() || relative.equalsIgnoreCase(Environment.DIRECTORY_DOWNLOADS) || relative.equalsIgnoreCase("Android");
  }
  public static boolean blocks(Context app, String relative) {
    return hidden(relative) || blockedFromTree(relative) && app.getApplicationInfo().targetSdkVersion >= 30;
  }
  /** The other apps' folders, which a device's documents leave out. */
  public static boolean hidden(String relative) {
    String p = relative.toLowerCase(Locale.ROOT) + "/";
    return p.startsWith("android/data/") || p.startsWith("android/obb/") || p.startsWith("android/sandbox/");
  }

  public static String typeOf(File f) {
    if (f.isDirectory()) return Document.MIME_TYPE_DIR;
    String type = typeOf(f.getName());
    return type != null ? type : "application/octet-stream";
  }
  public static String typeOf(String name) {
    int dot = name.lastIndexOf('.');
    return dot < 0 ? null : MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substring(dot + 1).toLowerCase(Locale.ROOT));
  }

  private static String valid(String name) {
    StringBuilder valid = new StringBuilder();
    for (char c : name.toCharArray()) valid.append(c < 0x20 || c == 0x7f || "\"*/:<>?\\|".indexOf(c) >= 0 ? '_' : c);
    return valid.length() == 0 || valid.toString().equals(".") || valid.toString().equals("..") ? "(invalid)" : valid.toString();
  }

  /** The file that a name and type give in a folder if nothing there has it: "note" of text/plain is note.txt. */
  public static File target(String folder, String type, String name) {
    String full = valid(name);
    if (!type.equals(Document.MIME_TYPE_DIR) && !type.equals(typeOf(full))) {
      String extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(type);
      if (extension != null && !(full.lastIndexOf('.') >= 0 && type.equals("application/octet-stream"))) full += "." + extension;
    }
    return new File(at(folder), full);
  }
  private static File free(File wanted, boolean folder) {
    String name = wanted.getName();
    int dot = folder ? -1 : name.lastIndexOf('.');
    String stem = dot < 0 ? name : name.substring(0, dot), end = dot < 0 ? "" : name.substring(dot);
    File at = wanted;
    for (int i = 1; at.exists(); i++) at = new File(wanted.getParentFile(), stem + " (" + i + ")" + end);
    return at;
  }

  private static File file(String id) throws FileNotFoundException {
    String relative = relativeOfId(id);
    if (relative == null) throw new FileNotFoundException("No root for " + id);
    File f = at(relative);
    if (!f.exists()) throw new FileNotFoundException("Missing file for " + id + " at " + f);
    return f;
  }
  private static String idOf(File f) throws FileNotFoundException {
    String relative = relative(f.getPath());
    if (relative == null) throw new FileNotFoundException("Failed to find root that contains " + f);
    return id(relative);
  }

  @Override public boolean onCreate() { return true; }

  @Override public Cursor queryRoots(String[] projection) {
    MatrixCursor c = new MatrixCursor(projection != null ? projection : ROOT_COLUMNS);
    c.newRow().add(Root.COLUMN_ROOT_ID, VOLUME).add(Root.COLUMN_TITLE, "Internal storage").add(Root.COLUMN_DOCUMENT_ID, id(""))
        .add(Root.COLUMN_AVAILABLE_BYTES, root().getUsableSpace())
        .add(Root.COLUMN_FLAGS, Root.FLAG_SUPPORTS_CREATE | Root.FLAG_SUPPORTS_IS_CHILD | Root.FLAG_LOCAL_ONLY);
    return c;
  }

  private static void row(MatrixCursor c, File f) throws FileNotFoundException {
    String id = idOf(f), relative = relativeOfId(id), type = typeOf(f);
    int flags = Document.FLAG_SUPPORTS_DELETE | Document.FLAG_SUPPORTS_RENAME | Document.FLAG_SUPPORTS_MOVE;
    if (!f.isDirectory()) flags |= Document.FLAG_SUPPORTS_WRITE;
    else {
      flags |= Document.FLAG_DIR_SUPPORTS_CREATE;
      if (blockedFromTree(relative)) flags |= Document.FLAG_DIR_BLOCKS_OPEN_DOCUMENT_TREE;
    }
    if (type.startsWith("image/")) flags |= Document.FLAG_SUPPORTS_THUMBNAIL;
    c.newRow().add(Document.COLUMN_DOCUMENT_ID, id).add(Document.COLUMN_DISPLAY_NAME, relative.isEmpty() ? "Internal storage" : f.getName())
        .add(Document.COLUMN_SIZE, f.length()).add(Document.COLUMN_MIME_TYPE, type).add(Document.COLUMN_FLAGS, flags)
        .add(Document.COLUMN_LAST_MODIFIED, f.lastModified());
  }

  @Override public Cursor queryDocument(String documentId, String[] projection) throws FileNotFoundException {
    MatrixCursor c = new MatrixCursor(projection != null ? projection : DOCUMENT_COLUMNS);
    row(c, file(documentId));
    return c;
  }

  @Override public Cursor queryChildDocuments(String parentDocumentId, String[] projection, String sortOrder) throws FileNotFoundException {
    MatrixCursor c = new MatrixCursor(projection != null ? projection : DOCUMENT_COLUMNS);
    File[] in = file(parentDocumentId).listFiles();
    if (in != null) for (File f : in) {
      String at = relative(f.getPath());
      if (at != null && !hidden(at)) row(c, f); // null: a link out of the storage
    }
    c.setNotificationUri(getContext().getContentResolver(), DocumentsContract.buildChildDocumentsUri(AUTHORITY, parentDocumentId));
    return c;
  }

  @Override public ParcelFileDescriptor openDocument(String documentId, String mode, CancellationSignal signal) throws FileNotFoundException {
    return ParcelFileDescriptor.open(file(documentId), ParcelFileDescriptor.parseMode(mode));
  }

  @Override public android.content.res.AssetFileDescriptor openDocumentThumbnail(String documentId, android.graphics.Point sizeHint, CancellationSignal signal) throws FileNotFoundException {
    return new android.content.res.AssetFileDescriptor(openDocument(documentId, "r", signal), 0, -1);
  }

  /** Who watches the folder hears of it. */
  private void changed(File f) {
    String parent = relative(f.getParentFile().getPath());
    if (parent != null) getContext().getContentResolver().notifyChange(DocumentsContract.buildChildDocumentsUri(AUTHORITY, id(parent)), null, 0);
  }

  @Override public String createDocument(String parentDocumentId, String mimeType, String displayName) throws FileNotFoundException {
    File in = file(parentDocumentId);
    if (!in.isDirectory()) throw new IllegalArgumentException("Parent document isn't a directory");
    boolean folder = Document.MIME_TYPE_DIR.equals(mimeType);
    File made = free(target(relative(in.getPath()), mimeType, displayName), folder);
    try {
      if (folder ? !made.mkdir() : !made.createNewFile()) throw new IllegalStateException("Failed to make " + made);
    } catch (IOException e) {
      throw new IllegalStateException("Failed to make " + made + ": " + e);
    }
    changed(made);
    return idOf(made);
  }

  private String move(File from, File to) throws FileNotFoundException {
    if (!from.renameTo(to)) throw new IllegalStateException("Failed to move to " + to);
    changed(from);
    changed(to);
    return idOf(to);
  }
  @Override public String renameDocument(String documentId, String displayName) throws FileNotFoundException {
    File from = file(documentId);
    File to = free(new File(from.getParentFile(), valid(displayName)), from.isDirectory()); // no extension is added here
    return move(from, to);
  }
  @Override public String moveDocument(String sourceDocumentId, String sourceParentDocumentId, String targetParentDocumentId) throws FileNotFoundException {
    File from = file(sourceDocumentId), to = new File(file(targetParentDocumentId), from.getName());
    if (to.exists()) throw new IllegalStateException("Already exists " + to);
    return move(from, to);
  }
  @Override public String copyDocument(String sourceDocumentId, String targetParentDocumentId) throws FileNotFoundException {
    File from = file(sourceDocumentId), to = free(new File(file(targetParentDocumentId), from.getName()), false);
    if (from.isDirectory()) throw new IllegalStateException("Cannot copy a folder");
    try (FileInputStream in = new FileInputStream(from); FileOutputStream out = new FileOutputStream(to)) {
      android.os.FileUtils.copy(in, out);
    } catch (IOException e) {
      throw new IllegalStateException("Failed to copy to " + to + ": " + e);
    }
    changed(to);
    return idOf(to);
  }

  private static boolean deleted(File f) {
    File[] in = f.listFiles();
    if (in != null) for (File each : in) deleted(each);
    return f.delete();
  }
  @Override public void deleteDocument(String documentId) throws FileNotFoundException {
    File f = file(documentId);
    if (!deleted(f)) throw new IllegalStateException("Failed to delete " + f);
    changed(f);
  }
  @Override public void removeDocument(String documentId, String parentDocumentId) throws FileNotFoundException { deleteDocument(documentId); }

  @Override public boolean isChildDocument(String parentDocumentId, String documentId) {
    String parent = relativeOfId(parentDocumentId), child = relativeOfId(documentId);
    return parent != null && child != null && (parent.isEmpty() || child.equals(parent) || child.startsWith(parent + "/"));
  }
  @Override public Path findDocumentPath(String parentDocumentId, String childDocumentId) throws FileNotFoundException {
    File top = parentDocumentId == null ? root() : file(parentDocumentId);
    List<String> ids = new ArrayList<>();
    for (File f = file(childDocumentId); ; f = f.getParentFile()) {
      ids.add(idOf(f));
      if (f.equals(top)) break;
    }
    Collections.reverse(ids);
    return new Path(parentDocumentId == null ? VOLUME : null, ids);
  }
}
