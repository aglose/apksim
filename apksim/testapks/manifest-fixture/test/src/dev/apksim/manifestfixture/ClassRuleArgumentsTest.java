package dev.apksim.manifestfixture;

import static org.junit.Assert.assertEquals;

import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.AfterClass;
import org.junit.BeforeClass;
import org.junit.ClassRule;
import org.junit.Test;
import org.junit.rules.ExternalResource;

/**
 * The run's arguments in a class's own fixtures, under plain AndroidJUnitRunner (issue 1311). First in the run by its
 * name, so no test has set anything up yet: getArguments() threw there. The run passes -e fixture given.
 */
public class ClassRuleArgumentsTest {
  private static String ruled;
  private static String beforeClass;

  @ClassRule
  public static final ExternalResource RULE = new ExternalResource() {
    @Override
    protected void before() {
      ruled = argument();
    }

    @Override
    protected void after() {
      assertEquals("the @ClassRule's end", "given", argument());
    }
  };

  @BeforeClass
  public static void beforeClass() {
    beforeClass = argument();
  }

  @AfterClass
  public static void afterClass() {
    assertEquals("@AfterClass", "given", argument());
  }

  @Test
  public void theClassesFixturesHadTheRunsArguments() {
    assertEquals("the @ClassRule", "given", ruled);
    assertEquals("@BeforeClass", "given", beforeClass);
    assertEquals("the test", "given", argument());
    // Requested only by art-automation-check.py. The usual device run has no clock override.
    if ("true".equals(InstrumentationRegistry.getArguments().getString("checkDevice"))) {
      assertEquals("time zone", "Asia/Tokyo", java.util.TimeZone.getDefault().getID());
      assertEquals("animation scale", "0.5", Float.toString(android.animation.ValueAnimator.getDurationScale()));
      long elapsed = System.currentTimeMillis() - 1704067200000L;
      if (elapsed < 0 || elapsed > 120000) throw new AssertionError("unexpected clock offset " + elapsed);
    }
  }

  private static String argument() {
    return InstrumentationRegistry.getArguments().getString("fixture");
  }
}
