package dev.apksim.composeapp.upgrade

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.AnimatorSet
import android.animation.LayoutTransition
import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PointF
import android.graphics.Rect
import android.graphics.Typeface
import android.os.Bundle
import android.text.Layout
import android.text.SpannableString
import android.text.Spanned
import android.text.StaticLayout
import android.text.TextUtils
import android.text.method.LinkMovementMethod
import android.text.style.BackgroundColorSpan
import android.text.style.ClickableSpan
import android.text.style.LeadingMarginSpan
import android.text.style.RelativeSizeSpan
import android.text.style.ReplacementSpan
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction
import android.view.animation.LinearInterpolator
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.CheckBox
import android.widget.DatePicker
import android.widget.EditText
import android.widget.GridLayout
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.NumberPicker
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.RatingBar
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.Switch
import android.widget.TextView
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.Calendar
import java.util.GregorianCalendar
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** The classic View toolkit: text layout, widgets, measurement, accessibility nodes and animation end states. */
@RunWith(AndroidJUnit4::class)
class ViewsUpgradeTest {
  private lateinit var screen: ViewScreen
  private val log = mutableListOf<String>()

  @Before
  fun open() {
    screen = ViewScreen()
  }

  @After
  fun close() {
    screen.close()
  }

  private fun taken(): List<String> = screen.onMain { log.toList().also { log.clear() } }

  /** A monospace TextView [columns] characters wide, where a line's length can be counted. */
  private fun columns(columns: Int, words: CharSequence, configure: TextView.() -> Unit = {}): TextView = screen.show(
      width = ViewScreen.WRAP, height = ViewScreen.WRAP) { c ->
    TextView(c).apply {
      typeface = Typeface.MONOSPACE
      setTextSize(TypedValue.COMPLEX_UNIT_PX, 40f)
      includeFontPadding = false
      breakStrategy = Layout.BREAK_STRATEGY_SIMPLE
      width = ceil(columns * paint.measureText("m")).toInt()
      text = words
      configure()
    }
  }

  private fun TextView.lines() = (0 until layout.lineCount).map { text.substring(layout.getLineStart(it), layout.getLineEnd(it)) }

  /** Lines break at spaces, which may hang over the edge, or inside a word wider than the line; the height follows. */
  @Test
  fun textWrapsAtWordsAndGrowsTheView() {
    val view = columns(9, "aaaa bbbb cccc dddd")
    screen.onMain {
      assertEquals(listOf("aaaa bbbb ", "cccc dddd"), view.lines())
      assertEquals(view.layout.getLineBottom(1), view.height)
    }
    val two = view.height
    screen.change(view) { view.text = "aaaa bbbbb" + "x".repeat(20) }
    screen.onMain { assertEquals(listOf("aaaa ", "bbbbbxxxx", "xxxxxxxxx", "xxxxxxx"), view.lines()) }
    assertEquals(2 * two, view.height)
    screen.change(view) { view.maxLines = 3 }
    assertEquals(view.layout.getLineTop(3), view.height)
    screen.change(view) { view.text = "a\nb\n"; view.maxLines = 10 }
    screen.onMain { assertEquals(listOf("a\n", "b\n", ""), view.lines()) }
  }

  /** The ellipsis takes the place of as few characters as it can, at the side asked for, and of none when all fits. */
  @Test
  fun theEllipsisHidesOnlyWhatDoesNotFit() {
    val words = "abcdefghijklmnop"
    val view = columns(9, words) { isSingleLine = true }
    val fits = screen.onMain { floor((view.width - view.paint.measureText("\u2026")) / view.paint.measureText("m")).toInt() }
    val hidden = words.length - fits
    fun ellipsis(where: TextUtils.TruncateAt, lines: Int = 1): Pair<Int, Int> {
      screen.change(view) { view.ellipsize = where }
      return screen.onMain { view.layout.getEllipsisStart(lines - 1) to view.layout.getEllipsisCount(lines - 1) }
    }
    assertEquals(fits to hidden, ellipsis(TextUtils.TruncateAt.END))
    assertEquals(0 to hidden, ellipsis(TextUtils.TruncateAt.START))
    val middle = ellipsis(TextUtils.TruncateAt.MIDDLE)
    assertEquals(hidden, middle.second)
    assertEquals("as much before as after", fits / 2f, middle.first.toFloat(), 1f)
    screen.change(view) { view.isSingleLine = false; view.maxLines = 2; view.text = "aaaa bbbb $words" }
    val last = ellipsis(TextUtils.TruncateAt.END, lines = 2)
    assertEquals(fits to hidden, last)
    screen.change(view) { view.text = "aaaa bbbb cccc" }
    assertEquals(0, ellipsis(TextUtils.TruncateAt.END, lines = 2).second)
  }

