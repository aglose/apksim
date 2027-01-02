package dev.apksim.client;

/**
 * How an instance ended.
 *
 * @param status the launcher's exit status (docs/exit-statuses.md): 0 finished, 10 the app crashed, 11 its main thread
 *     stopped answering, 124 {@code --timeout} ran out
 * @param reason what the launcher's {@code [apksim] exit N: REASON} line says, or "" when it was killed before one
 */
public record ApksimExit(int status, String reason) {
  @Override
  public String toString() {
    return "exit " + status + (reason.isEmpty() ? "" : ": " + reason);
  }
}
