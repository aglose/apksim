package android.accounts;

import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;

public class Account implements Parcelable {
  public final String name, type;
  public Account(String name, String type) {
    if (TextUtils.isEmpty(name)) throw new IllegalArgumentException("the name must not be empty: " + name);
    if (TextUtils.isEmpty(type)) throw new IllegalArgumentException("the type must not be empty: " + type);
    this.name = name;
    this.type = type;
  }
  public Account(Parcel in) { this(in.readString(), in.readString()); }
  @Override public boolean equals(Object o) { return o == this || o instanceof Account a && name.equals(a.name) && type.equals(a.type); }
  @Override public int hashCode() { return 31 * (31 * 17 + name.hashCode()) + type.hashCode(); }
  @Override public String toString() { return "Account {name=" + name + ", type=" + type + "}"; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel dest, int flags) { dest.writeString(name); dest.writeString(type); }
  public static final Parcelable.Creator<Account> CREATOR = new Parcelable.Creator<>() {
    @Override public Account createFromParcel(Parcel in) { return new Account(in); }
    @Override public Account[] newArray(int size) { return new Account[size]; }
  };
}
