package android.opengl;

/** An OpenGL error as an exception. */
public class GLException extends RuntimeException {
  private final int error;
  public GLException(int error) { this(error, message(error)); }
  public GLException(int error, String message) { super(message); this.error = error; }
  int getError() { return error; }

  private static String message(int error) {
    switch (error) {
      case 0: return "no error";
      case 0x500: return "invalid enum";
      case 0x501: return "invalid value";
      case 0x502: return "invalid operation";
      case 0x503: return "stack overflow";
      case 0x504: return "stack underflow";
      case 0x505: return "out of memory";
      default: return "Unknown error 0x" + Integer.toHexString(error);
    }
  }
}
