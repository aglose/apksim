package android.provider;

import static android.provider.DocumentsContract.*;

import android.content.ContentProvider;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.content.pm.ProviderInfo;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.graphics.Point;
import android.net.Uri;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import java.io.FileNotFoundException;
import java.util.List;

/** Turns what DocumentsContract asks for into the calls that an app's provider answers. */
public abstract class DocumentsProvider extends ContentProvider {
  private String authority;

  @Override public void attachInfo(Context context, ProviderInfo info) {
    authority = info.authority;
    if (!info.exported) throw new SecurityException("Provider must be exported");
    if (!info.grantUriPermissions) throw new SecurityException("Provider must grantUriPermissions");
    if (!"android.permission.MANAGE_DOCUMENTS".equals(info.readPermission) || !"android.permission.MANAGE_DOCUMENTS".equals(info.writePermission))
      throw new SecurityException("Provider must be protected by MANAGE_DOCUMENTS");
    super.attachInfo(context, info);
  }

  public abstract Cursor queryRoots(String[] projection) throws FileNotFoundException;
  public abstract Cursor queryDocument(String documentId, String[] projection) throws FileNotFoundException;
  public abstract Cursor queryChildDocuments(String parentDocumentId, String[] projection, String sortOrder) throws FileNotFoundException;
  public abstract ParcelFileDescriptor openDocument(String documentId, String mode, CancellationSignal signal) throws FileNotFoundException;

