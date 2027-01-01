package android.content;

/** How a context is to be made: under which name of the app's own its use of private data is recorded. */
public final class ContextParams {
  private final String tag;
  private final AttributionSource next;
  private final boolean register;
  private ContextParams(Builder b) { tag = b.tag; next = b.next; register = b.register; }
  public String getAttributionTag() { return tag; }
  public AttributionSource getNextAttributionSource() { return next; }
  public boolean shouldRegisterAttributionSource() { return register; }

  public static final class Builder {
    private String tag;
    private AttributionSource next;
    private boolean register;
    public Builder() {}
    public Builder(ContextParams from) { tag = from.tag; next = from.next; register = from.register; }
    public Builder setAttributionTag(String tag) { this.tag = tag; return this; }
    public Builder setNextAttributionSource(AttributionSource next) { this.next = java.util.Objects.requireNonNull(next); return this; }
    public Builder setShouldRegisterAttributionSource(boolean register) { this.register = register; return this; }
    public ContextParams build() { return new ContextParams(this); }
  }
}
