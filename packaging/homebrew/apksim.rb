# Homebrew cask for the aglose/homebrew-apksim tap: brew install aglose/apksim/apksim (the full name adds the tap and
# trusts this one cask).
# .github/workflows/release.yml fills in the version and checksum of each published release and pushes the result to
# the tap as Casks/apksim.rb; this copy is the template.
# A cask rather than a formula: it needs Robolectric's prebuilt native libraries (libandroid_runtime.dylib, built
# inside an AOSP checkout), which homebrew/core does not take, and opens a native window.
cask "apksim" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/aglose/apksim/releases/download/v#{version}/apksim-#{version}-macos-arm64.tar.xz"
  name "apksim"
  desc "Simulator for running and testing Android apps"
  homepage "https://apksim.dev/"

  depends_on arch: :arm64
  conflicts_with cask: ["appsim", "ipasim"]

  # The launcher follows this link to its folder, and keeps what it writes in ~/Library/Application Support/apksim.
  binary "apksim-#{version}-macos-arm64/apksim"
  binary "apksim-#{version}-macos-arm64/apksim", target: "appsim"
  binary "apksim-#{version}-macos-arm64/apksim", target: "ipasim"

  # `apksim beam install` (opt-in) adds two LaunchAgents: launchd starts the agent when a browser page asks
  # (docs/beam.md). Not removed by `uninstall`: `brew upgrade` runs a cask's uninstall launchctl and delete too, which
  # took them away at every upgrade. Each job removes itself once bin/apksim is gone (BeamLaunchd.guarded); zap
  # removes them at once.
  zap launchctl: [
        "dev.apksim.beam",
        "dev.apksim.beam.sweep",
      ],
      delete:    [
        "~/Library/LaunchAgents/dev.apksim.beam.plist",
        "~/Library/LaunchAgents/dev.apksim.beam.sweep.plist",
      ],
      trash:     [
        "~/.apksim-secrets",
        "~/.apksim-versions",
        "~/Applications/apksim Open.app",
        "~/Library/Application Support/apksim",
        "~/Library/Caches/apksim-shell",
        "~/Library/HTTPStorages/apksim-shell",
      ]

  caveats <<~EOS
    The first launch builds a startup cache in ~/Library/Application Support/apksim in the background (1-2 minutes, once per version),
    downloading the 22 MB test app it trains on; launches are faster after that. To build it now instead:
      apksim --train
    (Offline, apksim --train APP.apk trains on any APK.)
    To let pages of an apksim serve with --allow-beam run their apps on this Mac (each site asks you first):
      apksim beam install
    Your team's own site can be allowed up front, so it does not ask:
      apksim beam install --trust https://dashboard.example.com
  EOS
end
