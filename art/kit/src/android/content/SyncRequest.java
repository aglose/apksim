package android.content;

import android.accounts.Account;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;

/** What an app asks the content service to sync. The engine takes one and runs nothing: there are no sync adapters. */
public class SyncRequest implements Parcelable {
  private final Account account;
  private final String authority;
  private final Bundle extras;
  private final boolean periodic;
  private final long from, to;

  private SyncRequest(Account account, String authority, Bundle extras, boolean periodic, long from, long to) {
    this.account = account;
    this.authority = authority;
    this.extras = extras;
    this.periodic = periodic;
    this.from = from;
    this.to = to;
  }

  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeBundle(extras);
    out.writeLong(from);
    out.writeLong(to);
    out.writeInt(periodic ? 1 : 0);
    out.writeParcelable(account, flags);
    out.writeString(authority);
  }
  public static final Parcelable.Creator<SyncRequest> CREATOR = new Parcelable.Creator<SyncRequest>() {
    @Override public SyncRequest createFromParcel(Parcel in) {
      Bundle extras = in.readBundle(null);
      long from = in.readLong(), to = in.readLong();
      boolean periodic = in.readInt() != 0;
      Account account = in.readParcelable(Account.class.getClassLoader());
      return new SyncRequest(account, in.readString(), extras, periodic, from, to);
    }
    @Override public SyncRequest[] newArray(int size) { return new SyncRequest[size]; }
  };

  public static class Builder {
    private Account account;
    private String authority;
    private Bundle custom;
    private final Bundle settings = new Bundle();
    private Boolean periodic;
    private long from, to;

    private void kind(boolean periodic) {
      if (this.periodic != null) throw new IllegalArgumentException("Sync type has already been defined.");
      this.periodic = periodic;
    }
    public Builder syncOnce() { kind(false); return this; }
    public Builder syncPeriodic(long pollFrequency, long beforeSeconds) {
      kind(true);
      to = pollFrequency;
      from = beforeSeconds;
      return this;
    }
    public Builder setSyncAdapter(Account account, String authority) {
      if (authority != null && authority.length() == 0) throw new IllegalArgumentException("Authority must be non-empty");
      this.account = account;
      this.authority = authority;
      return this;
    }
    public Builder setExtras(Bundle bundle) { custom = bundle; return this; }
    private Builder set(String key, boolean value) { settings.putBoolean(key, value); return this; }
    public Builder setDisallowMetered(boolean v) { return set("allow_metered", v); }
    public Builder setRequiresCharging(boolean v) { return set("require_charging", v); }
    public Builder setIgnoreSettings(boolean v) { return set(ContentResolver.SYNC_EXTRAS_IGNORE_SETTINGS, v); }
    public Builder setIgnoreBackoff(boolean v) { return set(ContentResolver.SYNC_EXTRAS_IGNORE_BACKOFF, v); }
    public Builder setNoRetry(boolean v) { return set(ContentResolver.SYNC_EXTRAS_DO_NOT_RETRY, v); }
    public Builder setManual(boolean v) {
      return set(ContentResolver.SYNC_EXTRAS_IGNORE_BACKOFF, v).set(ContentResolver.SYNC_EXTRAS_IGNORE_SETTINGS, v);
    }
    public Builder setExpedited(boolean v) { return set(ContentResolver.SYNC_EXTRAS_EXPEDITED, v); }
    public Builder setScheduleAsExpeditedJob(boolean v) { return set(ContentResolver.SYNC_EXTRAS_SCHEDULE_AS_EXPEDITED_JOB, v); }

    public SyncRequest build() {
      if (periodic == null) throw new IllegalArgumentException("Must call either syncOnce() or syncPeriodic()");
      if (account == null && authority == null) throw new IllegalArgumentException("Must specify an adapter with setSyncAdapter(Account, String");
      Bundle extras = custom == null ? new Bundle() : new Bundle(custom);
      extras.putAll(settings);
      return new SyncRequest(account, authority, extras, periodic, from, to);
    }
  }
}
