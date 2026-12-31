package android.app.usage;

import android.os.Parcel;
import android.os.Parcelable;

public final class StorageStats implements Parcelable {
  long code, data, cache, externalCache;

  StorageStats() {}

  public long getAppBytes() { return code; }
  public long getAppBytesByDataType(int dataType) { return dataType == 3 ? code : 0; } // APP_DATA_TYPE_FILE_TYPE_APK
  public long getDataBytes() { return data; }
  public long getCacheBytes() { return cache; }
  public long getExternalCacheBytes() { return externalCache; }

  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel dest, int flags) {
    dest.writeLong(code);
    dest.writeLong(data);
    dest.writeLong(cache);
    dest.writeLong(externalCache);
  }
  public static final Parcelable.Creator<StorageStats> CREATOR = new Parcelable.Creator<StorageStats>() {
    @Override public StorageStats createFromParcel(Parcel in) {
      StorageStats stats = new StorageStats();
      stats.code = in.readLong();
      stats.data = in.readLong();
      stats.cache = in.readLong();
      stats.externalCache = in.readLong();
      return stats;
    }
    @Override public StorageStats[] newArray(int size) { return new StorageStats[size]; }
  };
}
