package com.android.extensions.xr;

/** What became of an asynchronous request. */
public final class XrExtensionResult {
  public static final int XR_RESULT_SUCCESS = 0;
  public static final int XR_RESULT_SUCCESS_NOT_VISIBLE = 1;
  public static final int XR_RESULT_IGNORED_ALREADY_APPLIED = 2;
  public static final int XR_RESULT_ERROR_NOT_ALLOWED = 3;
  public static final int XR_RESULT_ERROR_SYSTEM = 4;

  private final int result;

  public XrExtensionResult(int result) {
    this.result = result;
  }

  public int getResult() {
    return result;
  }
}
