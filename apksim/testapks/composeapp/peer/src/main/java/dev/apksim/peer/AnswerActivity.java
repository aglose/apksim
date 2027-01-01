package dev.apksim.peer;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.os.Bundle;
import android.widget.TextView;

/**
 * Answers another app's question: the question it was asked, and Answer or Decline, which finish with the result.
 * A request that names a {@code token} extra is answered with that token, so a check can tell one delivery from
 * another; without it the answer stays {@code 42}, as the existing checks expect.
 */
public class AnswerActivity extends Activity {
  private TextView nested;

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
    // Keep the original question pending while this app asks a third one for a result.
    nested = s.line("nested: none");
    s.button("Ask third app", false, v -> {
      nested.setText("nested: waiting");
      try {
        startActivityForResult(new Intent().setClassName("dev.apksim.resultfixture", "dev.apksim.resultfixture.Client"), 1);
      } catch (ActivityNotFoundException e) {
        nested.setText("nested: unavailable");
      }
    });
  }

  @Override
  protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    if (request == 1) nested.setText(result == RESULT_CANCELED ? "nested: cancelled" : "nested: answered");
  }
}
