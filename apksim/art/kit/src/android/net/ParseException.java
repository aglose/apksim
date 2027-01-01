package android.net;

/** Text that does not have the form it should. */
public class ParseException extends RuntimeException {
  public String response;
  ParseException(String response) { super(response); this.response = response; }
}
