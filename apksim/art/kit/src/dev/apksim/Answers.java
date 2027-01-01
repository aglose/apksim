package dev.apksim;

/** For the classes shared with the default engine, which marks a command's failures this way. Here they begin with "error". */
final class Answers {
  private Answers() {}

  static String failed(String answer) {
    return answer.startsWith("error") ? answer : "error: " + answer;
  }
}
