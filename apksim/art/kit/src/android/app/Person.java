package android.app;

import android.graphics.drawable.Icon;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import java.util.Objects;

public final class Person implements Parcelable {
  private final CharSequence name;
  private final Icon icon;
  private final String uri, key;
  private final boolean bot, important;

  private Person(Builder b) { name = b.name; icon = b.icon; uri = b.uri; key = b.key; bot = b.bot; important = b.important; }
  private Person(Parcel p) {
    name = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(p);
    icon = p.readTypedObject(Icon.CREATOR);
    uri = p.readString();
    key = p.readString();
    important = p.readBoolean();
    bot = p.readBoolean();
  }
  public Builder toBuilder() {
    Builder b = new Builder();
    b.name = name; b.icon = icon; b.uri = uri; b.key = key; b.bot = bot; b.important = important;
    return b;
  }
  public String getUri() { return uri; }
  public CharSequence getName() { return name; }
  public Icon getIcon() { return icon; }
  public String getKey() { return key; }
  public boolean isBot() { return bot; }
  public boolean isImportant() { return important; }

  @Override public boolean equals(Object o) {
    if (!(o instanceof Person)) return false;
    Person p = (Person) o;
    return Objects.equals(name, p.name) && (icon == null ? p.icon == null : p.icon != null && icon.toString().equals(p.icon.toString()))
        && Objects.equals(uri, p.uri) && Objects.equals(key, p.key) && bot == p.bot && important == p.important;
  }
  @Override public int hashCode() { return Objects.hash(name, icon == null ? null : icon.toString(), uri, key, bot, important); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel p, int flags) {
    TextUtils.writeToParcel(name, p, flags);
    p.writeTypedObject(icon, 0);
    p.writeString(uri);
    p.writeString(key);
    p.writeBoolean(important);
    p.writeBoolean(bot);
  }
  public static final Creator<Person> CREATOR = new Creator<Person>() {
    @Override public Person createFromParcel(Parcel p) { return new Person(p); }
    @Override public Person[] newArray(int size) { return new Person[size]; }
  };

  public static class Builder {
    private CharSequence name;
    private Icon icon;
    private String uri, key;
    private boolean bot, important;
    public Builder() {}
    public Person.Builder setName(CharSequence name) { this.name = name; return this; }
    public Person.Builder setIcon(Icon icon) { this.icon = icon; return this; }
    public Person.Builder setUri(String uri) { this.uri = uri; return this; }
    public Person.Builder setKey(String key) { this.key = key; return this; }
    public Person.Builder setImportant(boolean on) { important = on; return this; }
    public Person.Builder setBot(boolean on) { bot = on; return this; }
    public Person build() { return new Person(this); }
  }
}
