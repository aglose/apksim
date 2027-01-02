package android.service.quicksettings;

import android.app.PendingIntent;
import android.graphics.drawable.Icon;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;

/** A tile of the quick settings panel. */
public final class Tile implements Parcelable {
  public static final int STATE_ACTIVE = 2, STATE_INACTIVE = 1, STATE_UNAVAILABLE = 0;
  private int state = STATE_ACTIVE;
  private Icon icon;
  private CharSequence label, subtitle, description, stateDescription;
  private PendingIntent click;

  Tile() {}
  public int getState() { return state; }
  public void setState(int state) { this.state = state; }
  public Icon getIcon() { return icon; }
  public void setIcon(Icon icon) { this.icon = icon; }
  public CharSequence getLabel() { return label; }
  public void setLabel(CharSequence label) { this.label = label; }
  public CharSequence getSubtitle() { return subtitle; }
  public void setSubtitle(CharSequence subtitle) { this.subtitle = subtitle; }
  public CharSequence getContentDescription() { return description; }
  public void setContentDescription(CharSequence text) { description = text; }
  public CharSequence getStateDescription() { return stateDescription; }
  public void setStateDescription(CharSequence text) { stateDescription = text; }
  public PendingIntent getActivityLaunchForClick() { return click; }
  public void setActivityLaunchForClick(PendingIntent intent) {
    if (intent != null && !intent.isActivity()) throw new IllegalArgumentException();
    click = intent;
  }
  public void updateTile() {} // no panel shows it: nobody has added the tile
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeTypedObject(icon, flags);
    out.writeTypedObject(click, flags);
    out.writeInt(state);
    TextUtils.writeToParcel(label, out, flags);
    TextUtils.writeToParcel(subtitle, out, flags);
    TextUtils.writeToParcel(description, out, flags);
    TextUtils.writeToParcel(stateDescription, out, flags);
  }
  public static final Parcelable.Creator<Tile> CREATOR = new Parcelable.Creator<Tile>() {
    @Override public Tile createFromParcel(Parcel in) {
      Tile t = new Tile();
      t.icon = in.readTypedObject(Icon.CREATOR);
      t.click = in.readTypedObject(PendingIntent.CREATOR);
      t.state = in.readInt();
      t.label = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      t.subtitle = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      t.description = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      t.stateDescription = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      return t;
    }
    @Override public Tile[] newArray(int size) { return new Tile[size]; }
  };
}