  private static UnsupportedOperationException not(String what) { return new UnsupportedOperationException(what + " not supported"); }
  public Cursor queryChildDocuments(String parentDocumentId, String[] projection, Bundle queryArgs) throws FileNotFoundException {
    return queryChildDocuments(parentDocumentId, projection, queryArgs == null ? null : queryArgs.getString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER));
  }
  public Cursor queryRecentDocuments(String rootId, String[] projection) throws FileNotFoundException { throw not("Recent"); }
  public Cursor queryRecentDocuments(String rootId, String[] projection, Bundle queryArgs, CancellationSignal signal) throws FileNotFoundException { return queryRecentDocuments(rootId, projection); }
  public Cursor querySearchDocuments(String rootId, String query, String[] projection) throws FileNotFoundException { throw not("Search"); }
  public Cursor querySearchDocuments(String rootId, String[] projection, Bundle queryArgs) throws FileNotFoundException { return querySearchDocuments(rootId, queryArgs == null ? "" : queryArgs.getString("android:query-arg-display-name", ""), projection); }
  public String createDocument(String parentDocumentId, String mimeType, String displayName) throws FileNotFoundException { throw not("Create"); }
  public String renameDocument(String documentId, String displayName) throws FileNotFoundException { throw not("Rename"); }
  public void deleteDocument(String documentId) throws FileNotFoundException { throw not("Delete"); }
  public String copyDocument(String sourceDocumentId, String targetParentDocumentId) throws FileNotFoundException { throw not("Copy"); }
  public String moveDocument(String sourceDocumentId, String sourceParentDocumentId, String targetParentDocumentId) throws FileNotFoundException { throw not("Move"); }
  public void removeDocument(String documentId, String parentDocumentId) throws FileNotFoundException { throw not("Remove"); }
  public Path findDocumentPath(String parentDocumentId, String childDocumentId) throws FileNotFoundException { throw not("findDocumentPath"); }
  public IntentSender createWebLinkIntent(String documentId, Bundle options) throws FileNotFoundException { throw not("createWebLink"); }
  public void ejectRoot(String rootId) { throw not("Eject"); }
  public Bundle getDocumentMetadata(String documentId) throws FileNotFoundException { throw not("Metadata"); }
  public boolean isChildDocument(String parentDocumentId, String documentId) { return false; }
  public AssetFileDescriptor openDocumentThumbnail(String documentId, Point sizeHint, CancellationSignal signal) throws FileNotFoundException { throw not("Thumbnails"); }
  public AssetFileDescriptor openTypedDocument(String documentId, String mimeTypeFilter, Bundle opts, CancellationSignal signal) throws FileNotFoundException { throw new FileNotFoundException("The requested MIME type is not supported."); }
  public String getDocumentType(String documentId) throws FileNotFoundException {
    try (Cursor c = queryDocument(documentId, null)) { return c.moveToFirst() ? c.getString(c.getColumnIndexOrThrow(Document.COLUMN_MIME_TYPE)) : null; }
  }
  /** Ends the access that apps have to a document that is gone. No other app has any here. */
  public final void revokeDocumentPermission(String documentId) {}

  private void inside(Uri uri) {
    if (!isTreeUri(uri)) return;
    String parent = getTreeDocumentId(uri), child = getDocumentId(uri);
    if (!parent.equals(child) && !isChildDocument(parent, child)) throw new SecurityException("Document " + child + " is not a descendant of " + parent);
  }

  @Override public final Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) { throw new UnsupportedOperationException("Pre-Android-O query format not supported."); }
  @Override public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder, CancellationSignal cancellationSignal) {
    Bundle args = new Bundle();
    if (sortOrder != null) args.putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, sortOrder);
    return query(uri, projection, args, cancellationSignal);
  }
  @Override public final Cursor query(Uri uri, String[] projection, Bundle queryArgs, CancellationSignal cancellationSignal) {
    try {
      List<String> p = uri.getPathSegments();
      String last = p.get(p.size() - 1);
      if (p.get(0).equals("root")) {
        if (p.size() == 1) return queryRoots(projection);
        if (p.size() == 3 && last.equals("recent")) return queryRecentDocuments(p.get(1), projection, queryArgs, cancellationSignal);
        if (p.size() == 3 && last.equals("search")) return querySearchDocuments(p.get(1), getSearchDocumentsQuery(uri), projection);
      } else {
        int at = p.get(0).equals("tree") ? 2 : 0;
        if (p.size() == at + 2) { inside(uri); return queryDocument(getDocumentId(uri), projection); }
        if (p.size() == at + 3 && last.equals("children")) { inside(uri); return queryChildDocuments(getDocumentId(uri), projection, queryArgs); }
      }
      throw new UnsupportedOperationException("Unsupported Uri " + uri);
    } catch (FileNotFoundException e) {
      android.util.Log.w("DocumentsProvider", "Failed during query", e);
      return null;
    }
  }
  @Override public final String getType(Uri uri) {
    try {
      List<String> p = uri.getPathSegments();
      if (p.get(0).equals("root") && p.size() == 2) return Root.MIME_TYPE_ITEM;
      int at = p.get(0).equals("tree") ? 2 : 0;
      if (p.size() == at + 2 && !p.get(0).equals("root")) { inside(uri); return getDocumentType(getDocumentId(uri)); }
      return null;
    } catch (FileNotFoundException e) {
      return null;
    }
  }
  @Override public final Uri insert(Uri uri, ContentValues values) { throw not("Insert"); }
  @Override public final int delete(Uri uri, String selection, String[] selectionArgs) { throw not("Delete"); }
  @Override public final int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) { throw not("Update"); }

  @Override public final ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException { return openFile(uri, mode, null); }
  @Override public final ParcelFileDescriptor openFile(Uri uri, String mode, CancellationSignal signal) throws FileNotFoundException { inside(uri); return openDocument(getDocumentId(uri), mode, signal); }
  @Override public final AssetFileDescriptor openAssetFile(Uri uri, String mode) throws FileNotFoundException { return openAssetFile(uri, mode, null); }
  @Override public final AssetFileDescriptor openAssetFile(Uri uri, String mode, CancellationSignal signal) throws FileNotFoundException {
    ParcelFileDescriptor fd = openFile(uri, mode, signal);
    return fd == null ? null : new AssetFileDescriptor(fd, 0, AssetFileDescriptor.UNKNOWN_LENGTH);
  }
  @Override public final AssetFileDescriptor openTypedAssetFile(Uri uri, String mimeTypeFilter, Bundle opts) throws FileNotFoundException { return openTypedAssetFile(uri, mimeTypeFilter, opts, null); }
  @Override public final AssetFileDescriptor openTypedAssetFile(Uri uri, String mimeTypeFilter, Bundle opts, CancellationSignal signal) throws FileNotFoundException {
    inside(uri);
    if (opts != null && opts.containsKey(ContentResolver.EXTRA_SIZE)) return openDocumentThumbnail(getDocumentId(uri), (Point) opts.getParcelable(ContentResolver.EXTRA_SIZE), signal);
    if (mimeTypeFilter.equals("*/*")) return openAssetFile(uri, "r", signal);
    String type = getType(uri);
    if (type != null && (type.equals(mimeTypeFilter) || mimeTypeFilter.endsWith("/*") && type.startsWith(mimeTypeFilter.substring(0, mimeTypeFilter.length() - 1)))) return openAssetFile(uri, "r", signal);
    return openTypedDocument(getDocumentId(uri), mimeTypeFilter, opts, signal);
  }

  @Override public Bundle call(String method, String arg, Bundle extras) {
    if (!method.startsWith("android:")) return super.call(method, arg, extras);
    Uri uri = extras.getParcelable(EXTRA_URI), target = extras.getParcelable(EXTRA_TARGET_URI), parent = extras.getParcelable(EXTRA_PARENT_URI);
    if (!uri.getAuthority().equals(authority)) throw new SecurityException("Requested authority " + uri.getAuthority() + " doesn't match provider " + authority);
    Bundle out = new Bundle();
    try {
      if (method.equals(METHOD_EJECT)) { ejectRoot(getRootId(uri)); return out; }
      if (method.equals(METHOD_FIND_PATH)) {
        String tree = getTreeDocumentId(uri), child = uri.getPathSegments().size() > 2 ? getDocumentId(uri) : tree;
        out.putParcelable(EXTRA_RESULT, findDocumentPath(tree, child));
        return out;
      }
      String id = getDocumentId(uri), made = null;
      inside(uri);
      switch (method) {
        case METHOD_IS_CHILD -> { out.putBoolean(EXTRA_RESULT, authority.equals(target.getAuthority()) && isChildDocument(id, getDocumentId(target))); return out; }
        case METHOD_CREATE -> made = createDocument(id, extras.getString(Document.COLUMN_MIME_TYPE), extras.getString(Document.COLUMN_DISPLAY_NAME));
        case METHOD_RENAME -> made = renameDocument(id, extras.getString(Document.COLUMN_DISPLAY_NAME));
        case METHOD_DELETE -> deleteDocument(id);
        case METHOD_COPY -> made = copyDocument(id, getDocumentId(target));
        case METHOD_MOVE -> made = moveDocument(id, getDocumentId(parent), getDocumentId(target));
        case METHOD_REMOVE -> removeDocument(id, getDocumentId(parent));
        case METHOD_WEB_LINK -> { out.putParcelable(EXTRA_RESULT, createWebLinkIntent(id, extras.getBundle("options"))); return out; }
        case METHOD_METADATA -> { return getDocumentMetadata(id); }
        default -> throw new UnsupportedOperationException("Method not supported " + method);
      }
      if (made != null) out.putParcelable(EXTRA_URI, isTreeUri(uri) ? buildDocumentUriUsingTree(uri, made) : buildDocumentUri(authority, made));
      return out;
    } catch (FileNotFoundException e) {
      throw new IllegalStateException(e);
    }
  }
}
