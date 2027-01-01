package android.widget;

import android.database.Cursor;
import android.database.DataSetObserver;
import android.util.SparseIntArray;
import java.text.Collator;

/** The first row for each letter, over a cursor sorted by a column. */
public class AlphabetIndexer extends DataSetObserver implements SectionIndexer {
  protected Cursor mDataCursor;
  protected int mColumnIndex;
  protected CharSequence mAlphabet;
  private final String[] letters;
  private final SparseIntArray known;
  private final Collator collator = Collator.getInstance();

  public AlphabetIndexer(Cursor cursor, int column, CharSequence alphabet) {
    mDataCursor = cursor;
    mColumnIndex = column;
    mAlphabet = alphabet;
    letters = new String[alphabet.length()];
    for (int i = 0; i < letters.length; i++) letters[i] = Character.toString(alphabet.charAt(i));
    known = new SparseIntArray(letters.length);
    if (cursor != null) cursor.registerDataSetObserver(this);
    collator.setStrength(Collator.PRIMARY);
  }
  @Override public Object[] getSections() { return letters; }
  public void setCursor(Cursor cursor) {
    if (mDataCursor != null) mDataCursor.unregisterDataSetObserver(this);
    mDataCursor = cursor;
    if (cursor != null) cursor.registerDataSetObserver(this);
    known.clear();
  }
  protected int compare(String word, String letter) { return collator.compare(word.isEmpty() ? " " : word.substring(0, 1), letter); }
  @Override public int getPositionForSection(int section) {
    if (mDataCursor == null || mAlphabet == null || section <= 0) return 0;
    if (section >= letters.length) section = letters.length - 1;
    int found = known.get(section, -1);
    if (found >= 0) return found;
    int was = mDataCursor.getPosition(), low = 0, high = mDataCursor.getCount();
    while (low < high) {
      int mid = (low + high) / 2;
      mDataCursor.moveToPosition(mid);
      String word = mDataCursor.getString(mColumnIndex);
      if (word == null || compare(word, letters[section]) < 0) low = mid + 1; else high = mid;
    }
    known.put(section, low);
    mDataCursor.moveToPosition(was);
    return low;
  }
  @Override public int getSectionForPosition(int position) {
    int was = mDataCursor.getPosition();
    mDataCursor.moveToPosition(position);
    String word = mDataCursor.getString(mColumnIndex);
    mDataCursor.moveToPosition(was);
    for (int i = 0; i < letters.length; i++) if (compare(word, letters[i]) == 0) return i;
    return 0;
  }
  @Override public void onChanged() { super.onChanged(); known.clear(); }
  @Override public void onInvalidated() { super.onInvalidated(); known.clear(); }
}
