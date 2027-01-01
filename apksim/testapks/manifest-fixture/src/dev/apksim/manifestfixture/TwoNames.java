package dev.apksim.manifestfixture;

/** One provider, two authorities, and no constructor the system could call itself. */
public class TwoNames extends BaseProvider {
  public TwoNames(String injected) {
    // scripts/manifest-fixture-check.sh: a constructor that fails when a test process makes the provider again.
    if (Boolean.getBoolean("fixture.refuseAgain") && Facts.count("TwoNames") > 0) {
      throw new IllegalStateException("a second TwoNames");
    }
  }
}
