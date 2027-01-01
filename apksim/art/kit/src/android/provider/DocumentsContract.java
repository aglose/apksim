package android.provider;

import android.content.ContentResolver;
import android.content.Context;
import android.content.IntentSender;
import android.content.pm.ProviderInfo;
import android.net.Uri;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import java.io.FileNotFoundException;
import java.util.List;
import java.util.Objects;

/** The URIs of documents and the calls to the provider that has them. */
public final class DocumentsContract {
  public static final String ACTION_DOCUMENT_SETTINGS = "android.provider.action.DOCUMENT_SETTINGS",
      CATEGORY_APPROVED_DOCUMENT_HANDLER = "android.provider.category.APPROVED_DOCUMENT_HANDLER",
      EXTRA_ERROR = "error", EXTRA_EXCLUDE_SELF = "android.provider.extra.EXCLUDE_SELF", EXTRA_INFO = "info",
      EXTRA_INITIAL_URI = "android.provider.extra.INITIAL_URI", EXTRA_LOADING = "loading",
      EXTRA_ORIENTATION = "android.provider.extra.ORIENTATION", EXTRA_PROMPT = "android.provider.extra.PROMPT",
      METADATA_EXIF = "android:documentExif", METADATA_TREE_COUNT = "android:metadataTreeCount",
      METADATA_TREE_SIZE = "android:metadataTreeSize", METADATA_TYPES = "android:documentMetadataTypes",
      PROVIDER_INTERFACE = "android.content.action.DOCUMENTS_PROVIDER",
      QUERY_ARG_DISPLAY_NAME = "android:query-arg-display-name",
      QUERY_ARG_EXCLUDE_MEDIA = "android:query-arg-exclude-media",
      QUERY_ARG_FILE_SIZE_OVER = "android:query-arg-file-size-over",
      QUERY_ARG_LAST_MODIFIED_AFTER = "android:query-arg-last-modified-after",
      QUERY_ARG_MIME_TYPES = "android:query-arg-mime-types";
  static final String EXTRA_URI = "uri", EXTRA_TARGET_URI = "android.content.extra.TARGET_URI", EXTRA_PARENT_URI = "parentUri", EXTRA_RESULT = "result",
      METHOD_CREATE = "android:createDocument", METHOD_RENAME = "android:renameDocument", METHOD_DELETE = "android:deleteDocument", METHOD_COPY = "android:copyDocument",
      METHOD_MOVE = "android:moveDocument", METHOD_IS_CHILD = "android:isChildDocument", METHOD_REMOVE = "android:removeDocument", METHOD_EJECT = "android:ejectRoot",
      METHOD_FIND_PATH = "android:findDocumentPath", METHOD_WEB_LINK = "android:createWebLinkIntent", METHOD_METADATA = "android:getDocumentMetadata";
  private static final String ROOT = "root", DOCUMENT = "document", CHILDREN = "children", TREE = "tree", SEARCH = "search", RECENT = "recent";
  private static final String QUERY = "query", MANAGE = "manage";

  private DocumentsContract() {}

  private static Uri.Builder content(String authority) { return new Uri.Builder().scheme(ContentResolver.SCHEME_CONTENT).authority(authority); }
  public static Uri buildRootsUri(String authority) { return content(authority).appendPath(ROOT).build(); }
  public static Uri buildRootUri(String authority, String rootId) { return content(authority).appendPath(ROOT).appendPath(rootId).build(); }
  public static Uri buildRecentDocumentsUri(String authority, String rootId) { return content(authority).appendPath(ROOT).appendPath(rootId).appendPath(RECENT).build(); }
  public static Uri buildTreeDocumentUri(String authority, String documentId) { return content(authority).appendPath(TREE).appendPath(documentId).build(); }
  public static Uri buildDocumentUri(String authority, String documentId) { return content(authority).appendPath(DOCUMENT).appendPath(documentId).build(); }
  public static Uri buildDocumentUriUsingTree(Uri treeUri, String documentId) {
    return content(treeUri.getAuthority()).appendPath(TREE).appendPath(getTreeDocumentId(treeUri)).appendPath(DOCUMENT).appendPath(documentId).build();
  }
  public static Uri buildChildDocumentsUri(String authority, String parentDocumentId) { return content(authority).appendPath(DOCUMENT).appendPath(parentDocumentId).appendPath(CHILDREN).build(); }
  public static Uri buildChildDocumentsUriUsingTree(Uri treeUri, String parentDocumentId) {
    return content(treeUri.getAuthority()).appendPath(TREE).appendPath(getTreeDocumentId(treeUri)).appendPath(DOCUMENT).appendPath(parentDocumentId).appendPath(CHILDREN).build();
  }
  public static Uri buildSearchDocumentsUri(String authority, String rootId, String query) {
    return content(authority).appendPath(ROOT).appendPath(rootId).appendPath(SEARCH).appendQueryParameter(QUERY, query).build();
  }

