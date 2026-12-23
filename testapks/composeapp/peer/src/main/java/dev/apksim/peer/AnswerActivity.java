package dev.apksim.peer;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/**
 * Answers another app's question: the question it was asked, and Answer or Decline, which finish with the result.
 * A request that names a {@code token} extra is answered with that token, so a check can tell one delivery from
 * another; without it the answer stays {@code 42}, as the existing checks expect.
 */
public class AnswerActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    String question = getIntent().getStringExtra("question");
    String token = getIntent().getStringExtra("token");
    Screen s = new Screen(this, "Answer a question");
    s.line("question: " + (question == null ? "(none)" : question));
    s.line("asked by: " + (getCallingPackage() == null ? "another app" : getCallingPackage()));
    s.line("token: " + (token == null || token.isEmpty() ? "(none)" : token));
    s.button("Answer", true, v -> {
      String answer = token == null || token.isEmpty() ? "42" : token;
      setResult(RESULT_OK, new Intent().putExtra("answer", answer).putExtra("from", getPackageName()));
      finish();
    });
    s.button("Decline", false, v -> {
      setResult(RESULT_CANCELED);
      finish();
    });
  }
}
