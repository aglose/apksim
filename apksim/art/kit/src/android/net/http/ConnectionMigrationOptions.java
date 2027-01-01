package android.net.http;

/** Settings for moving a connection between networks. This device has one. */
public class ConnectionMigrationOptions {
  public static final int MIGRATION_OPTION_DISABLED = 2, MIGRATION_OPTION_ENABLED = 1,
      MIGRATION_OPTION_UNSPECIFIED = 0;
  private final int network, path, other;
  ConnectionMigrationOptions(Builder b) { network = b.network; path = b.path; other = b.other; }
  public int getDefaultNetworkMigration() { return network; }
  public int getPathDegradationMigration() { return path; }
  public int getAllowNonDefaultNetworkUsage() { return other; }

  public static final class Builder {
    private int network, path, other;
    public Builder() {}
    public Builder setDefaultNetworkMigration(int to) { network = to; return this; }
    public Builder setPathDegradationMigration(int to) { path = to; return this; }
    public Builder setAllowNonDefaultNetworkUsage(int to) { other = to; return this; }
    public ConnectionMigrationOptions build() { return new ConnectionMigrationOptions(this); }
  }
}
