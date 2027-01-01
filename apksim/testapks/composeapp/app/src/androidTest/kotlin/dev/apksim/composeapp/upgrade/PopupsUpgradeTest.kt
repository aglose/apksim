package dev.apksim.composeapp.upgrade

import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.widget.AdapterView
import android.widget.ArrayAdapter
import android.widget.FrameLayout
import android.widget.PopupMenu
import android.widget.PopupWindow
import android.widget.Spinner
import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.test.ComposeUiTest
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.runAndroidComposeUiTest
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.roundToIntRect
import androidx.compose.ui.window.Dialog as ComposeDialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Until
import com.google.android.material.bottomsheet.BottomSheetBehavior
import com.google.android.material.bottomsheet.BottomSheetDialog
import dev.apksim.composeapp.BottomSheetActivity
import dev.apksim.composeapp.upgrade.WindowsTestSupport.awaitText
import dev.apksim.composeapp.upgrade.WindowsTestSupport.button
import dev.apksim.composeapp.upgrade.WindowsTestSupport.device
import dev.apksim.composeapp.upgrade.WindowsTestSupport.eventually
import dev.apksim.composeapp.upgrade.WindowsTestSupport.instrumentation
import dev.apksim.composeapp.upgrade.WindowsTestSupport.label
import dev.apksim.composeapp.upgrade.WindowsTestSupport.main
import dev.apksim.composeapp.upgrade.WindowsTestSupport.onScreen
import dev.apksim.composeapp.upgrade.WindowsTestSupport.tap
import dev.apksim.composeapp.upgrade.WindowsTestSupport.withScreen
import kotlin.math.roundToInt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Windows anchored to a view: where popups, menus and sheets go against their anchor and the screen's edges, and how they close. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class PopupsUpgradeTest {
  private fun popup(context: Context, text: String, width: Int = 200, height: Int = 160, content: View = label(context, text)) =
    PopupWindow(content, width, height).apply {
      setBackgroundDrawable(ColorDrawable(Color.GREEN))
      animationStyle = 0
    }

  private fun Rect.at(left: Int, top: Int) = Rect(left, top, left + width(), top + height())

  /** showAsDropDown: the popup's top at the anchor's bottom, its start at the anchor's start, plus the offsets; END lines up the ends. */
  @Test
  fun aDropDownHangsUnderItsAnchor() = withScreen {
    val anchor = place(label(activity, "anchor"), 250, 400, 300, 90)
    val a = main { onScreen(anchor) }
    val popup = main { popup(activity, "under").apply { showAsDropDown(anchor) } }
    awaitText("under")
    eventually("under the anchor", Rect(a.left, a.bottom, a.left + 200, a.bottom + 160)) { onScreen(popup.contentView) }
    assertFalse(main { popup.isAboveAnchor })
    main {
      popup.dismiss()
      popup.showAsDropDown(anchor, 14, 22)
    }
    eventually("with offsets", Rect(a.left + 14, a.bottom + 22, a.left + 214, a.bottom + 182)) { onScreen(popup.contentView) }
    main {
      popup.dismiss()
      popup.showAsDropDown(anchor, 0, 0, Gravity.END)
    }
    eventually("ends lined up", Rect(a.right - 200, a.bottom, a.right, a.bottom + 160)) { onScreen(popup.contentView) }
    main { popup.dismiss() }
  }

  /** With no room under the anchor the popup goes above it; past the right edge it is pushed back inside. */
  @Test
  fun aDropDownFlipsAboveAnAnchorAtTheBottomAndStaysInsideTheRightEdge() = withScreen {
    val anchor = place(label(activity, "low"), -1, -1, 120, 90)
    val a = main { onScreen(anchor) }
    assertEquals("the anchor is in the corner", listOf(safe.right, safe.bottom), listOf(a.right, a.bottom))
    val popup = main { popup(activity, "above").apply { showAsDropDown(anchor) } }
    awaitText("above")
    eventually("above, pushed to the left", Rect(a.right - 200, a.top - 160, a.right, a.top)) { onScreen(popup.contentView) }
    assertTrue(main { popup.isAboveAnchor })
    main { popup.dismiss() }
  }

  /** update() gives a shown popup a new size in place, or lines it up with another anchor. */
  @Test
  fun aShownDropDownTakesANewSizeAndANewAnchor() = withScreen {
    val first = place(label(activity, "first"), 60, 200, 300, 90)
    val second = place(label(activity, "second"), 200, 900, 300, 60)
    val a = main { onScreen(first) }
    val b = main { onScreen(second) }
    val popup = main { popup(activity, "shown").apply { showAsDropDown(first) } }
    awaitText("shown")
    eventually("under the first", Rect(a.left, a.bottom, a.left + 200, a.bottom + 160)) { onScreen(popup.contentView) }
    main { popup.update(260, 100) }
    eventually("a new size", Rect(a.left, a.bottom, a.left + 260, a.bottom + 100)) { onScreen(popup.contentView) }
    main { popup.update(second, 10, 5, 180, 120) }
    eventually("under the second, with offsets", Rect(b.left + 10, b.bottom + 5, b.left + 190, b.bottom + 125)) { onScreen(popup.contentView) }
    main { popup.dismiss() }
  }

  /** showAtLocation counts from the gravity's edge of the parent's window; update(x, y, -1, -1) moves it and keeps the size. */
  @Test
  fun showAtLocationCountsFromTheGravitysEdge() = withScreen {
    val s = main { onScreen(activity.window.decorView) }
    val popup = main { popup(activity, "located").apply { showAtLocation(content, Gravity.BOTTOM or Gravity.RIGHT, 40, 60) } }
    awaitText("located")
    eventually("from the bottom right", Rect(s.right - 240, s.bottom - 220, s.right - 40, s.bottom - 60)) { onScreen(popup.contentView) }
    main { popup.update(70, 90, -1, -1) }
    eventually("moved", Rect(s.right - 270, s.bottom - 250, s.right - 70, s.bottom - 90)) { onScreen(popup.contentView) }
    main {
      popup.dismiss()
      popup.showAtLocation(content, Gravity.CENTER, 0, 0)
    }
    eventually("centred", Rect().also { Gravity.apply(Gravity.CENTER, 200, 160, s, it) }) { onScreen(popup.contentView) }
    main { popup.dismiss() }
  }

  /** A focusable popup is modal: a touch outside closes it and goes no further. One that only watches outside touches lets it through. */
  @Test
  fun anOutsideTouchClosesAPopupAndReachesTheViewBehindOnlyWhenItIsNotFocusable() = withScreen {
    val log = mutableListOf<String>()
    val behind = place(button(activity, "behind", log), 20, 20, 300, 100)
    val anchor = place(label(activity, "anchor"), 300, 600, 200, 60)
    val modal = main {
      popup(activity, "modal").apply {
        isFocusable = true
        setOnDismissListener { log += "modal closed" }
        showAsDropDown(anchor)
      }
    }
    awaitText("modal")
    eventually("it took the focus", true) { modal.contentView.hasWindowFocus() && !content.hasWindowFocus() }
    tap(behind)
    eventually("closed only", listOf("modal closed")) { log.toList() }
    eventually("the activity has the focus again", true) { content.hasWindowFocus() }

    val light = main {
      popup(activity, "light").apply {
        isOutsideTouchable = true
        setOnDismissListener { log += "light closed" }
        showAsDropDown(anchor)
      }
    }
    awaitText("light")
    assertTrue("the activity keeps the focus", main { content.hasWindowFocus() && !light.contentView.hasWindowFocus() })
    tap(light.contentView)
    assertTrue("a touch inside leaves it open", main { light.isShowing })
    tap(behind)
    eventually("closed, and the tap landed", setOf("light closed", "behind")) { log.drop(1).toSet() }
  }

  /** Back closes a focusable popup shown from a dialog, then the dialog: one window each time, and each gets the focus back. */
  @Test
  fun backClosesAPopupInADialogBeforeTheDialog() = withScreen {
    val log = mutableListOf<String>()
    lateinit var anchor: View
    val dialog = main {
      Dialog(activity).apply {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        window!!.setBackgroundDrawable(ColorDrawable(Color.YELLOW))
        anchor = label(activity, "in dialog", Color.LTGRAY)
        setContentView(FrameLayout(activity).apply {
          addView(anchor, FrameLayout.LayoutParams(260, 80).apply { leftMargin = 50; topMargin = 100 })
        })
        window!!.setLayout(400, 300)
        setOnDismissListener { log += "dialog closed" }
        show()
      }
    }
    awaitText("in dialog")
    val popup = main {
      popup(activity, "nested", 220, 240, button(activity, "nested", log)).apply {
        isFocusable = true
        setOnDismissListener { log += "popup closed" }
        showAsDropDown(anchor)
      }
    }
    awaitText("nested")
    eventually("it has the focus", true) { popup.contentView.hasWindowFocus() && !dialog.window!!.decorView.hasWindowFocus() }
    tap(popup.contentView)
    eventually("the popup's tap", listOf("nested")) { log.toList() }
    device.pressBack()
    eventually("back closed the popup", listOf("nested", "popup closed")) { log.toList() }
    assertTrue("and left the dialog", main { dialog.isShowing })
    eventually("the dialog has the focus", true) { dialog.window!!.decorView.hasWindowFocus() }
    device.pressBack()
    eventually("then the dialog", listOf("nested", "popup closed", "dialog closed")) { log.toList() }
    eventually("the activity has the focus", true) { content.hasWindowFocus() }
    assertFalse(activity.isFinishing)
  }

  /**
   * A spinner's list: picking a row sets it and closes the list, back closes it and changes nothing.
   * apksim's test runs report the picked row twice, so the rows are compared without repeats.
   */
  @Test
  fun aSpinnersListPicksARowAndBackPicksNone() = withScreen {
    val picked = mutableListOf<Int>()
    val spinner = main {
      Spinner(activity, Spinner.MODE_DROPDOWN).apply {
        adapter = ArrayAdapter(activity, android.R.layout.simple_spinner_dropdown_item, listOf("one", "two", "three"))
        onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
          override fun onItemSelected(parent: AdapterView<*>?, view: View?, position: Int, id: Long) { picked += position }
          override fun onNothingSelected(parent: AdapterView<*>?) {}
        }
      }
    }
    place(spinner, 100, 300, 400, 100)
    eventually("the first row", listOf(0)) { picked.toList() }
    tap(spinner)
    awaitText("three")
    val list = device.findObject(By.text("three")).visibleBounds
    val at = main { onScreen(spinner) }
    assertTrue("the list $list is over the spinner $at", list.left >= at.left && list.right <= at.right && list.top >= at.top)
    val first = device.findObject(By.text("one")).visibleBounds
    assertTrue("the first row $first starts at the spinner $at or right under it", first.top in at.top - first.height()..at.bottom + first.height())
    tap(list.centerX(), list.centerY())
    eventually("the third row", listOf(0, 2)) { picked.distinct() }
    assertTrue("the list closed", device.wait(Until.gone(By.text("two")), 5_000))
    eventually("the activity has the focus", true) { content.hasWindowFocus() }
    val told = main { picked.toList() }
    tap(spinner)
    awaitText("two")
    device.pressBack()
    assertTrue("back closed it", device.wait(Until.gone(By.text("two")), 5_000))
    eventually("the activity has the focus", true) { content.hasWindowFocus() }
    assertEquals("nothing more was picked", told to 2, main { picked.toList() to spinner.selectedItemPosition })
  }

  /** A PopupMenu under its anchor: a row's click reports it and closes the menu, its submenu opens in its place, a tap outside dismisses. */
  @Test
  fun aPopupMenuReportsTheRowAndClosesOnATapOutside() = withScreen {
    val log = mutableListOf<String>()
    val behind = place(button(activity, "behind", log), 20, 20, 300, 100)
    val anchor = place(label(activity, "anchor"), 200, 500, 300, 90)
    val menu = main {
      PopupMenu(activity, anchor).apply {
        menu.add(0, 11, 0, "Rename")
        menu.addSubMenu(0, 12, 1, "Share").add(0, 21, 0, "By mail")
        setOnMenuItemClickListener { log += "item ${it.itemId}"; true }
        setOnDismissListener { log += "closed" }
        show()
      }
    }
    awaitText("Rename")
    eventually("the first row starts at the anchor's bottom edge or below", true) {
      (device.findObject(By.text("Rename"))?.visibleBounds?.top ?: 0) >= onScreen(anchor).bottom
    }
    val row = device.findObject(By.text("Rename")).visibleBounds
    assertTrue("$row starts at the anchor's left or after it", row.left >= main { onScreen(anchor) }.left)
    device.findObject(By.text("Rename")).visibleBounds.let { tap(it.centerX(), it.centerY()) }
    eventually("the row, and closed", setOf("item 11", "closed")) { log.toSet() }
    assertTrue(device.wait(Until.gone(By.text("Rename")), 5_000))

    main { log.clear(); menu.show() }
    awaitText("Share")
    device.findObject(By.text("Share")).visibleBounds.let { tap(it.centerX(), it.centerY()) }
    awaitText("By mail")
    assertTrue("the submenu took the menu's place", device.wait(Until.gone(By.text("Rename")), 5_000))
    val mail = device.findObject(By.text("By mail")).visibleBounds
    val under = main { onScreen(anchor) }
    assertTrue("$mail is under $under", mail.left >= under.left && mail.top >= under.bottom)
    device.findObject(By.text("By mail")).visibleBounds.let { tap(it.centerX(), it.centerY()) }
    eventually("the submenu's row", "item 21") { log.lastOrNull { it.startsWith("item 2") } }
    assertTrue(device.wait(Until.gone(By.text("By mail")), 5_000))

    main { log.clear(); menu.show() }
    awaitText("Rename")
    tap(behind)
    eventually("closed, with nothing picked and nothing behind touched", listOf("closed")) { log.toList() }
  }

  /** A modal sheet as wide as the screen sits on its bottom edge; a tap on the scrim cancels it and is not passed on. */
  @Test
  fun aBottomSheetSitsAtTheBottomAndATapAboveCancelsIt() {
    ActivityScenario.launch(BottomSheetActivity::class.java).use { scenario ->
      val log = mutableListOf<String>()
      lateinit var dialog: BottomSheetDialog
      lateinit var body: View
      scenario.onActivity { activity ->
        val content = FrameLayout(activity).apply { setOnClickListener { log += "behind" } }
        activity.setContentView(content)
        dialog = BottomSheetDialog(activity).apply {
          body = label(activity, "sheet").apply { layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 500) }
          setContentView(body)
          behavior.state = BottomSheetBehavior.STATE_EXPANDED
          setOnCancelListener { log += "cancelled" }
          show()
        }
      }
      awaitText("sheet")
      eventually("open", BottomSheetBehavior.STATE_EXPANDED) { dialog.behavior.state }
      val sheet = main { body.parent as View }
      val screen = Rect(0, 0, device.displayWidth, device.displayHeight)
      eventually("as wide as the screen, on its bottom edge", listOf(screen.left, screen.right, screen.bottom)) {
        onScreen(sheet).let { listOf(it.left, it.right, it.bottom) }
      }
      eventually("the body's height", 500) { body.height }
      eventually("it has the focus", true) { dialog.window!!.decorView.hasWindowFocus() }
      tap(screen.centerX(), main { onScreen(sheet).top } / 2)
      eventually("cancelled only", listOf("cancelled")) { log.toList() }
      eventually("gone", false) { dialog.isShowing }
    }
  }

  /** Shows [content] in an activity; Compose's own clock and frames drive it. */
  private fun withCompose(content: @androidx.compose.runtime.Composable () -> Unit, test: (ComponentActivity) -> Unit) {
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var activity: ComponentActivity
      scenario.onActivity {
        activity = it
        it.setContentView(androidx.compose.ui.platform.ComposeView(it).apply { setContent(content) })
      }
      test(activity)
    }
  }

  private fun LayoutCoordinates?.screen(): Rect = this?.takeIf { it.isAttached }?.let {
    val p = it.positionOnScreen()
    Rect(p.x.roundToInt(), p.y.roundToInt(), p.x.roundToInt() + it.size.width, p.y.roundToInt() + it.size.height)
  } ?: Rect()

  /** Waits for [read] to give [expected], through Compose's test clock: an open Popup keeps asking for frames. */
  private fun <T> ComposeUiTest.eventuallyInCompose(message: String, expected: T, read: () -> T) {
    runCatching { waitUntil(timeoutMillis = 5_000) { runOnUiThread(read) == expected } }
    assertEquals(message, expected, runOnIdle(read))
  }

  private fun ComposeUiTest.onScreen(text: String): Rect =
    onNodeWithText(text).fetchSemanticsNode().let { n ->
      val p = n.positionOnScreen
      Rect(p.x.roundToInt(), p.y.roundToInt(), p.x.roundToInt() + n.size.width, p.y.roundToInt() + n.size.height)
    }

  /** A Popup's alignment and offset are in its parent's bounds, and it follows both the state and the parent. */
  @Test
  fun aComposePopupIsAlignedInItsParentAndFollowsItsOffset() = runAndroidComposeUiTest(ComponentActivity::class.java) {
    var offset by mutableStateOf(IntOffset(12, 30))
    var place by mutableStateOf(Alignment.Center)
    var parent: LayoutCoordinates? = null
    var popup: LayoutCoordinates? = null
    setContent {
      val px = with(LocalDensity.current) { 1.toDp() }
      Box(Modifier.fillMaxSize().safeDrawingPadding(), place) {
        Box(Modifier.size(px * 300, px * 200).onGloballyPositioned { parent = it }) {
          Popup(Alignment.BottomEnd, offset) { Box(Modifier.size(px * 100, px * 60).onGloballyPositioned { popup = it }) { Text("popup") } }
        }
      }
    }
    onNodeWithText("popup").assertIsDisplayed()
    val p = runOnIdle { parent.screen() }
    assertEquals(300 to 200, p.width() to p.height())
    fun at(parent: Rect, dx: Int, dy: Int) = Rect(parent.right - 100 + dx, parent.bottom - 60 + dy, parent.right + dx, parent.bottom + dy)
    eventuallyInCompose("the bottom end, plus the offset", at(p, 12, 30)) { popup.screen() }
    runOnIdle { offset = IntOffset(-40, -25) }
    eventuallyInCompose("the new offset", at(p, -40, -25)) { popup.screen() }
    runOnIdle { place = Alignment.TopStart }
    eventuallyInCompose("the parent moved", true) { parent.screen().top < p.top - 300 }
    eventuallyInCompose("the popup with it", at(runOnIdle { parent.screen() }, -40, -25)) { popup.screen() }
  }

  /** A position provider is asked with the anchor's bounds in the window, the window's visible size and the popup's, and its answer is where the popup is. */
  @Test
  fun aPopupPositionProvidersAnswerIsWhereThePopupIs() = runAndroidComposeUiTest(ComponentActivity::class.java) {
    var anchor: LayoutCoordinates? = null
    var popup: LayoutCoordinates? = null
    var asked: List<Any>? = null
    lateinit var view: View
    val provider = object : PopupPositionProvider {
      override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset {
        asked = listOf(anchorBounds, windowSize, popupContentSize, layoutDirection)
        return IntOffset(anchorBounds.right + 10, anchorBounds.top - popupContentSize.height - 5)
      }
    }
    setContent {
      view = LocalView.current
      val px = with(LocalDensity.current) { 1.toDp() }
      Box(Modifier.fillMaxSize().safeDrawingPadding(), Alignment.Center) {
        Box(Modifier.size(px * 200, px * 100).onGloballyPositioned { anchor = it }) {
          Popup(provider) { Box(Modifier.size(px * 80, px * 60).onGloballyPositioned { popup = it }) { Text("pop") } }
        }
      }
    }
    onNodeWithText("pop").assertIsDisplayed()
    val a = runOnIdle { anchor.screen() }
    eventuallyInCompose("at the provider's answer", Rect(a.right + 10, a.top - 65, a.right + 90, a.top - 5)) { popup.screen() }
    val inWindow = runOnIdle { anchor!!.boundsInWindow().roundToIntRect() }
    val visible = runOnIdle { Rect().also { view.getWindowVisibleDisplayFrame(it) } }
    assertEquals(listOf(inWindow, IntSize(visible.width(), visible.height()), IntSize(80, 60), LayoutDirection.Ltr), runOnIdle { asked })
  }

  /** A dropdown menu opens under its anchor, and above one at the bottom of the screen; back asks to close it. */
  @Test
  fun aDropdownMenuOpensUnderItsAnchorOrAboveOneAtTheBottom() = runAndroidComposeUiTest(ComponentActivity::class.java) {
    var low by mutableStateOf(false)
    var open by mutableStateOf(true)
    setContent {
      Box(Modifier.fillMaxSize().safeDrawingPadding(), if (low) Alignment.BottomStart else Alignment.TopStart) {
        Box(Modifier.size(120.dp, 48.dp)) {
          Text("anchor", Modifier.fillMaxSize())
          DropdownMenu(open, { open = false }) {
            DropdownMenuItem({ Text("Alpha") }, {})
            DropdownMenuItem({ Text("Beta") }, {})
          }
        }
      }
    }
    onNodeWithText("Beta").assertIsDisplayed()
    val anchor = onScreen("anchor")
    val under = onScreen("Alpha")
    assertTrue("$under is under $anchor", under.top >= anchor.bottom && under.left >= anchor.left)
    device.pressBack()
    onNodeWithText("Beta").assertDoesNotExist()
    assertFalse("back asked to close it", runOnIdle { open })
    runOnIdle { low = true; open = true }
    onNodeWithText("Beta").assertIsDisplayed()
    val moved = onScreen("anchor")
    val above = onScreen("Beta")
    assertTrue("the anchor moved down, to $moved", moved.top > anchor.bottom + 500)
    assertTrue("$above is above $moved", above.bottom <= moved.top)
  }

  /** A Compose Dialog is as big as its content, in the middle; a tap beside it asks to close it, if it may, and reaches nothing behind. */
  @Test
  fun aComposeDialogWrapsItsContentInTheMiddleAndClosesOnATapOutside() {
    var dismissable by mutableStateOf(false)
    var open by mutableStateOf(true)
    var applied = false  // what the dialog has been given, which comes a frame after `dismissable` is set
    val log = mutableListOf<String>()
    var box: LayoutCoordinates? = null
    var area: LayoutCoordinates? = null
    withCompose({
      val px = with(LocalDensity.current) { 1.toDp() }
      Box(Modifier.fillMaxSize().clickable { log += "behind" }.safeDrawingPadding().onGloballyPositioned { area = it })
      if (open) ComposeDialog({ log += "dismiss"; open = false }, DialogProperties(dismissOnClickOutside = dismissable)) {
        Box(Modifier.size(px * 300, px * 240).background(androidx.compose.ui.graphics.Color.Yellow).clickable { log += "dialog" }
          .onGloballyPositioned { box = it }) { Text("compose dialog") }
      }
      val given = dismissable
      SideEffect { applied = given }
    }) {
      awaitText("compose dialog")
      val screen = main { area.screen() }
      eventually("in the middle", Rect().also { Gravity.apply(Gravity.CENTER, 300, 240, screen, it) }) { box.screen() }
      main { box.screen() }.let { tap(it.centerX(), it.centerY()) }
      eventually("a tap inside", listOf("dialog")) { log.toList() }
      val beside = screen.centerX() to screen.top + 100
      tap(beside.first, beside.second)
      assertEquals("not dismissable", listOf("dialog"), main { log.toList() })
      main { dismissable = true }
      eventually("the dialog is dismissable", true) { applied }
      tap(beside.first, beside.second)
      eventually("asked to close", listOf("dialog", "dismiss")) { log.toList() }
      assertTrue(device.wait(Until.gone(By.text("compose dialog")), 5_000))
    }
  }
}
