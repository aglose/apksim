package dev.apksim.peer;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/** Answers another app's question: the question it was asked, and Answer or Decline, which finish with the result. */
public class AnswerActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    String question = getIntent().getStringExtra("question");
    Screen s = new Screen(this, "Answer a question");
    s.line("question: " + (question == null ? "(none)" : question));
    s.line("asked by: " + (getCallingPackage() == null ? "another app" : getCallingPackage()));
    s.button("Answer", true, v -> {
      setResult(RESULT_OK, new Intent().putExtra("answer", "42").putExtra("from", getPackageName()));
      finish();
    });
    s.button("Decline", false, v -> {
      setResult(RESULT_CANCELED);
      finish();
    });
  }
}
