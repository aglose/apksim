package android.database;

/** Characters that a cursor writes into without making a String. */
public final class CharArrayBuffer {
  public char[] data;
  public int sizeCopied;
  public CharArrayBuffer(int size) { data = new char[size]; }
  public CharArrayBuffer(char[] buf) { data = buf; }
  void copy(String text) {
    int n = text == null ? 0 : text.length();
    if (data == null || data.length < n) data = new char[n];
    if (n > 0) text.getChars(0, n, data, 0);
    sizeCopied = n;
  }
}
