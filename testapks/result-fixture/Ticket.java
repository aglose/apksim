package dev.apksim.resultfixture;

import android.os.Parcel;
import android.os.Parcelable;

/** What a library in the app and its copy in another app hand each other: scripts/service-plugin-check.sh compiles it into its plugin too. */
public final class Ticket implements Parcelable {
  public final String text;

  public Ticket(String text) { this.text = text; }

  @Override public int describeContents() { return 0; }

  @Override public void writeToParcel(Parcel out, int flags) { out.writeString(text); }

  public static final Creator<Ticket> CREATOR = new Creator<Ticket>() {
    @Override public Ticket createFromParcel(Parcel in) { return new Ticket(in.readString()); }

    @Override public Ticket[] newArray(int size) { return new Ticket[size]; }
  };
}
