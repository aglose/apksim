package org.json;

/** A problem with the text or the types of a JSON value. */
public class JSONException extends Exception {
  public JSONException(String message) { super(message); }
  public JSONException(String message, Throwable cause) { super(message, cause); }
  public JSONException(Throwable cause) { super(cause); }
}