  /** Auto-sizing picks the largest of its steps at which the whole text fits the box. */
  @Test
  fun autoSizePicksTheLargestSizeThatFits() {
    val view = screen.show(width = 400, height = 160) { c ->
      TextView(c).apply { text = "Hi"; setAutoSizeTextTypeUniformWithConfiguration(10, 100, 10, TypedValue.COMPLEX_UNIT_PX) }
    }
    fun largest(): Float = screen.onMain {
      (100 downTo 10 step 10).first { size ->
        val paint = android.text.TextPaint(view.paint).apply { textSize = size.toFloat() }
        val text = view.text
        StaticLayout.Builder.obtain(text, 0, text.length, paint, 400).setIncludePad(view.includeFontPadding)
          .setUseLineSpacingFromFallbacks(true).setBreakStrategy(view.breakStrategy)
          .setHyphenationFrequency(view.hyphenationFrequency).build().height <= 160
      }.toFloat()
    }
    val sizes = listOf("Hi", "Some more words here", "Some more words here, and then a good many more of them after those").map {
      screen.change(view) { view.text = it }
      assertEquals(it, largest(), view.textSize, 0f)
      view.textSize
    }
    assertTrue("a longer text is smaller: $sizes", sizes[0] > sizes[1] && sizes[1] > sizes[2])
  }

  /** A soft hyphen shows only where the line breaks at it, and only then takes a character's width. */
  @Test
  fun aSoftHyphenBreaksAWord() {
    val word = "extra\u00ADordinary"
    val view = columns(9, word) { hyphenationFrequency = Layout.HYPHENATION_FREQUENCY_NORMAL }
    val m = screen.onMain { view.paint.measureText("m") }
    screen.onMain {
      assertEquals(listOf("extra\u00AD", "ordinary"), view.lines())
      assertEquals("extra and its hyphen", 6 * m, view.layout.getLineWidth(0), 1f)
    }
    screen.change(view) { view.width = ceil(14 * m).toInt() }
    screen.onMain {
      assertEquals(listOf(word), view.lines())
      assertEquals("with no hyphen", 13 * m, view.layout.getLineWidth(0), 1f)
    }
  }

