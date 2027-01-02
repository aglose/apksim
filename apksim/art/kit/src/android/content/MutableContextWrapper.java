package android.content;

/** A wrapper whose base can be replaced, for views kept between activities. */
public class MutableContextWrapper extends ContextWrapper {
  public MutableContextWrapper(Context base) { super(base); }
  public void setBaseContext(Context base) { rebase(this, base); }
  private static native void rebase(ContextWrapper wrapper, Context base);
}
