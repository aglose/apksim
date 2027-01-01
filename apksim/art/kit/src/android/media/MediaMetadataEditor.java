package android.media;

import android.graphics.Bitmap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;

/** Metadata by the numbers of MediaMetadataRetriever. */
@Deprecated public abstract class MediaMetadataEditor {
  public static final int BITMAP_KEY_ARTWORK = 100, RATING_KEY_BY_OTHERS = 101, RATING_KEY_BY_USER = 0x10000001;
  protected MediaMetadata.Builder mMetadataBuilder;
  protected boolean mApplied;
  private final Map<Integer, Object> values = new LinkedHashMap<>();
  private final Set<Integer> editable = new LinkedHashSet<>();
  protected MediaMetadataEditor() {}
  public abstract void apply();
  public synchronized void addEditableKey(int key) {
    open();
    if (key != RATING_KEY_BY_USER) throw new IllegalArgumentException("Invalid editable key " + key);
    editable.add(key);
  }
  public synchronized void removeEditableKeys() { open(); editable.clear(); }
  public synchronized int[] getEditableKeys() {
    if (editable.isEmpty()) return null;
    int[] keys = new int[editable.size()];
    int i = 0;
    for (int key : editable) keys[i++] = key;
    return keys;
  }
  private void open() { if (mApplied) throw new IllegalStateException("Can't edit a previously applied MediaMetadataEditor"); }
  public synchronized void clear() { open(); values.clear(); }
  public synchronized MediaMetadataEditor putString(int key, String value) { return put(key, value); }
  public synchronized MediaMetadataEditor putLong(int key, long value) { return put(key, value); }
  public synchronized MediaMetadataEditor putBitmap(int key, Bitmap value) {
    if (key != BITMAP_KEY_ARTWORK) throw new IllegalArgumentException("Invalid type 'Bitmap' for key " + key);
    return put(key, value);
  }
  public synchronized MediaMetadataEditor putObject(int key, Object value) { return put(key, value); }
  private MediaMetadataEditor put(int key, Object value) { open(); values.put(key, value); return this; }
  public synchronized long getLong(int key, long otherwise) { Object v = values.get(key); return v instanceof Long ? (Long) v : otherwise; }
  public synchronized String getString(int key, String otherwise) { Object v = values.get(key); return v instanceof String ? (String) v : otherwise; }
  public synchronized Bitmap getBitmap(int key, Bitmap otherwise) { Object v = values.get(key); return v instanceof Bitmap ? (Bitmap) v : otherwise; }
  public synchronized Object getObject(int key, Object otherwise) { Object v = values.get(key); return v != null ? v : otherwise; }
}
