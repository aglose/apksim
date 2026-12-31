package android.graphics.pdf;

/** How a page is drawn: for a screen or for print, with which annotations and with or without a form's fields. */
public final class RenderParams {
  public static final int RENDER_MODE_FOR_DISPLAY = 1, RENDER_MODE_FOR_PRINT = 2;
  public static final int FLAG_RENDER_TEXT_ANNOTATIONS = 2, FLAG_RENDER_HIGHLIGHT_ANNOTATIONS = 4,
      FLAG_RENDER_STAMP_ANNOTATIONS = 8, FLAG_RENDER_FREETEXT_ANNOTATIONS = 16;
  public static final int RENDER_FORM_CONTENT_ENABLED = 1, RENDER_FORM_CONTENT_DISABLED = 2, RENDER_FORM_CONTENT_DEFAULT = 3;
  private static final int ALL = 30;

  private final int mode, flags, form;
  private RenderParams(int mode, int flags, int form) {
    this.mode = mode;
    this.flags = flags;
    this.form = form;
  }
  public int getRenderMode() { return mode; }
  public int getRenderFlags() { return flags; }
  public int getRenderFormContentMode() { return form; }

  public static final class Builder {
    private final int mode;
    private int flags, form = RENDER_FORM_CONTENT_DEFAULT;
    public Builder(int renderMode) { mode = renderMode; }
    public Builder setRenderFlags(int to) { return setRenderFlags(to, ALL); }
    public Builder setRenderFlags(int to, int mask) {
      mask &= ALL;
      flags = flags & ~mask | to & mask;
      return this;
    }
    public Builder setRenderFormContentMode(int to) { form = to; return this; }
    public RenderParams build() { return new RenderParams(mode, flags, form); }
  }
}
