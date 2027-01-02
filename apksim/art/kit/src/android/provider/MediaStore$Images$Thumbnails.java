package android.provider;

import android.content.ContentResolver;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.util.Size;
import java.io.IOException;

/** Small pictures of the shared media. Null for an item that is not there. */
public class MediaStore$Images$Thumbnails implements BaseColumns {
  public static final String DATA = "_data", DEFAULT_SORT_ORDER = "image_id ASC", HEIGHT = "height",
      IMAGE_ID = "image_id", KIND = "kind", THUMB_DATA = "thumb_data", WIDTH = "width";
  public static final int FULL_SCREEN_KIND = 2, MICRO_KIND = 3, MINI_KIND = 1;
  public static final Uri INTERNAL_CONTENT_URI = getContentUri("internal"), EXTERNAL_CONTENT_URI = getContentUri("external");

  public MediaStore$Images$Thumbnails() {}
  public static Uri getContentUri(String volume) { return Uri.parse("content://media/" + volume + "/images/thumbnails"); }
  public static Size getKindSize(int kind) {
    if (kind == MICRO_KIND) return new Size(96, 96);
    if (kind == FULL_SCREEN_KIND) return new Size(1024, 786);
    if (kind == MINI_KIND) return new Size(512, 384);
    throw new IllegalArgumentException("Unsupported kind: " + kind);
  }
  public static Bitmap getThumbnail(ContentResolver from, long id, int kind, BitmapFactory.Options options) {
    try { return from.loadThumbnail(Uri.parse("content://media/external/images/media/" + id), getKindSize(kind), null); }
    catch (IOException e) { return null; }
  }
  public static Bitmap getThumbnail(ContentResolver from, long id, long group, int kind, BitmapFactory.Options options) { return getThumbnail(from, id, kind, options); }
  /** Each request is over before it returns. */
  public static void cancelThumbnailRequest(ContentResolver from, long id) {}
  public static void cancelThumbnailRequest(ContentResolver from, long id, long group) {}
  public static final Cursor query(ContentResolver from, Uri uri, String[] columns) { return from.query(uri, columns, null, null, DEFAULT_SORT_ORDER); }
  public static final Cursor queryMiniThumbnails(ContentResolver from, Uri uri, int kind, String[] columns) { return from.query(uri, columns, "kind = " + kind, null, DEFAULT_SORT_ORDER); }
  public static final Cursor queryMiniThumbnail(ContentResolver from, long id, int kind, String[] columns) {
    return from.query(EXTERNAL_CONTENT_URI, columns, "image_id = " + id + " AND kind = " + kind, null, null);
  }
}
