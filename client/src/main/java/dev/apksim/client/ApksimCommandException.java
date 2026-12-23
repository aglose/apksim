package dev.apksim.client;

import java.io.IOException;

/**
 * The app answered that a command failed: nothing shows the text, no activity takes the link, a wrong
 * argument. {@link ApksimInstance} throws a plain {@link IOException} when the app has ended or does not answer.
 */
public final class ApksimCommandException extends IOException {
  private static final long serialVersionUID = 1;

  private final String command;
  private final String answer;

  ApksimCommandException(String command, String answer) {
    super(command + ": " + answer);
    this.command = command;
    this.answer = answer;
  }

  /** The command's name. Its arguments, which may be a password, are not kept; the answer may repeat a wrong one. */
  public String command() {
    return command;
  }

  /** The app's answer, such as {@code not found: Continue}. Its wording can change. */
  public String answer() {
    return answer;
  }
}