  public static boolean isDocumentUri(Context context, Uri uri) {
    if (uri == null || !ContentResolver.SCHEME_CONTENT.equals(uri.getScheme()) || !documents(context, uri.getAuthority())) return false;
    List<String> p = uri.getPathSegments();
    return p.size() == 2 ? p.get(0).equals(DOCUMENT) : p.size() == 4 && p.get(0).equals(TREE) && p.get(2).equals(DOCUMENT);
  }
  public static boolean isRootsUri(Context context, Uri uri) { return root(context, uri, 1); }
  public static boolean isRootUri(Context context, Uri uri) { return root(context, uri, 2); }
  private static boolean root(Context context, Uri uri, int size) {
    return uri != null && ContentResolver.SCHEME_CONTENT.equals(uri.getScheme()) && documents(context, uri.getAuthority()) && uri.getPathSegments().size() == size && uri.getPathSegments().get(0).equals(ROOT);
  }
  public static boolean isTreeUri(Uri uri) { List<String> p = uri.getPathSegments(); return p.size() >= 2 && p.get(0).equals(TREE); }
  private static boolean documents(Context context, String authority) {
    if (authority == null) return false;
    ProviderInfo info = context.getPackageManager().resolveContentProvider(authority, 0);
    return info != null && "android.permission.MANAGE_DOCUMENTS".equals(info.readPermission);
  }

  public static String getRootId(Uri rootUri) {
    List<String> p = rootUri.getPathSegments();
    if (p.size() >= 2 && p.get(0).equals(ROOT)) return p.get(1);
    throw new IllegalArgumentException("Invalid URI: " + rootUri);
  }
  public static String getDocumentId(Uri documentUri) {
    List<String> p = documentUri.getPathSegments();
    if (p.size() >= 2 && p.get(0).equals(DOCUMENT)) return p.get(1);
    if (p.size() >= 4 && p.get(0).equals(TREE) && p.get(2).equals(DOCUMENT)) return p.get(3);
    throw new IllegalArgumentException("Invalid URI: " + documentUri);
  }
  public static String getTreeDocumentId(Uri documentUri) {
    if (isTreeUri(documentUri)) return documentUri.getPathSegments().get(1);
    throw new IllegalArgumentException("Invalid URI: " + documentUri);
  }
  public static String getSearchDocumentsQuery(Uri searchDocumentsUri) { return searchDocumentsUri.getQueryParameter(QUERY); }

  // Calls to the provider. One that fails answers null or false, as the platform's do.

  private static Bundle call(ContentResolver content, Uri uri, String method, Bundle in) throws FileNotFoundException {
    in.putParcelable(EXTRA_URI, uri);
    try { return content.call(uri, method, null, in); }
    catch (RuntimeException e) {
      if (e.getCause() instanceof FileNotFoundException f) throw f;
      android.util.Log.w("DocumentsContract", "Failed to call " + method, e);
      return null;
    }
  }
  private static Uri uri(Bundle out) { return out == null ? null : (Uri) out.getParcelable(EXTRA_URI); }

