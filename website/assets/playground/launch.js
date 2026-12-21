// Keep Play access and downloads on the visitor's machine. Only validated IDs reach the command.
(() => {
  function packageName(value) {
    if (value.includes("/")) {
      let url;
      try { url = new URL(value); } catch { return null; }
      if (url.origin !== "https://play.google.com" || url.username || url.password ||
          url.pathname !== "/store/apps/details" || url.searchParams.getAll("id").length !== 1) return null;
      value = url.searchParams.get("id");
    }
    return value.length <= 255 && /^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$/.test(value) ? value : null;
  }

  // Certificate from https://1password.com/.well-known/assetlinks.json, independent of the mirror.
  const known = new Map([["com.onepassword.android", {
    fingerprint:"b35b68d5ce8450557c6a55fd64b51feac110cb36d6a3521c5948db3a380a34a9",
    mirror:"https://www.apkmirror.com/apk/agilebits/1password-8/1password-password-manager-8-12-42-release/1password-password-manager-8-12-42-android-apk-download/",
    pure:"https://apkpure.com/1password-password-manager/com.onepassword.android/download"
  }]]);

  function launchCommand(source, listing, version, signer = "") {
    const args = [source];
    if (source !== "sample") {
      const pkg = packageName(listing.trim());
      if (!pkg || !["device", "publisher", "mirror"].includes(source)) return {error:"listing"};
      args.push(pkg);
      if (source === "mirror") {
        const fingerprint = known.get(pkg)?.fingerprint || signer.replace(/[: ]/g, "").toLowerCase();
        if (!/^[0-9a-f]{64}$/.test(fingerprint)) return {error:"signer"};
        args.push(fingerprint);
      }
      if (source === "publisher") {
        version = version.trim();
        if (!/^[1-9][0-9]{0,9}$/.test(version) || Number(version) > 2100000000) return {error:"version"};
        args.push(version);
      }
    }
    // Run only this revision of the helper. The docs check compares the digest to the shipped file.
    const digest = "5f956e6003852ef8b48e6f2a89f92a51ae4ec69be5adc32b763af65b8a2df798";
    // Use only the site's version segment in shell text, never the host, query or arbitrary path.
    const site = /^\/(latest|dev|[0-9]+\.[0-9]+\.[0-9]+)\//.exec(globalThis.location?.pathname)?.[1] || "latest";
    const text = `(
  set -e
  helper=$(mktemp)
  trap 'rm -f "$helper"' EXIT INT HUP TERM
  curl -fsS --proto '=https' --max-time 30 https://apksim.dev/${site}/site-assets/playground/apksim-play.py -o "$helper"
  echo "${digest}  $helper" | shasum -a 256 -c - || {
    echo "Helper version mismatch. Reload the playground and copy the command again." >&2
    exit 1
  }
  python3 -I "$helper" ${args.join(" ")}
)`;
    return {text};
  }

  if (typeof module !== "undefined" && module.exports) {
    module.exports = launchCommand;
    return;
  }
  if (document.documentElement.classList.contains("embed")) return;
  const $ = id => document.getElementById(id);
  const form = $("launch");
  const source = () => form.elements.source.value;
  const command = document.querySelector(".command code");
  function select() {
    const sample = source() === "sample";
    $("prepare").hidden = sample;
    $("ready").hidden = !sample;
    command.textContent = sample ? launchCommand("sample").text : "";
    $("copy").textContent = "Copy launch command";
    $("error").textContent = "";
    $("sample").hidden = source() !== "sample";
    $("play").hidden = source() === "sample";
    const mirror = source() === "mirror";
    $("mirror").hidden = $("dockerSetup").hidden = !mirror;
    $("localSetup").hidden = mirror;
    const pkg = packageName($("listing").value.trim());
    $("providers").hidden = !mirror || !pkg;
    if (mirror && pkg) {
      const app = known.get(pkg);
      $("apkMirror").href = app?.mirror || "https://www.apkmirror.com/?post_type=app_release&searchtype=apk&s=" + pkg;
      $("apkPure").href = app?.pure || "https://apkpure.com/search?q=" + pkg;
      $("known").hidden = !app;
      $("custom").hidden = !!app;
      if (app) {
        command.textContent = launchCommand("mirror", pkg).text;
        $("prepare").hidden = true;
        $("ready").hidden = false;
      }
    }
    $("device").hidden = source() !== "device";
    $("publisher").hidden = source() !== "publisher";
  }

  form.addEventListener("input", select);
  window.addEventListener("pageshow", select);
  form.addEventListener("submit", event => {
    event.preventDefault();
    select();
    const result = launchCommand(source(), $("listing").value, $("version").value, $("signer").value);
    if (result.error) {
      $("error").textContent = result.error === "listing"
        ? "Enter an app’s Google Play details link or a package like com.example.app."
        : result.error === "signer" ? "Enter the publisher’s SHA-256 signing fingerprint."
        : "Enter the numeric version code from Play Console.";
      $(result.error).focus();
      return;
    }
    command.textContent = result.text;
    $("ready").hidden = false;
    $("copy").focus();
  });
  $("copy").addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(command.textContent);
      $("copy").textContent = "Copied — paste into Terminal";
    } catch {
      $("steps").open = true;
      const range = document.createRange();
      range.selectNodeContents(command);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      $("copy").textContent = "Command selected — press ⌘C";
    }
  });
  if (location.hash === "#play") form.elements.source.value = "device";
  select();
})();