  /** Spans paint, size and replace exactly their own characters. */
  @Test
  fun spansChangeOnlyTheirCharacters() {
    val view = columns(12, "") { setTextColor(Color.TRANSPARENT); setBackgroundColor(Color.WHITE) }
    val m = view.paint.measureText("m")
    val spans = SpannableString("abcdefgh").apply {
      setSpan(BackgroundColorSpan(Color.RED), 2, 4, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
      setSpan(RelativeSizeSpan(2f), 4, 5, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
      setSpan(object : ReplacementSpan() {
        override fun getSize(p: Paint, t: CharSequence, s: Int, e: Int, fm: Paint.FontMetricsInt?) = 30
        override fun draw(canvas: Canvas, t: CharSequence, s: Int, e: Int, x: Float, top: Int, y: Int, bottom: Int, p: Paint) =
          canvas.drawRect(x, top.toFloat(), x + 30, bottom.toFloat(), Paint().apply { color = Color.BLUE })
      }, 5, 7, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
    }
    val plain = view.height
    screen.change(view) { view.text = spans }
    screen.onMain {
      val l = view.layout
      assertEquals(listOf(2 * m, 4 * m, 6 * m, 6 * m + 30), listOf(2, 4, 5, 7).map { l.getPrimaryHorizontal(it) })
      assertEquals(7 * m + 30, l.getLineWidth(0), 0.5f)
      assertTrue("a double size line: ${view.height} of $plain", view.height in 2 * plain - 2..2 * plain + 2)
      val drawn = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
      view.draw(Canvas(drawn))
      val colors = listOf(1 * m, 2 * m + 2, 4 * m - 2, 4 * m + 2, 6 * m - 2, 6 * m + 2, 6 * m + 28, 6 * m + 32)
        .map { drawn.getPixel(it.roundToInt(), view.height / 2) }
      assertEquals(listOf(Color.WHITE, Color.RED, Color.RED, Color.WHITE, Color.WHITE, Color.BLUE, Color.BLUE, Color.WHITE), colors)
      drawn.recycle()
    }
    screen.change(view) {
      view.text = SpannableString("aaaa bbbb cccc").apply {
        setSpan(LeadingMarginSpan.Standard(50, 20), 0, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
      }
    }
    screen.onMain { assertEquals(listOf(50f, 20f), listOf(0, 1).map { view.layout.getPrimaryHorizontal(view.layout.getLineStart(it)) }) }
  }

  /** A tap on a link's characters clicks that link; one on the text around them clicks none. */
  @Test
  fun aLinkIsClickedOnItsOwnCharacters() {
    val words = "read the terms and the rules"
    val view = columns(16, words) {
      text = SpannableString(words).apply {
        for (link in listOf("terms", "rules")) setSpan(object : ClickableSpan() {
          override fun onClick(widget: View) { log += link }
        }, words.indexOf(link), words.indexOf(link) + link.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
      }
      movementMethod = LinkMovementMethod.getInstance()
    }
    for (word in listOf("read", "terms", "and", "rules")) {
      val at = words.indexOf(word) + 1
      val point = screen.onMain {
        val line = view.layout.getLineForOffset(at)
        PointF(view.layout.getPrimaryHorizontal(at) + 5, (view.layout.getLineTop(line) + view.layout.getLineBottom(line)) / 2f)
      }
      screen.tap(screen.at(view, point.x, point.y))
      screen.pass(50)
      assertEquals("after a tap on $word", if (word in listOf("terms", "rules")) listOf(word) else emptyList(), taken())
    }
  }

  /** Hebrew runs from the right edge, and a right-to-left row puts its first child and every start margin there. */
  @Test
  fun rightToLeftTextAndLayoutStartAtTheRight() {
    lateinit var text: TextView
    lateinit var first: View
    lateinit var second: View
    val row = screen.show(width = 600, height = 300) { c ->
      text = TextView(c).apply { this.text = "\u05E9\u05DC\u05D5\u05DD abc" }
      first = View(c)
      second = View(c)
      LinearLayout(c).apply {
        layoutDirection = View.LAYOUT_DIRECTION_RTL
        setPaddingRelative(7, 0, 0, 0)
        addView(first, LinearLayout.LayoutParams(100, 50).apply { marginStart = 10 })
        addView(second, LinearLayout.LayoutParams(60, 50))
        addView(text, LinearLayout.LayoutParams(0, ViewScreen.WRAP, 1f))
      }
    }
    fun edges(v: View) = v.left to v.right
    screen.onMain {
      assertEquals(listOf(483 to 583, 423 to 483, 0 to 423), listOf(first, second, text).map(::edges))
      val l = text.layout
      assertEquals(Layout.DIR_RIGHT_TO_LEFT, l.getParagraphDirection(0))
      assertEquals("the line starts at the right edge", 423f, l.getLineRight(0), 0.5f)
      assertEquals(423f, l.getPrimaryHorizontal(0), 0.5f)
      assertEquals("abc keeps its own direction", listOf(true, false), listOf(1, 6).map { l.isRtlCharAt(it) })
      assertTrue("a before c", l.getPrimaryHorizontal(6) < l.getPrimaryHorizontal(7))
    }
    screen.change(row) { row.layoutDirection = View.LAYOUT_DIRECTION_LTR; text.textDirection = View.TEXT_DIRECTION_LTR }
    screen.onMain {
      assertEquals(listOf(17 to 117, 117 to 177, 177 to 600), listOf(first, second, text).map(::edges))
      assertEquals(Layout.DIR_LEFT_TO_RIGHT, text.layout.getParagraphDirection(0))
      assertEquals(0f, text.layout.getLineLeft(0), 0.5f)
    }
  }

  /** Weights share what the fixed children leave, a shared baseline lines up unequal texts, a grid cell spans its columns. */
  @Test
  fun layoutsShareTheirSpaceExactly() {
    val cells = mutableListOf<View>()
    val texts = mutableListOf<TextView>()
    lateinit var grid: GridLayout
    screen.show(width = 600, height = 800) { c ->
      val row = LinearLayout(c).apply {
        for ((width, weight) in listOf(100 to 0f, 0 to 1f, 0 to 3f)) {
          addView(View(c).also { cells += it }, LinearLayout.LayoutParams(width, 40, weight))
        }
      }
      val line = LinearLayout(c).apply {
        for (size in listOf(20f, 60f)) addView(TextView(c).apply { text = "base"; setTextSize(TypedValue.COMPLEX_UNIT_PX, size); texts += this })
      }
      grid = GridLayout(c).apply {
        columnCount = 3
        for ((column, span) in listOf(0 to 1, 1 to 2, 0 to 3)) {
          val rowSpec = GridLayout.spec(if (span == 3) 1 else 0)
          addView(View(c), GridLayout.LayoutParams(rowSpec, GridLayout.spec(column, span, GridLayout.FILL, span.toFloat())).apply {
            width = 0
            height = 30 * span
          })
        }
      }
      LinearLayout(c).apply {
        orientation = LinearLayout.VERTICAL
        addView(row)
        addView(line)
        addView(grid, LinearLayout.LayoutParams(600, ViewScreen.WRAP))
      }
    }
    screen.onMain {
      assertEquals(listOf(0 to 100, 100 to 225, 225 to 600), cells.map { it.left to it.right })
      assertTrue("the small text is pushed down", texts[0].top > 0)
      assertEquals(texts[1].top + texts[1].baseline, texts[0].top + texts[0].baseline)
      val placed = (0 until 3).map { grid.getChildAt(it).run { Rect(left, top, right, bottom) } }
      assertEquals(60, placed[2].top)
      assertEquals(600, placed[2].width())
      assertEquals(placed[0].right, placed[1].left)
      assertEquals(600, placed[0].width() + placed[1].width())
      assertEquals(150, grid.height)
    }
  }

  /** A box, a switch and a group of radio buttons change by a tap and tell their listeners once; a group checks one. */
  @Test
  fun checkedStatesFollowTaps() {
    lateinit var box: CheckBox
    lateinit var toggle: Switch
    lateinit var group: RadioGroup
    val radios = mutableListOf<RadioButton>()
    val column = screen.show { c ->
      box = CheckBox(c).apply { text = "Box"; setOnCheckedChangeListener { _, on -> log += "box $on" } }
      toggle = Switch(c).apply { text = "Switch"; isChecked = true; setOnCheckedChangeListener { _, on -> log += "switch $on" } }
      group = RadioGroup(c).apply {
        repeat(3) { i -> addView(RadioButton(c).apply { text = "Radio $i"; id = View.generateViewId(); radios += this }) }
        setOnCheckedChangeListener { _, id -> log += "radio ${radios.indexOfFirst { it.id == id }}" }
      }
      LinearLayout(c).apply { orientation = LinearLayout.VERTICAL; addView(box); addView(toggle); addView(group) }
    }
    fun tapped(v: View): List<String> {
      screen.tap(screen.center(v))
      screen.pass(50)
      return taken()
    }
    assertEquals(listOf("box true"), tapped(box))
    assertEquals(listOf("box false"), tapped(box))
    assertEquals(listOf("switch false"), tapped(toggle))
    assertEquals(listOf("radio 1"), tapped(radios[1]))
    assertEquals(listOf(false, true, false), screen.onMain { radios.map { it.isChecked } })
    assertEquals(listOf("radio 2"), tapped(radios[2]))
    assertEquals(listOf(false, false, true), screen.onMain { radios.map { it.isChecked } })
    assertEquals("a checked one stays checked", emptyList<String>(), tapped(radios[2]))
    screen.change(column) { box.isEnabled = false }
    assertEquals("disabled", emptyList<String>(), tapped(box))
    screen.onMain { group.clearCheck() }
    assertEquals(-1, group.checkedRadioButtonId)
  }

  /** A seek bar follows the finger along its track and says who moved it; a rating bar takes the tapped half star. */
  @Test
  fun aSeekBarFollowsTheFinger() {
    lateinit var bar: SeekBar
    lateinit var rating: RatingBar
    screen.show { c ->
      bar = SeekBar(c).apply {
        max = 200
        setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
          override fun onProgressChanged(b: SeekBar, progress: Int, fromUser: Boolean) { log += "$progress $fromUser" }
          override fun onStartTrackingTouch(b: SeekBar) { log += "start" }
          override fun onStopTrackingTouch(b: SeekBar) { log += "stop" }
        })
      }
      rating = RatingBar(c).apply {
        numStars = 5
        stepSize = 0.5f
        setOnRatingBarChangeListener { _, stars, user -> log += "$stars stars $user" }
      }
      LinearLayout(c).apply {
        orientation = LinearLayout.VERTICAL
        addView(bar, LinearLayout.LayoutParams(ViewScreen.MATCH, ViewScreen.WRAP))
        addView(rating, LinearLayout.LayoutParams(ViewScreen.WRAP, ViewScreen.WRAP))
      }
    }
    fun along(v: View, part: Float) =
      screen.at(v, v.paddingLeft + part * (v.width - v.paddingLeft - v.paddingRight), v.height / 2f)
    Touch(screen).run { down(along(bar, 0.25f)); move(along(bar, 0.5f)); move(along(bar, 0.75f), ms = 50); up(50) }
    screen.pass(50)
    val dragged = taken()
    assertEquals("start" to "stop", dragged.first() to dragged.last())
    assertTrue("$dragged", dragged.drop(1).dropLast(1).all { it.endsWith(" true") })
    assertEquals(150f, bar.progress.toFloat(), 1f)
    screen.onMain { bar.progress = 500 }
    assertEquals(listOf("200 false"), taken())
    screen.tap(along(rating, 0.69f))
    screen.until("a rating") { log.any { "stars" in it } }
    assertEquals(listOf("3.5 stars true"), taken().filter { "stars" in it })
  }

  /** A tap below a number picker's middle goes one up, round from the last to the first; a date stays in its range. */
  @Test
  fun pickersStepAndWrapAndStayInRange() {
    val picker = screen.show(width = ViewScreen.WRAP, height = ViewScreen.WRAP) { c ->
      NumberPicker(c).apply {
        minValue = 0
        maxValue = 3
        displayedValues = arrayOf("north", "east", "south", "west")
        value = 2
        wrapSelectorWheel = true
        setOnValueChangedListener { _, old, new -> log += "$old to $new" }
      }
    }
    for (expected in listOf("2 to 3", "3 to 0")) {
      screen.tap(screen.at(picker, picker.width / 2f, picker.height * 0.9f))
      screen.until(expected) { log.isNotEmpty() }
      screen.pass(500)
      assertEquals(listOf(expected), taken())
    }
    screen.tap(screen.at(picker, picker.width / 2f, picker.height * 0.1f))
    screen.until("back to the last") { log.isNotEmpty() }
    assertEquals(listOf("0 to 3"), taken())

    val dates = screen.show { c ->
      DatePicker(c).apply { init(2024, Calendar.JANUARY, 31) { _, y, m, d -> log += "$y-${m + 1}-$d" } }
    }
    fun date() = "${dates.year}-${dates.month + 1}-${dates.dayOfMonth}"
    screen.onMain {
      assertEquals("2024-1-31", date())
      dates.updateDate(2024, Calendar.FEBRUARY, 29)
      assertEquals("2024-2-29", date())
      dates.minDate = GregorianCalendar(2024, Calendar.MARCH, 5).timeInMillis
      assertEquals("the first day allowed", "2024-3-5", date())
      assertEquals(Calendar.MARCH, dates.month)
    }
    assertEquals("2024-2-29", taken().first())
  }

  /** A list keeps the rows ticked by taps when it scrolls away and back, and ticks no recycled one. */
  @Test
  fun aListKeepsItsTicksAsItScrolls() {
    val list = screen.show { c ->
      ListView(c).apply {
        adapter = ArrayAdapter(c, android.R.layout.simple_list_item_multiple_choice, (0 until 100).map { "row $it" })
        choiceMode = ListView.CHOICE_MODE_MULTIPLE
        setOnItemClickListener { _, _, position, _ -> log += "clicked $position" }
      }
    }
    fun row(position: Int) = list.getChildAt(position - list.firstVisiblePosition) as TextView
    for (position in listOf(1, 3)) {
      screen.tap(screen.center(row(position)))
      screen.until("the click") { log.isNotEmpty() }
      assertEquals(listOf("clicked $position"), taken())
    }
    screen.change(list) { list.setSelection(90) }
    screen.until("row 90 is shown") { list.firstVisiblePosition > 50 }
    screen.onMain {
      val rows = list.firstVisiblePosition..list.lastVisiblePosition
      assertEquals("recycled rows are not ticked", emptyList<Int>(), rows.filter { (row(it) as android.widget.Checkable).isChecked })
      assertEquals("the end of the list", list.height - list.paddingBottom, row(99).bottom)
    }
    screen.change(list) { list.setSelection(0) }
    screen.until("row 0 is shown") { list.firstVisiblePosition == 0 }
    screen.onMain {
      assertEquals(listOf(1, 3), (0..5).filter { (row(it) as android.widget.Checkable).isChecked })
      assertEquals(listOf(1, 3), (0 until 100).filter { list.checkedItemPositions[it] })
    }
  }

  /** Each arrow key moves a focused seek bar by its increment, once, and no further than its ends. */
  @Test
  fun aSeekBarStepsWithTheArrowKeys() {
    screen.close()
    screen = ViewScreen(touchMode = false)
    val bar = screen.show(height = ViewScreen.WRAP) { c ->
      SeekBar(c).apply {
        max = 200
        progress = 200
        keyProgressIncrement = 15
        setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
          override fun onProgressChanged(b: SeekBar, progress: Int, fromUser: Boolean) { log += "$progress $fromUser" }
          override fun onStartTrackingTouch(b: SeekBar) { log += "start" }
          override fun onStopTrackingTouch(b: SeekBar) { log += "stop" }
        })
      }
    }
    screen.onMain { assertTrue("focused", bar.requestFocus()) }
    for (key in listOf(KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT)) screen.key(key)
    assertEquals(listOf("185 true", "170 true", "185 true"), taken())
    repeat(2) { screen.key(KeyEvent.KEYCODE_DPAD_RIGHT) }
    assertEquals("to the end and no further", listOf("200 true"), taken())
  }

  /**
   * With no touch mode, arrow keys move a list's selection row by row, Home and End to its ends, and Enter clicks it.
   * The keys are given to the window's root view, so this is the list's own key handling.
   */
  @Test
  fun aListsSelectionFollowsTheKeys() {
    screen.close()
    screen = ViewScreen(touchMode = false)
    val list = screen.show { c ->
      ListView(c).apply {
        adapter = ArrayAdapter(c, android.R.layout.simple_list_item_1, (0 until 100).map { "row $it" })
        setOnItemClickListener { _, _, position, _ -> log += "clicked $position" }
      }
    }
    screen.change(list) { list.requestFocus(); list.setSelection(4) }
    fun after(key: Int): Int {
      screen.key(key)
      return screen.onMain { list.selectedItemPosition }
    }
    val keys = listOf(KeyEvent.KEYCODE_DPAD_DOWN to 5, KeyEvent.KEYCODE_DPAD_DOWN to 6, KeyEvent.KEYCODE_DPAD_UP to 5,
        KeyEvent.KEYCODE_MOVE_END to 99, KeyEvent.KEYCODE_MOVE_HOME to 0)
    assertEquals(keys.map { it.second }, keys.map { after(it.first) })
    screen.change(list) { list.setSelection(50) }
    screen.key(KeyEvent.KEYCODE_DPAD_DOWN)
    screen.onMain {
      val shown = Rect().also { assertTrue(list.selectedView.getLocalVisibleRect(it)) }
      assertEquals("the selected row is shown whole", list.selectedView.height, shown.height())
      assertEquals("row 51", (list.selectedView as TextView).text.toString())
    }
    screen.key(KeyEvent.KEYCODE_ENTER)
    screen.until("Enter's click") { log.isNotEmpty() }
    assertEquals(listOf("clicked 51"), taken())
  }

  /** Focusing a field below the fold scrolls just enough to show the whole of it above the fading edge. */
  @Test
  fun focusScrollsAFieldIntoView() {
    lateinit var field: EditText
    val scroll = screen.show(height = 500) { c ->
      field = EditText(c).apply { showSoftInputOnFocus = false }
      ScrollView(c).apply {
        addView(LinearLayout(c).apply {
          orientation = LinearLayout.VERTICAL
          addView(View(c), LinearLayout.LayoutParams(ViewScreen.MATCH, 2_000))
          addView(field, LinearLayout.LayoutParams(ViewScreen.MATCH, 200))
          addView(View(c), LinearLayout.LayoutParams(ViewScreen.MATCH, 2_000))
        })
      }
    }
    assertFalse("below the fold", screen.onMain { field.getGlobalVisibleRect(Rect()) })
    screen.onMain { field.requestFocus() }
    screen.until("the field is shown") { field.getLocalVisibleRect(Rect()) && Rect().also { field.getLocalVisibleRect(it) }.height() == 200 }
    screen.pass(500)
    val y = screen.onMain { scroll.scrollY }
    val edge = screen.onMain { scroll.verticalFadingEdgeLength }
    assertEquals("the field's bottom above an edge of $edge px", (2_200 - 500 + edge).toFloat(), y.toFloat(), 1f)
    screen.onMain { scroll.scrollTo(0, 100_000) }
    assertEquals("no further than the content", 4_200 - 500, screen.onMain { scroll.scrollY })
  }

  /** What an accessibility service is told about each widget, and what its actions do. */
  @Suppress("DEPRECATION")
  @Test
  fun accessibilityNodesDescribeAndActOnTheWidgets() {
    lateinit var box: CheckBox
    lateinit var bar: SeekBar
    lateinit var field: EditText
    lateinit var title: TextView
    screen.show { c ->
      title = TextView(c).apply { text = "Title"; isAccessibilityHeading = true; accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE }
      box = CheckBox(c).apply {
        text = "Agree"
        stateDescription = "not yet"
        setOnClickListener { log += "clicked" }
      }
      bar = SeekBar(c).apply { max = 10; progress = 4 }
      field = EditText(c).apply { hint = "Name"; setText("abc"); showSoftInputOnFocus = false }
      LinearLayout(c).apply {
        orientation = LinearLayout.VERTICAL
        for (v in listOf(title, box, bar, field)) addView(v, LinearLayout.LayoutParams(ViewScreen.MATCH, ViewScreen.WRAP))
      }
    }
    screen.onMain {
      title.createAccessibilityNodeInfo().run {
        assertTrue("heading", isHeading)
        assertEquals(View.ACCESSIBILITY_LIVE_REGION_POLITE, liveRegion)
        assertFalse(isClickable)
      }
      box.createAccessibilityNodeInfo().run {
        assertEquals(listOf("android.widget.CheckBox", "Agree", "not yet"), listOf(className, text, stateDescription).map { it.toString() })
        assertEquals(listOf(true, false, true), listOf(isCheckable, isChecked, isClickable))
        assertTrue(AccessibilityAction.ACTION_CLICK in actionList)
      }
      assertTrue(box.performAccessibilityAction(AccessibilityNodeInfo.ACTION_CLICK, null))
      assertEquals(listOf("clicked"), log)
      assertTrue("checked after the action", box.createAccessibilityNodeInfo().isChecked)

      bar.createAccessibilityNodeInfo().rangeInfo.run { assertEquals(listOf(0f, 10f, 4f), listOf(min, max, current)) }
      val seven = Bundle().apply { putFloat(AccessibilityNodeInfo.ACTION_ARGUMENT_PROGRESS_VALUE, 7f) }
      assertTrue(bar.performAccessibilityAction(AccessibilityAction.ACTION_SET_PROGRESS.id, seven))
      assertEquals(7, bar.progress)
      bar.progress = 10
      assertFalse("nothing further", AccessibilityAction.ACTION_SCROLL_FORWARD in bar.createAccessibilityNodeInfo().actionList)

      field.createAccessibilityNodeInfo().run {
        assertEquals(listOf("abc", "Name"), listOf(text, hintText).map { it.toString() })
        assertTrue(isEditable)
        assertFalse(isShowingHintText)
      }
      val text = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "from a service") }
      assertTrue(field.performAccessibilityAction(AccessibilityNodeInfo.ACTION_SET_TEXT, text))
      assertEquals("from a service", field.text.toString())
      field.setText("")
      field.createAccessibilityNodeInfo().run {
        assertTrue(isShowingHintText)
        assertEquals("the hint stands for the text", "Name", this.text.toString())
      }

      val custom = AccessibilityAction(View.generateViewId(), "Archive")
      title.accessibilityDelegate = object : View.AccessibilityDelegate() {
        override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
          super.onInitializeAccessibilityNodeInfo(host, info)
          info.addAction(custom)
        }
        override fun performAccessibilityAction(host: View, action: Int, args: Bundle?) =
          if (action == custom.id) true.also { log += "archived" } else super.performAccessibilityAction(host, action, args)
      }
      assertEquals("Archive", title.createAccessibilityNodeInfo().actionList.single { it.id == custom.id }.label)
      assertTrue(title.performAccessibilityAction(custom.id, null))
      assertEquals(listOf("clicked", "archived"), log)
    }
  }

  /** Values read at each step of an animation: going one way from [from] to [to], with steps between the two. */
  private fun assertGradual(what: String, from: Float, to: Float, seen: List<Float>) {
    assertEquals("$what goes one way: $seen", if (from < to) seen.sorted() else seen.sortedDescending(), seen)
    assertTrue("$what passes between $from and $to: $seen", seen.any { it > minOf(from, to) && it < maxOf(from, to) })
    assertTrue("$what stays within $from and $to: $seen", seen.all { it >= minOf(from, to) && it <= maxOf(from, to) })
  }

  /** An animated view gets there step by step, ends exactly where it was sent, runs its end action once, and takes its touches there. */
  @Test
  fun anAnimatedViewIsTouchedWhereItEnds() {
    lateinit var button: Button
    screen.show { c ->
      button = Button(c).apply { setOnClickListener { log += "click" } }
      android.widget.FrameLayout(c).apply { addView(button, android.widget.FrameLayout.LayoutParams(200, 100)) }
    }
    val before = screen.at(button, 20f, 50f)
    val moved = mutableListOf<Float>()
    val faded = mutableListOf<Float>()
    screen.onMain {
      button.animate().translationX(300f).translationY(400f).alpha(0.5f).rotation(90f).setDuration(300)
        .setUpdateListener { moved += button.translationX; faded += button.alpha }.withEndAction { log += "end" }
    }
    screen.until("the animation ends") { log.isNotEmpty() }
    screen.pass(100)
    assertEquals(listOf("end"), taken())
    screen.onMain {
      assertGradual("the move", 0f, 300f, moved)
      assertGradual("the fade", 1f, 0.5f, faded)
      assertEquals(listOf(300f, 400f, 0.5f, 90f), listOf(button.translationX, button.translationY, button.alpha, button.rotation))
      // Turned about its middle (400, 450): 100 wide and 200 high there.
      assertEquals(Rect(350, 350, 450, 550), Rect().also { button.getHitRect(it) })
    }
    screen.tap(before)
    screen.pass(100)
    assertEquals("where it was", emptyList<String>(), taken())
    screen.tap(PointF(before.x - 20 + 400, before.y - 50 + 360))
    screen.until("a click where it is now") { log.isNotEmpty() }
    assertEquals(listOf("click"), taken())
  }

  /** A set plays its animators one after the other; one that is cancelled stays where it was, and tells so before it ends. */
  @Test
  fun animatorSetsPlayInOrderAndCancelInPlace() {
    val view = screen.show(width = 100, height = 100) { c -> View(c) }
    fun listener(name: String) = object : AnimatorListenerAdapter() {
      override fun onAnimationStart(animation: Animator) { log += "$name start" }
      override fun onAnimationCancel(animation: Animator) { log += "$name cancel" }
      override fun onAnimationEnd(animation: Animator) { log += "$name end" }
    }
    screen.onMain {
      val out = ObjectAnimator.ofFloat(view, View.TRANSLATION_X, 0f, 200f).setDuration(100).apply { addListener(listener("out")) }
      val fade = ObjectAnimator.ofFloat(view, View.ALPHA, 1f, 0.25f).setDuration(100).apply {
        repeatCount = 1
        repeatMode = ValueAnimator.REVERSE
        addListener(listener("fade"))
      }
      AnimatorSet().apply { playSequentially(out, fade); addListener(listener("set")); start() }
    }
    screen.until("the set ends") { "set end" in log }
    assertEquals(listOf("out start", "out end", "fade start", "fade end", "set end"), taken() - "set start")
    screen.onMain {
      assertEquals(200f, view.translationX, 0f)
      assertEquals("there and back", 1f, view.alpha, 0.001f)
      ValueAnimator.ofFloat(0f, 80f).setDuration(1_000).run {
        interpolator = LinearInterpolator()
        addUpdateListener { view.translationY = it.animatedValue as Float }
        addListener(listener("move"))
        start()
        currentPlayTime = 250
        cancel()
      }
      assertEquals(20f, view.translationY, 0.01f)
    }
    assertEquals(listOf("move start", "move cancel", "move end"), taken())
  }

  /** A view added to an animated layout fades in while the others make room, both step by step, and both end settled. */
  @Test
  fun aLayoutTransitionMakesRoomForANewView() {
    lateinit var old: View
    lateinit var added: View
    val column = screen.show { c ->
      old = View(c)
      added = View(c)
      LinearLayout(c).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.TOP
        addView(old, LinearLayout.LayoutParams(ViewScreen.MATCH, 100))
      }
    }
    var first = -1f
    val tops = mutableListOf<Float>()
    val alphas = mutableListOf<Float>()
    screen.onMain {
      column.layoutTransition = LayoutTransition().apply {
        // Copies, as the default animators belong to every LayoutTransition. Each step has the values of the one before it.
        for (type in listOf(LayoutTransition.CHANGE_APPEARING, LayoutTransition.APPEARING)) {
          val animator = getAnimator(type).clone() as ValueAnimator
          animator.addUpdateListener { if (type == LayoutTransition.APPEARING) alphas += added.alpha else tops += old.top.toFloat() }
          setAnimator(type, animator)
        }
        setDuration(300)
        addTransitionListener(object : LayoutTransition.TransitionListener {
          private fun name(view: View, type: Int) = (if (view === old) "old " else "new ") +
              mapOf(LayoutTransition.APPEARING to "appearing", LayoutTransition.CHANGE_APPEARING to "moving")[type]
          override fun startTransition(t: LayoutTransition, container: ViewGroup, view: View, type: Int) { log += "${name(view, type)} starts" }
          override fun endTransition(t: LayoutTransition, container: ViewGroup, view: View, type: Int) { log += "${name(view, type)} ends" }
        })
      }
      column.addView(added, 0, LinearLayout.LayoutParams(ViewScreen.MATCH, 150))
      first = added.alpha
    }
    screen.until("both transitions end") { log.count { it.endsWith("ends") } >= 2 && !column.layoutTransition.isRunning }
    assertEquals("not shown before its turn", 0f, first, 0f)
    val told = taken()
    assertEquals(listOf("new appearing starts", "old moving starts"), told.take(2))
    assertEquals(listOf("new appearing ends", "old moving ends"), told.drop(2).sorted())
    screen.onMain {
      // Each view has its end value until its animation's first step takes it back.
      assertGradual("the old view's top", 0f, 150f, tops.dropWhile { it == 150f })
      assertGradual("the new view's alpha", 0f, 1f, alphas.dropWhile { it == 1f })
      assertEquals(listOf(0, 150, 1f), listOf(added.top, added.bottom, added.alpha))
      assertEquals(listOf(150, 250), listOf(old.top, old.bottom))
    }
  }
}