  public static Uri createDocument(ContentResolver content, Uri parentDocumentUri, String mimeType, String displayName) throws FileNotFoundException {
    Bundle in = new Bundle();
    in.putString(Document.COLUMN_MIME_TYPE, mimeType);
    in.putString(Document.COLUMN_DISPLAY_NAME, displayName);
    return uri(call(content, parentDocumentUri, METHOD_CREATE, in));
  }
  public static Uri renameDocument(ContentResolver content, Uri documentUri, String displayName) throws FileNotFoundException {
    Bundle in = new Bundle();
    in.putString(Document.COLUMN_DISPLAY_NAME, displayName);
    Bundle out = call(content, documentUri, METHOD_RENAME, in);
    if (out == null) return null;
    Uri renamed = uri(out);
    return renamed != null ? renamed : documentUri;
  }
  public static boolean deleteDocument(ContentResolver content, Uri documentUri) throws FileNotFoundException { return call(content, documentUri, METHOD_DELETE, new Bundle()) != null; }
  public static Uri copyDocument(ContentResolver content, Uri sourceDocumentUri, Uri targetParentDocumentUri) throws FileNotFoundException {
    Bundle in = new Bundle();
    in.putParcelable(EXTRA_TARGET_URI, targetParentDocumentUri);
    return uri(call(content, sourceDocumentUri, METHOD_COPY, in));
  }
  public static Uri moveDocument(ContentResolver content, Uri sourceDocumentUri, Uri sourceParentDocumentUri, Uri targetParentDocumentUri) throws FileNotFoundException {
    Bundle in = new Bundle();
    in.putParcelable(EXTRA_PARENT_URI, sourceParentDocumentUri);
    in.putParcelable(EXTRA_TARGET_URI, targetParentDocumentUri);
    return uri(call(content, sourceDocumentUri, METHOD_MOVE, in));
  }
  public static boolean removeDocument(ContentResolver content, Uri documentUri, Uri parentDocumentUri) throws FileNotFoundException {
    Bundle in = new Bundle();
    in.putParcelable(EXTRA_PARENT_URI, parentDocumentUri);
    return call(content, documentUri, METHOD_REMOVE, in) != null;
  }
  public static boolean isChildDocument(ContentResolver content, Uri parentDocumentUri, Uri childDocumentUri) throws FileNotFoundException {
    Bundle in = new Bundle();
    in.putParcelable(EXTRA_TARGET_URI, childDocumentUri);
    Bundle out = call(content, parentDocumentUri, METHOD_IS_CHILD, in);
    return out != null && out.getBoolean(EXTRA_RESULT, false);
  }
  public static void ejectRoot(ContentResolver content, Uri rootUri) { try { call(content, rootUri, METHOD_EJECT, new Bundle()); } catch (FileNotFoundException e) { throw new IllegalArgumentException(e.getMessage()); } }
  public static Path findDocumentPath(ContentResolver content, Uri treeUri) throws FileNotFoundException {
    if (!isTreeUri(treeUri)) throw new IllegalArgumentException(treeUri + " is not a tree uri.");
    Bundle out = call(content, treeUri, METHOD_FIND_PATH, new Bundle());
    return out == null ? null : (Path) out.getParcelable(EXTRA_RESULT);
  }
  public static IntentSender createWebLinkIntent(ContentResolver content, Uri uri, Bundle options) throws FileNotFoundException {
    Bundle in = new Bundle();
    if (options != null) in.putBundle("options", options);
    Bundle out = call(content, uri, METHOD_WEB_LINK, in);
    return out == null ? null : (IntentSender) out.getParcelable(EXTRA_RESULT);
  }
  public static Bundle getDocumentMetadata(ContentResolver content, Uri documentUri) throws FileNotFoundException { return call(content, documentUri, METHOD_METADATA, new Bundle()); }

