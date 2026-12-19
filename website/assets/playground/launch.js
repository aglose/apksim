// Keep Play access and downloads on the visitor's machine. Only validated IDs reach the command.
(() => {
  if (document.documentElement.classList.contains("embed")) return;
  const $ = id => document.getElementById(id);
  const form = $("launch");
  const source = () => form.elements.source.value;
  const command = document.querySelector(".command code");
  function select() {
    $("ready").hidden = true;
    $("copy").textContent = "Copy";
    $("error").textContent = "";
    $("sample").hidden = source() !== "sample";
    $("play").hidden = source() === "sample";
    $("device").hidden = source() !== "device";
    $("publisher").hidden = source() !== "publisher";
  }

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

  form.addEventListener("input", select);
  form.addEventListener("submit", event => {
    event.preventDefault();
    select();
    const args = [source()];
    if (source() !== "sample") {
      const pkg = packageName($("listing").value.trim());
      if (!pkg) {
        $("error").textContent = "Enter an app’s Google Play details link or a package like com.example.app.";
        $("listing").focus();
        return;
      }
      args.push(pkg);
      if (source() === "publisher") {
        const version = $("version").value.trim();
        if (!/^[1-9][0-9]{0,9}$/.test(version) || Number(version) > 2100000000) {
          $("error").textContent = "Enter the numeric version code from Play Console.";
          $("version").focus();
          return;
        }
        args.push(version);
      }
    }
    command.textContent = "python3 -I ~/Downloads/apksim-play.py " + args.join(" ");
    $("ready").hidden = false;
    $("ready").querySelector("h2").focus();
  });
  $("copy").addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(command.textContent);
      $("copy").textContent = "Copied";
    } catch {
      const range = document.createRange();
      range.selectNodeContents(command);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      $("copy").textContent = "Press ⌘C";
    }
  });
  if (location.hash === "#play") form.elements.source.value = "device";
  select();
})();
