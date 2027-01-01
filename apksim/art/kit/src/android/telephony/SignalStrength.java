package android.telephony;

import android.os.Parcel;
import android.os.Parcelable;
import android.os.SystemClock;
import java.util.ArrayList;
import java.util.List;

/** The radio has no serving cell. Unknown ASU is 99, and unknown dBm values use UNAVAILABLE. */
public final class SignalStrength implements Parcelable {
  private final long timestamp;
  public SignalStrength() { timestamp = SystemClock.elapsedRealtime(); }
  private SignalStrength(long timestamp) { this.timestamp = timestamp; }
  public long getTimestampMillis() { return timestamp; }
  public int getLevel() { return 0; }
  public boolean isGsm() { return true; }
  public int getGsmSignalStrength() { return 99; }
  public int getGsmBitErrorRate() { return Integer.MAX_VALUE; }
  public int getCdmaDbm() { return Integer.MAX_VALUE; }
  public int getCdmaEcio() { return Integer.MAX_VALUE; }
  public int getEvdoDbm() { return Integer.MAX_VALUE; }
  public int getEvdoEcio() { return Integer.MAX_VALUE; }
  public int getEvdoSnr() { return Integer.MAX_VALUE; }
  public List<CellSignalStrength> getCellSignalStrengths() { return new ArrayList<>(); }
  public <T extends CellSignalStrength> List<T> getCellSignalStrengths(Class<T> type) { return new ArrayList<>(); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel p, int flags) { p.writeLong(timestamp); }
  public static final Creator<SignalStrength> CREATOR = new Creator<>() {
    public SignalStrength createFromParcel(Parcel p) { return new SignalStrength(p.readLong()); }
    public SignalStrength[] newArray(int size) { return new SignalStrength[size]; }
  };
}