  public static final class Document {
    private Document() {}
    public static final String COLUMN_CONTENT_SYNC_STATE_FLAGS = "content_sync_state_flags",
        COLUMN_DISPLAY_NAME = "_display_name", COLUMN_DOCUMENT_ID = "document_id", COLUMN_FLAGS = "flags",
        COLUMN_ICON = "icon", COLUMN_LAST_MODIFIED = "last_modified", COLUMN_MIME_TYPE = "mime_type",
        COLUMN_ORIGINAL_RELATIVE_PATH = "original_relative_path", COLUMN_SIZE = "_size", COLUMN_SUMMARY = "summary",
        MIME_TYPE_DIR = "vnd.android.document/directory";
    public static final int FLAG_DIR_BLOCKS_OPEN_DOCUMENT_TREE = 32768, FLAG_DIR_PREFERS_GRID = 16,
        FLAG_DIR_PREFERS_LAST_MODIFIED = 32, FLAG_DIR_SUPPORTS_CREATE = 8, FLAG_PARTIAL = 8192,
        FLAG_SUPPORTS_COPY = 128, FLAG_SUPPORTS_DELETE = 4, FLAG_SUPPORTS_METADATA = 16384, FLAG_SUPPORTS_MOVE = 256,
        FLAG_SUPPORTS_REMOVE = 1024, FLAG_SUPPORTS_RENAME = 64, FLAG_SUPPORTS_RESTORE = 131072,
        FLAG_SUPPORTS_SETTINGS = 2048, FLAG_SUPPORTS_THUMBNAIL = 1, FLAG_SUPPORTS_TRASH = 65536,
        FLAG_SUPPORTS_WRITE = 2, FLAG_VIRTUAL_DOCUMENT = 512, FLAG_WEB_LINKABLE = 4096,
        SYNC_STATE_FLAG_AVAILABLE_LOCALLY = 1, SYNC_STATE_FLAG_DOWNLOAD_ERROR = 32,
        SYNC_STATE_FLAG_DOWNLOAD_PROGRESS = 8, SYNC_STATE_FLAG_LOCAL_CHANGES = 2, SYNC_STATE_FLAG_UPLOAD_ERROR = 16,
        SYNC_STATE_FLAG_UPLOAD_PROGRESS = 4;
  }
  public static final class Root {
    private Root() {}
    public static final String COLUMN_AVAILABLE_BYTES = "available_bytes", COLUMN_CAPACITY_BYTES = "capacity_bytes",
        COLUMN_DOCUMENT_ID = "document_id", COLUMN_FLAGS = "flags", COLUMN_ICON = "icon",
        COLUMN_MIME_TYPES = "mime_types", COLUMN_QUERY_ARGS = "query_args", COLUMN_ROOT_ID = "root_id",
        COLUMN_SUMMARY = "summary", COLUMN_TITLE = "title", MIME_TYPE_ITEM = "vnd.android.document/root";
    public static final int FLAG_EMPTY = 64, FLAG_LIMITED_FUNCTIONALITY_WHEN_OFFLINE = 2097152, FLAG_LOCAL_ONLY = 2,
        FLAG_SUPPORTS_CREATE = 1, FLAG_SUPPORTS_EJECT = 32, FLAG_SUPPORTS_IS_CHILD = 16,
        FLAG_SUPPORTS_QUERY_TRASH = 1048576, FLAG_SUPPORTS_RECENTS = 4, FLAG_SUPPORTS_SEARCH = 8;
  }

  public static final class Path implements Parcelable {
    private final String root;
    private final List<String> path;
    public Path(String rootId, List<String> path) { if (Objects.requireNonNull(path).isEmpty()) throw new IllegalArgumentException("path is empty"); root = rootId; this.path = path; }
    public String getRootId() { return root; }
    public List<String> getPath() { return path; }
    @Override public boolean equals(Object o) { return o instanceof Path p && Objects.equals(root, p.root) && path.equals(p.path); }
    @Override public int hashCode() { return Objects.hash(root, path); }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel dest, int flags) { dest.writeString(root); dest.writeStringList(path); }
    public static final Parcelable.Creator<Path> CREATOR = new Parcelable.Creator<>() {
      @Override public Path createFromParcel(Parcel in) { return new Path(in.readString(), in.createStringArrayList()); }
      @Override public Path[] newArray(int size) { return new Path[size]; }
    };
  }
}
