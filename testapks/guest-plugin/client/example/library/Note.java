package example.library;

import android.os.Parcel;
import android.os.Parcelable;

/** A library's class, of which the app, the service plugin and its client each have a copy. */
public final class Note implements Parcelable {
  public final String text;

  public Note(String text) { this.text = text; }

  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeString(text); }

  public static final Creator<Note> CREATOR = new Creator<Note>() {
    @Override public Note createFromParcel(Parcel in) { return new Note(in.readString()); }
    @Override public Note[] newArray(int size) { return new Note[size]; }
  };
}
