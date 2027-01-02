package dev.apksim;

import android.webkit.CookieManager;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

@Implements(CookieManager.class)
public class ProviderCookies {
  @Implementation
  protected static CookieManager getInstance() {
    return ProviderWebView.getFactory().getCookieManager();
  }
}
