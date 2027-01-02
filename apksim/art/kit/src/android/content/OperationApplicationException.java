package android.content;

/** A batch of provider changes stopped. */
public class OperationApplicationException extends Exception {
  private final int yields;
  public OperationApplicationException() { yields = 0; }
  public OperationApplicationException(String message) { super(message); yields = 0; }
  public OperationApplicationException(String message, Throwable cause) { super(message, cause); yields = 0; }
  public OperationApplicationException(Throwable cause) { super(cause); yields = 0; }
  public OperationApplicationException(int yields) { this.yields = yields; }
  public OperationApplicationException(String message, int yields) { super(message); this.yields = yields; }
  public int getNumSuccessfulYieldPoints() { return yields; }
}
