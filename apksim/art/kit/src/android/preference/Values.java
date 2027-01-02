package android.preference;

import android.content.Context;
import android.content.res.TypedArray;
import android.util.AttributeSet;
import java.util.Arrays;

/** Attributes by their own number, whatever the order they were asked for. */
final class Values {
  final TypedArray array;
  private final int[] ids;

  Values(Context context, AttributeSet set, int style, int resource, int... wanted) {
    ids = wanted.clone();
    Arrays.sort(ids);
    array = context.obtainStyledAttributes(set, ids, style, resource);
  }
  int at(int id) { return Arrays.binarySearch(ids, id); }
  boolean has(int id) { return array.hasValue(at(id)); }
  int res(int id) { return array.getResourceId(at(id), 0); }
  String string(int id) { return array.getString(at(id)); }
  CharSequence text(int id) { return array.getText(at(id)); }
  CharSequence[] texts(int id) { return array.getTextArray(at(id)); }
  boolean flag(int id, boolean otherwise) { return array.getBoolean(at(id), otherwise); }
  int number(int id, int otherwise) { return array.getInt(at(id), otherwise); }
  void done() { array.recycle(); }
}
