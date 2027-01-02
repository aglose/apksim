package dev.apksim.composeapp

import android.os.Looper
import android.webkit.CookieManager
import android.webkit.ValueCallback
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CookieManagerTest {
    /** What a call's callback hears: later, on the thread that asked, which needs a Looper. */
    private fun answer(call: (ValueCallback<Boolean>) -> Unit): Boolean {
        val heard = AtomicReference<Boolean>()
        val called = CountDownLatch(1)
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            call {
                assertEquals(Looper.getMainLooper(), Looper.myLooper())
                heard.set(it)
                called.countDown()
            }
            assertNull("the callback ran within the call", heard.get())
        }
        assertTrue("no callback", called.await(10, TimeUnit.SECONDS))
        return heard.get()
    }

    private fun CookieManager.set(url: String, value: String) = answer { setCookie(url, value, it) }

    @Test
    fun aCallbackNeedsALooper() {
        val thrown = AtomicReference<Throwable>()
        Thread { thrown.set(runCatching { CookieManager.getInstance().setCookie("https://example.com/", "a=1") {} }.exceptionOrNull()) }.apply { start(); join() }
        assertTrue("${thrown.get()}", thrown.get() is IllegalStateException)
        Thread { thrown.set(runCatching { CookieManager.getInstance().setCookie("https://example.com/", "a=1", null) }.exceptionOrNull()) }.apply { start(); join() }
        assertNull(thrown.get())
    }

    @Test
    fun anAddressIsReadAsABrowserReadsIt() {
        val cm = CookieManager.getInstance()
        for (host in listOf("my_app.example.com", "EXAMPLE.org", "user:pass@with.example.net:8443", "dot.example.com.", "b\u00fccher.example", "[2001:db8::1]", "10.0.2.2:80")) {
            assertEquals(host, true, cm.set("https://$host/in/page?state=a|b#{x}", "at=1"))
            for (rest in listOf("/in/", "/in/other?f={x}", "/in/a?q=[1]^2 3#/")) assertEquals(host + rest, "at=1", cm.getCookie("https://$host$rest"))
            assertEquals(host, "at=1", cm.getCookie("https://$host\\in\\page"))
            assertNull(host, cm.getCookie("https://$host?/in/"))
        }
        assertEquals("at=1", cm.getCookie("xn--bcher-kva.example/in/"))
        for (none in listOf("", "https://", "https:///in/", "https://a b/", "https://a:b/", "://a/", "https://fa\u00df.example/")) {
            assertEquals(none, false, cm.set(none, "a=1"))
            assertNull(none, cm.getCookie(none))
        }
    }

    @Test
    fun aCookieThatIsTooLongIsRefused() {
        val cm = CookieManager.getInstance()
        cm.setCookie("https://example.com/", "a=before")
        assertEquals(false, cm.set("https://example.com/", "a=" + "x".repeat(4096)))
        assertEquals("a=before", cm.getCookie("https://example.com/"))
        assertEquals(true, cm.set("https://example.com/", "a=" + "x".repeat(4095)))
    }

    @Test
    fun aSecureCookieIsNotForAnAddressWithoutTls() {
        val cm = CookieManager.getInstance()
        assertEquals(false, cm.set("http://example.com/", "a=1; Secure"))
        assertEquals(true, cm.set("http://localhost:8080/", "a=1; Secure"))
        assertEquals("a=1", cm.getCookie("http://localhost:8080/"))
        assertEquals(true, cm.set("https://example.com/", "a=1; Secure"))
    }

    @Test
    fun acceptCookieDefaultsToTrueAndIsRespected() {
        val cm = CookieManager.getInstance()
        assertTrue("acceptCookie() should default to true", cm.acceptCookie())

        cm.setCookie("https://example.com/", "a=1")
        assertEquals("a=1", cm.getCookie("https://example.com/"))

        cm.setAcceptCookie(false)
        assertFalse(cm.acceptCookie())
        // That is about pages: the app's own cookies go on as before (Chromium's testAcceptCookie_falseDoNotSendCookies).
        assertEquals(true, cm.set("https://example.com/", "b=2"))
        assertEquals("a=1; b=2", cm.getCookie("https://example.com/"))
    }

    @Test
    fun removeAllCookiesReportsWhetherAnyWereRemoved() {
        val cm = CookieManager.getInstance()
        assertFalse(cm.hasCookies())
        assertEquals(false, answer(cm::removeAllCookies))

        cm.setCookie("https://example.com/", "session=1")
        assertTrue(cm.hasCookies())
        assertEquals(true, answer { heard ->
            cm.removeAllCookies {
                // Setting a cookie inside the callback must survive the removal.
                cm.setCookie("https://example.com/", "after=2")
                heard.onReceiveValue(it)
            }
        })
        assertEquals("after=2", cm.getCookie("https://example.com/"))
    }

    @Test
    fun domainAndPathRulesMatchRfc6265() {
        val cm = CookieManager.getInstance()

        assertEquals(false, cm.set("https://example.com/", "foreign=1; Domain=other.com"))
        assertNull(cm.getCookie("https://example.com/"))

        assertEquals(true, cm.set("https://app.example.com/", "shared=1; Domain=example.com"))
        assertEquals("shared=1", cm.getCookie("https://example.com/"))
        assertEquals("shared=1", cm.getCookie("https://api.example.com/"))
        assertNull(cm.getCookie("https://notexample.com/"))

        assertEquals(true, cm.set("https://example.com/dir/page", "deep=1; Path=/dir"))
        assertEquals("deep=1; shared=1", cm.getCookie("https://example.com/dir/page"))
        assertEquals("deep=1; shared=1", cm.getCookie("https://example.com/dir"))
        assertEquals("shared=1", cm.getCookie("https://example.com/dir2/page"))
        assertEquals("shared=1", cm.getCookie("https://example.com/other/page"))
    }

    @Test
    fun expiresAndMaxAgeAndSecure() {
        val cm = CookieManager.getInstance()
        cm.setCookie("https://example.com/", "sec=1; Secure")
        assertEquals("sec=1", cm.getCookie("https://example.com/"))
        assertNull(cm.getCookie("http://example.com/"))

        cm.setCookie("https://example.com/", "dated=1; Expires=Thu, 1 Jan 2099 00:00:00 GMT")
        assertTrue(cm.getCookie("https://example.com/")!!.contains("dated=1"))

        cm.setCookie("https://example.com/", "dated=gone; Max-Age=0")
        assertFalse(cm.getCookie("https://example.com/")!!.contains("dated="))
    }

    @Test
    fun flushKeepsCookiesInAppDataDir() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val storeFile = File(app.dataDir, "apksim-cookies.tsv")
        val cm = CookieManager.getInstance()

        cm.setCookie("https://example.com/", "session=1")
        cm.setCookie("https://example.com/", "kept=1; Max-Age=3600")
        cm.flush()

        assertTrue("flush() should write cookies to dataDir", storeFile.isFile)
        // Android's WebView keeps those without a date too, over a restart of the app.
        assertEquals(2, storeFile.readLines().size)

        cm.removeAllCookies(null)
        assertFalse("removeAllCookies() should clear persisted cookies", storeFile.exists())
    }

    @Test
    fun removeSessionCookiesLeavesPersistentCookiesAndReportsAccurately() {
        val cm = CookieManager.getInstance()
        assertEquals(false, answer(cm::removeSessionCookies))

        cm.setCookie("https://example.com/", "kept=1; Max-Age=3600")
        assertEquals(false, answer(cm::removeSessionCookies))

        cm.setCookie("https://example.com/", "temp=2")
        assertEquals(true, answer(cm::removeSessionCookies))
        assertEquals("kept=1", cm.getCookie("https://example.com/"))
    }

    @Test
    fun persistedCookiesLoadBeforeFirstGetInstance() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val storeFile = File(app.dataDir, "apksim-cookies.tsv")
        val enc = java.util.Base64.getEncoder()
        val future = System.currentTimeMillis() + 3_600_000L
        val past = System.currentTimeMillis() - 60_000L
        storeFile.writeText(
            listOf(
                listOf("example.com", "1", enc.encodeToString("/".toByteArray()), "0", "0", future.toString(),
                    enc.encodeToString("kept".toByteArray()), enc.encodeToString("1".toByteArray())).joinToString("\t"),
                listOf("example.com", "1", enc.encodeToString("/".toByteArray()), "0", "0", past.toString(),
                    enc.encodeToString("stale".toByteArray()), enc.encodeToString("2".toByteArray())).joinToString("\t"),
                listOf("example.com", "0", enc.encodeToString("/".toByteArray()), "1", "1", "session",
                    enc.encodeToString("in".toByteArray()), enc.encodeToString("3".toByteArray()), "lax").joinToString("\t"),
            ).joinToString("\n") + "\n"
        )

        val cm = CookieManager.getInstance()
        assertEquals("kept=1; in=3", cm.getCookie("https://example.com/"))
        assertEquals("in=3", cm.getCookie("https://www.example.com/"))
    }
}
