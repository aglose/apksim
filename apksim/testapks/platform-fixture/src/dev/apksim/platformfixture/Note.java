package dev.apksim.platformfixture;

import android.os.Parcel;
import android.os.Parcelable;

/** An app's own Parcelable. */
class Note implements Parcelable {
  final String title;
  final int count;

  Note(String title, int count) { this.title = title; this.count = count; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeString(title); out.writeInt(count); }
  @Override public String toString() { return "Note(" + title + "," + count + ")"; }

  public static final Creator<Note> CREATOR = new Creator<Note>() {
    @Override public Note createFromParcel(Parcel in) { return new Note(in.readString(), in.readInt()); }
    @Override public Note[] newArray(int size) { return new Note[size]; }
  };
}
