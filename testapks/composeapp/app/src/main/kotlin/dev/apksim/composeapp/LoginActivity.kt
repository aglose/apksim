package dev.apksim.composeapp

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.text.InputType
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/**
 * apksim://login: an app behind a username and password form, for `crawl.py --autofill` (scripts/crawl-check.py's
 * sign-in walks, docs/crawl.md "Signed-in walks"). Signed out it shows the form ("Username", "Password", "Sign
 * in"); the test values below sign in, which is kept in the app's preferences, and the screen then shows "Signed in
 * as tester" with an "Account" button that opens [LoginAccountActivity]. A walk that never signs in finds only the
 * form and its error. With `?clipped=1`, scrolled-out duplicate "Username" and "Sign in" views inside a
 * `clipChildren=false` parent sit earlier in the view tree than the visible form (without persisting sign-in state),
 * exercising Autofill's preference for on-screen matches. With `?belowFold=1`, the form is in a `ScrollView` with a
 * tall spacer pushing its only "Password" field and "Sign in" button below the fold (also without persisting sign-in
 * state), exercising Autofill's fallback to an off-screen direct match. Plain views; the values are this test app's
 * own, not anyone's.
 */
class LoginActivity : Activity() {
  private var clippedMode = false
  private var belowFoldMode = false
  private var ephemeralUser: String? = null

  private val ephemeralMode: Boolean get() = clippedMode || belowFoldMode

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    clippedMode = intent?.data?.getQueryParameter("clipped") == "1"
    belowFoldMode = intent?.data?.getQueryParameter("belowFold") == "1"
    show()
  }

  private fun show() {
    val user = if (ephemeralMode) ephemeralUser else user(this)
    val page = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      setPadding(48, 160, 48, 48)
      if (clippedMode) clipChildren = false
    }
    if (user == null) {
      val error = TextView(this)
      if (clippedMode) {
        val clippedContent = LinearLayout(this).apply {
          orientation = LinearLayout.VERTICAL
          clipChildren = false
          addView(EditText(this@LoginActivity).apply {
            hint = "Username"
            inputType = InputType.TYPE_CLASS_TEXT
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 120)
          })
          addView(Button(this@LoginActivity).apply {
            text = "Sign in"
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 120)
            setOnClickListener { error.text = "Clicked clipped Sign in" }
          })
          addView(View(this@LoginActivity), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 300))
        }
        val clippedScroll = ScrollView(this).apply { addView(clippedContent) }
        page.addView(clippedScroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 120))
        page.post { clippedScroll.scrollTo(0, 260) }
      }
      page.addView(TextView(this).apply { text = "Sign in to continue"; textSize = 24f })
      val name = EditText(this).apply { hint = "Username"; inputType = InputType.TYPE_CLASS_TEXT }
      val password = EditText(this).apply {
        hint = "Password"
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
      }
      page.addView(name)
      if (belowFoldMode) {
        page.addView(View(this), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 2000))
      }
      page.addView(password)
      page.addView(Button(this).apply {
        text = "Sign in"
        setOnClickListener {
          if (name.text.toString() == TEST_USER && password.text.toString() == TEST_PASSWORD) {
            if (ephemeralMode) ephemeralUser = TEST_USER
            else prefs(this@LoginActivity).edit().putString("user", TEST_USER).commit()
            show()
          } else {
            error.text = "Wrong username or password"
          }
        }
      })
      page.addView(error)
    } else {
      page.addView(TextView(this).apply { text = "Signed in as $user"; textSize = 24f })
      page.addView(Button(this).apply {
        text = "Account"
        setOnClickListener { startActivity(Intent(this@LoginActivity, LoginAccountActivity::class.java)) }
      })
      // The crawler's skip list keeps it from tapping this.
      page.addView(Button(this).apply {
        text = "Sign out"
        setOnClickListener {
          if (ephemeralMode) ephemeralUser = null
          else prefs(this@LoginActivity).edit().remove("user").commit()
          show()
        }
      })
    }
    setContentView(if (belowFoldMode && user == null) ScrollView(this).apply { addView(page) } else page)
  }

  companion object {
    const val TEST_USER = "tester"
    const val TEST_PASSWORD = "apksim-test"

    fun prefs(c: Context) = c.getSharedPreferences("login", Context.MODE_PRIVATE)

    fun user(c: Context): String? = prefs(c).getString("user", null)
  }
}

/** Behind [LoginActivity]'s sign-in: a screen only a signed-in walk finds. */
class LoginAccountActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      setPadding(48, 160, 48, 48)
      addView(TextView(this@LoginAccountActivity).apply {
        text = "Account: ${LoginActivity.user(this@LoginAccountActivity) ?: "signed out"}"
        textSize = 24f
      })
      addView(TextView(this@LoginAccountActivity).apply { text = "Plan: free" })
    })
  }
}
