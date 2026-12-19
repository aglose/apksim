// An in-browser version of the Compose sample. No APK or simulator connection is needed.
(() => {
  const $ = selector => document.querySelector(selector);
  const paths = {
    Home: "M3 10 12 3l9 7v10H14v-6h-4v6H3Z",
    Trips: "M20 10c0 6-8 12-8 12S4 16 4 10a8 8 0 1 1 16 0ZM15 10a3 3 0 1 1-6 0 3 3 0 1 1 6 0",
    Settings: "M3 6h8m4 0h6M3 18h4m4 0h10M11 3h4v6h-4ZM7 15h4v6H7Z",
    Shader: "M12 2l3 7 7 .7-5.3 5 1.3 7-6-3.5-6 3.5 1.3-7-5.3-5L9 9Z",
    heart: "M12 21 3.8 12.3C-2 5.5 7 0 12 6c5-6 14-.5 8.2 6.3Z",
    moon: "M21 14A9.5 9.5 0 0 1 10 3a9.5 9.5 0 1 0 11 11Z",
    reset: "M3 10a9 9 0 1 1 2 8M3 4v6h6",
    expand: "M14 4h6v6m0-6-7 7M4 14v6h6m-6 0 7-7",
    search: "M16 16l5 5M18 10a8 8 0 1 1-16 0 8 8 0 1 1 16 0",
    edit: "m15 6 3 3M4 20l4-1L21 6l-3-3L5 16Z",
    next: "m9 5 7 7-7 7",
    back: "M20 12H4m7-7-7 7 7 7",
  };
  const icon = key => `<svg viewBox="0 0 24 24" class="ico" aria-hidden="true"><path d="${paths[key]}"/></svg>`;
  $('[data-action="theme"]').innerHTML = icon("moon");
  $('[data-action="reset"]').innerHTML = icon("reset");
  const studio = $(".studio");
  const expand = $(".expand");
  function showSize() {
    const large = !!document.fullscreenElement || studio.classList.contains("enlarged");
    const label = large ? "Close" : "Expand";
    expand.innerHTML = icon(large ? "back" : "expand") + label;
    expand.title = label + " demo";
    expand.setAttribute("aria-expanded", String(large));
  }
  async function toggleSize() {
    if (document.fullscreenElement) return document.exitFullscreen();
    if (!studio.classList.contains("enlarged") && document.fullscreenEnabled) {
      try { await studio.requestFullscreen(); return; } catch { /* Use the inline layout below. */ }
    }
    // Mobile browsers without fullscreen can grow the same frame without losing the demo state.
    const large = studio.classList.toggle("enlarged");
    window.frameElement?.classList.toggle("large-demo", large);
    showSize();
    (window.frameElement || studio).scrollIntoView({block:"center"});
  }
  document.addEventListener("fullscreenchange", showSize);
  showSize();
  studio.addEventListener("pointerdown", () => studio.classList.add("used"), {once:true});
  studio.addEventListener("keydown", () => studio.classList.add("used"), {once:true});

  const cities = ["Lisbon","Kyoto","Reykjavik","Marrakesh","Oaxaca","Hanoi","Tbilisi","Valparaiso","Bergen","Cape Town"];
  const places = Array.from({length:100}, (_, i) => ({
    id:i+1, city:cities[i % cities.length], days:2 + ((i+1) * 7) % 12,
  }));
  const tabs = {Home:"Tap a heart to save a place", Trips:"Tap a trip to rename", Settings:"Switch the app theme", Shader:"Tap to remix"};
  const fresh = () => ({tab:"Home", count:0, saved:new Set(), onlySaved:false, query:"", detail:null,
    bookings:[], trips:["Italian vacation","Tokyo weekend","Alps ski trip"], note:"", dark:false});
  let state = fresh(), toastTimer;
  const screen = $("#screen");
  let homeScroll = 0;
  function toast(message) {
    clearTimeout(toastTimer);
    $("#toast").textContent = message;
    toastTimer = setTimeout(() => $("#toast").textContent = "", 1700);
  }
  const heart = id => `<button class="heart" aria-label="Save Item ${id}" data-action="save" data-id="${id}" aria-pressed="${state.saved.has(id)}">${icon("heart")}</button>`;
  function list() {
    const filtered = places.filter(({city,id}) => (!state.onlySaved || state.saved.has(id)) &&
      `item ${id} ${city}`.toLowerCase().includes(state.query.toLowerCase().trim()));
    $("#total").textContent = filtered.length + (filtered.length === 1 ? " place" : " places");
    $("#saved").innerHTML = icon("heart") + "Saved " + state.saved.size;
    $("#places").innerHTML = filtered.map(({city,id,days}) => `<div class="place">
      <button data-action="open" data-id="${id}"><b class="shape s${id%3}">${id}</b>
      <span>Item ${id}<small>${city} · ${days} days</small></span>${icon("next")}</button>${heart(id)}</div>`).join("") ||
      `<p>${state.onlySaved && !state.saved.size ? "Tap a heart in All to save a place." : "No matching places."}</p>`;
    if (filtered.length) currentRow($("#places .place"));
  }
  function currentRow(row) {
    for (const control of screen.querySelectorAll(".place button")) {
      control.tabIndex = row.contains(control) ? 0 : -1;
    }
  }
  screen.addEventListener("focusin", e => {
    const row = e.target.closest(".place");
    if (row) currentRow(row);
  });
  function home() {
    screen.innerHTML = `<div class="counter" style="--angle:${state.count * 30}deg"><small>Where to next?</small>
      <strong aria-live="polite">FAB clicks: ${state.count}</strong><small>Tap + to count.<br>Plan your trip below.</small></div>
      <label class="search">${icon("search")}<input type="search" placeholder="Search places" aria-label="Search places"></label>
      <div class="filters"><button data-action="all" aria-pressed="${!state.onlySaved}">All</button>
      <button id="saved" data-action="saved" aria-pressed="${state.onlySaved}"></button><small id="total"></small></div>
      <div id="places" role="group" aria-label="Places. Use the up and down arrow keys to change rows."></div>`;
    const search = $("input[type=search]");
    search.value = state.query;
    search.oninput = () => { state.query = search.value; screen.scrollTop = 0; list(); };
    list();
  }
  function detail() {
    const {id,city,days} = state.detail;
    screen.innerHTML = `<div class="detail"><div><button aria-label="Back" data-action="back">${icon("back")}</button>
      Item ${id} ${heart(id)}</div><h2>${city}</h2>${days} days
      <label>Leaving<input aria-label="Leaving" type="date"></label>
      <label>Travel budget <output>$500</output><input aria-label="Travel budget" type="range" min="100" max="2000" step="50" value="500"></label>
      <label>Travellers<select>${Array.from({length:9}, (_,i)=>`<option>${i+1}</option>`).join("")}</select></label>
      <button class="pill" data-action="book">Book Item ${id}</button></div>`;
    $("input[type=range]").oninput = e => $(".detail output").textContent = "$" + e.target.value;
  }
  function trips() {
    const dates = ["June 3 to 17 · 14 days","September 12 to 14","January 20 to 27 · 7 days"];
    screen.innerHTML = state.trips.map((title,i) => `<button class="trip s${i}" data-action="rename" data-id="${i}">
      <b class="shape">${icon("Trips")}</b><span>${title}<small>${dates[i] || state.bookings[i-3]}</small></span>${icon("edit")}</button>`).join("") +
      `<small>Packing for ${state.trips[0]}</small><progress aria-label="Packing" max="10" value="6"></progress>
      <label>Trip note<textarea rows="3"></textarea></label>`;
    $("textarea").value = state.note;
    $("textarea").oninput = e => state.note = e.target.value;
  }
  // Tab visits one row's two actions. Arrow keys move between places in the same column.
  screen.addEventListener("keydown", e => {
    const row = e.target.closest(".place");
    if (!row || !["ArrowUp","ArrowDown","Home","End"].includes(e.key)) return;
    e.preventDefault();
    const next = {ArrowUp:row.previousElementSibling, ArrowDown:row.nextElementSibling,
                  Home:row.parentNode.firstElementChild, End:row.parentNode.lastElementChild}[e.key];
    next?.querySelector('[data-action="' + e.target.dataset.action + '"]').focus();
  });
  function applyTheme() {
    $(".glass").classList.toggle("dark", state.dark);
    $('.tools [data-action="theme"]').setAttribute("aria-pressed", String(state.dark));
  }
  function render() {
    $("#toast").textContent = "";
    $("#hint").textContent = state.detail ? "Plan a sample trip" :
      state.tab === "Home" && state.onlySaved ? "Try the Trips tab below" : tabs[state.tab];
    applyTheme();
    $("nav").innerHTML = Object.keys(tabs).map(tab => `<button aria-pressed="${state.tab===tab}" data-action="tab" data-tab="${tab}">${icon(tab)}${tab}</button>`).join("");
    $("#fab").hidden = !!state.detail || state.tab !== "Home";
    screen.scrollTop = 0;
    if (state.detail) detail();
    else if (state.tab === "Home") home();
    else if (state.tab === "Trips") trips();
    else if (state.tab === "Settings") {
      screen.innerHTML = `<h2>Settings</h2><button class="setting" data-action="theme" aria-pressed="${state.dark}">Dark theme · ${state.dark ? "On" : "Off"}</button>
        <button class="setting" data-action="clear">Clear saved places (${state.saved.size})</button>
        <button class="setting" data-action="zero">Reset counter (${state.count})</button>`;
    } else screen.innerHTML = '<button aria-label="Remix gradient" class="shader" data-action="remix"></button>';
    if (!matchMedia("(prefers-reduced-motion: reduce)").matches) {
      screen.animate([{opacity:.4,transform:"translateY(5px)"},{opacity:1,transform:"none"}], {duration:210});
    }
  }
  function menu(open) {
    $("#menu").hidden = !open;
    $('[data-action="menu"]').setAttribute("aria-expanded", String(open));
  }
  function back() {
    const id = state.detail.id;
    state.detail = null;
    render();
    screen.scrollTop = homeScroll;
    $('#places [data-action="open"][data-id="' + id + '"]')?.focus({preventScroll:true});
    if (!screen.contains(document.activeElement)) $("#saved").focus();
  }
  document.addEventListener("keydown", e => {
    if (e.key !== "Escape") return;
    if (studio.classList.contains("enlarged")) return toggleSize();
    if (!$("#menu").hidden) {
      menu(false);
      $('[data-action="menu"]').focus();
    } else if (state.detail) back();
  });
  document.addEventListener("click", e => {
    const button = e.target.closest("[data-action]");
    if (button?.dataset.action === "menu") return menu($("#menu").hidden);
    menu(false);
    if (!button) return;
    const {action,tab} = button.dataset;
    const id = Number(button.dataset.id);
    const scroll = screen.scrollTop;
    switch (action) {
      case "expand": return toggleSize();
      case "theme":
        state.dark = !state.dark;
        applyTheme();
        if (state.tab !== "Settings") return;
        break;
      case "tab": state.tab = tab; state.detail = null; break;
      case "reset": state = fresh(); break;
      case "count":
        $("#hint").textContent = "Try searching for Kyoto";
        $(".counter strong").textContent = "FAB clicks: " + ++state.count;
        $(".counter").style.setProperty("--angle", (state.count * 30) + "deg");
        return;
      case "zero": state.count = 0; break;
      case "clear": state.saved.clear(); break;
      case "open": homeScroll = screen.scrollTop; state.detail = places[id - 1]; break;
      case "back": return back();
      case "book":
        state.trips.push(state.detail.city + " · " + $(".detail select").value + " travelling");
        state.bookings.push(($(".detail input[type=date]").value || "Dates open") + " · $" + $(".detail input[type=range]").value);
        state.detail = null; state.tab = "Trips";
        render();
        $(".trip:last-of-type").focus();
        toast("Added to Trips");
        return;
      case "save":
        if (state.saved.has(id)) state.saved.delete(id); else state.saved.add(id);
        button.setAttribute("aria-pressed",String(state.saved.has(id)));
        if (!state.detail) {
          $("#hint").textContent = state.saved.size ? "Open Saved to see your places" : tabs.Home;
          $("#saved").innerHTML = icon("heart") + "Saved " + state.saved.size;
          if (state.onlySaved) { list(); $("#saved").focus({preventScroll:true}); }
        }
        return;
      case "all": case "saved": state.onlySaved = action === "saved"; break;
      case "rename": state.trips[id] = state.trips[id].startsWith("Roman") ? "Italian vacation" : "Roman vacation"; break;
      case "remix": button.style.filter = "hue-rotate(" + Math.random() * 360 + "deg)"; return;
    }
    render();
    let focus;
    if (action === "open") focus = $('[data-action="back"]');
    else if (action === "tab") focus = $('[data-tab="'+tab+'"]');
    else if (button.closest("#menu")) focus = $('[data-action="menu"]');
    else if (action === "rename") {
      screen.scrollTop = scroll;
      focus = $('.trip[data-id="'+id+'"]');
    } else if (!button.isConnected) focus = screen.querySelector('[data-action="'+action+'"]');
    focus?.focus({preventScroll:true});
  });
  render();
})();
