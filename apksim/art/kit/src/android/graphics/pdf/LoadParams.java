package android.graphics.pdf;

/** What opening a document needs besides the file. */
public final class LoadParams {
  private final String password;
  private LoadParams(String password) { this.password = password; }
  public String getPassword() { return password; }

  public static final class Builder {
    private String password;
    public Builder() {}
    public Builder setPassword(String to) { password = to; return this; }
    public LoadParams build() { return new LoadParams(password); }
  }
}
