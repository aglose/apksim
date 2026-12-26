# The app map: every screen of an app in the browser, and what a pull request changed

A [crawl](crawl.md) finds an app's screens and what leads to each. The app map shows them all at once, as one page: each
screen's own picture in its place, with a line from the screen that leads to it. For a crawl that compares two builds it
opens on what differs: the changed, new and gone screens in colour, the rest faded, and a button that walks through them
one after another, base beside current.

**[Open a map of the sample app](https://apksim.dev/latest/site-assets/app-map/index.html)**, made from a pull request that
edited its home screen, redesigned Settings and added a travel profile.

It is a plain HTML file. It needs no server and no build step, and it loads nothing but its own pictures.

## Make one

```bash
scripts/crawl.py app.apk --out crawl/                          # one build: the whole app
scripts/crawl.py app-pr.apk --base app-main.apk --out crawl/   # two builds: what the change did to it
open crawl/report.html                                         # the map, written at the end of every crawl
```

`crawl.py` writes the map as `report.html`. `apksim map` makes it again from the crawl's folder, in the shape you need:

```bash
apksim map crawl/                        # crawl/report.html, and opens it (keep it beside the crawl's screens/ folder)
apksim map crawl/ --file app-map.html    # one file with everything in it, to send or attach
apksim map crawl/ --site public/         # a folder for any static host
```

The map replaces the HTML file only after the new page has been written and closed. If writing or replacing it
fails, the previous page stays in place. Use a separate `--site` folder for each concurrent export because
the pictures and `embed.js` are written separately.

| Option | What it does |
|---|---|
| `--title TEXT` | The name at the top (default: the APK's file name) |
| `--link URL` | A link to what the map is about; a GitHub pull request's address shows as "Pull request 123" |
| `--combos REGEX` | Only the captures that match, of a crawl with a matrix: `--combos light` |
| `--no-full` | Leave the full-size captures out of `--site`: a much smaller folder, with pictures 480 pixels wide |
| `--no-open` | Do not open the page |

**The map holds pictures of your app and its texts**, as the crawl saw them. Anyone who can open the page can read them,
so host it where you would host a build of the app. It also has the crawl's findings, the source file names of a crawl with
`--record-deps`, and the steps to each screen. A page made with `--site` or `--file` leaves the query out of the links a
crawl started on, as it can hold a token; `report.html`, which stays with the crawl, has them whole.

## Read it

- **Galaxy** opens automatically at 20 screens. Press `3` to use it on a smaller walk. A large preview marks the
  start of a cluster. Curves trace the walk to its destinations. Each point is a screen. The count beside
  a cluster gives its size. In a search or comparison, `3/24` means three of its 24 screens are highlighted,
  including visible repeats. A suffix like `#2` distinguishes repeated names.
- Click or tap a hub to fly into its branch. Screens grow into view along their routes. Scroll or pinch to
  zoom around the pointer, drag to pan, or drag the small map in the corner to move farther. The zoom
  percentage in Galaxy is relative to the whole map. A wide branch can extend offscreen at reading distance.
  In Changes or a search, a wide branch opens on a matching screen when it has one.
- Hover over a destination to enlarge it and see which control opened it. **Show tap** (`T`) also traces
  the incoming tap for keyboard navigation. The map skips taps where the position is uncertain, for example
  after scrolling. The names include the control and, when available, the row it belonged to.
  If a row starts with an age like "3 minutes ago" or a control just says "Image", the caption uses
  the destination title or Android activity name. The original text stays searchable.
- Click a screen to inspect it, or click a change mark with the mouse to jump directly to the comparison.
  The order menu sets how to step through a cluster in the inspector. **Distinct first** favours pictures
  that look different. **Changes first** prioritizes highlighted screens. **Walk order** follows the branches.
  The screens stay in place on the map.
- Use the arrow keys and Enter to move and open a screen. Esc returns to the previous view. The cluster
  name and the buttons beside it switch branches. Press `F` on the map to fit the whole app.
- **Flow** is the crawl's tree from the top down: under each screen stands what it leads to. **Sheet** puts the same
  screens side by side, packed to fill the window, with a bracket over those that share a parent. Press `1` and `2`.
- In Flow and Sheet, point at a screen to light the way to it from the start and see it larger. Click it to open it. From close by, pointing
  at a control in the picture draws a line to the screen it opens.
- In Flow and Sheet, scroll or drag to move, pinch or Ctrl-scroll to zoom. Names appear as you come closer. `F` fits everything again.
- `/` finds a screen by its name, title, any text on it, a control's label, its row or its id. `O` lists all of them as an outline.

In a comparison, each kind of difference has a mark of its own shape as well as its colour:

| Mark | Meaning |
|---|---|
| Diamond | **Changed**: its texts, controls or pixels differ |
| Circle with a plus | **New**: the base build has no such screen |
| Square with a minus, dashed | **Gone**: the crawl of the new build no longer reaches it |
| Wave | **Unstable**: its content changes by itself, so a difference says nothing ([crawl.md](crawl.md) "Unstable screens") |
| Hollow diamond | **Repeats a change**: a dialog or menu that differs only where the changed screen behind it shows. Review the one behind it |
| Arrow | **Route**: a control of the screen leads elsewhere, or is new, gone or renamed |
| Question mark | **Unknown**: the two walks do not say whether it differs |

The line above the map says how many screens differ and which part of the app has most of them; click that part to go
there. Click a mark's name to fade or show that kind. **Review** (or `J`) opens the first one; `J` and `K`, the arrow keys
or a swipe go on. Repeats are skipped. **Partial walk** means the crawl stopped at a limit, so a screen that is gone may only
not have been reached, and one that is new may be older than the base crawl went; its panel says so. A control the
crawl saw and did not try is never counted as a change, and **Findings** names the screens that have more controls than it
tries (`--max-actions`).

An open screen has four ways to compare: side by side, a wipe between the two, the pixels that differ, and **Controls**,
where the controls in the picture can be clicked to go where they lead. Hold `B` to put the base in the current
picture's place. The panel beside it lists the routes, texts, controls and areas that differ; point at one to see it on the
pictures, click it to come closer. Under "Technical details" are the `drive.py` steps that reach the screen.

## Compare phones, foldables and tablets

Capture the same walk on several displays. For example, to compare two builds, run

```bash
scripts/crawl.py app-pr.apk --base app-main.apk --out devices/ \
  --matrix device=phone,pixel-10-pro-fold,galaxy-z-trifold,tablet
open devices/report.html
```

Use the display buttons above the map to switch devices. Galaxy keeps the branch in place and leaves room
for the widest capture of each screen. On a small window the buttons fold into a menu. When available, the
map keeps the same appearance, language and text scale. **Copy link to this view** includes the capture.

Open a screen and choose **Compare displays**. Each picture keeps its aspect ratio. The numbers below it
give the original size in pixels, and a diamond marks a pixel difference on that display. Flip the entire
row between **Base** and **Current**, or choose a picture for a closer look. Missing pictures are labelled
**Not captured**. The walk records control positions on its original display. The map hides the tap targets
when a picture has different dimensions.

Try it in the [sample comparison](https://apksim.dev/latest/site-assets/app-map/index.html#screen=MainActivity-56e6a12b).
The four previews are separate captures. A folded cover needs its own capture too.

## Put it in a web page

`--site` writes `index.html`, a `pictures/` folder and `embed.js`. Copy the folder to any static host. To show the map
inside a page of yours, load `embed.js` from there and place the element:

```html
<script src="https://example.com/app-map/embed.js"></script>
<apksim-map height="720px"></apksim-map>
```

| Attribute | |
|---|---|
| `src` | The map's folder, when it is not where `embed.js` is |
| `height` | Any CSS length (default `640px`); the width is the page's |
| `view` | `changes` or `all` |
| `layout` | `galaxy`, `flow` or `sheet` |
| `screen` | The id of a screen to open |
| `theme` | `light` or `dark` (default: the reader's setting) |

The element is an `<iframe>`, so nothing of the map's can touch the page around it. The page keeps its own scrolling until
the reader clicks or taps the map, and has it back once they click elsewhere. A host that forbids framing (`X-Frame-Options`, or `frame-ancestors` in its policy) has to allow
your page. It posts `{type: "apksim-map", screen: ID or null}` to the page when a screen is opened or closed.

Use **Copy link to this view** in the menu to share a screen (`index.html#screen=ID`) or a cluster
(`index.html#layout=galaxy&cluster=ID`, where ID is a screen in the cluster). Add `&order=walk` for walk order.
The address can also include `view`, `layout` (`flow`, `sheet`, `galaxy`), `theme` and `combo`.

## On every pull request

[From a recorded bug to a pull request](bug-to-pr.md#walking-every-pull-request-with-no-recording) has the two workflows that crawl the default branch once and then
only the screens a pull request can reach. To put the map in front of the reviewer, add a step that hosts it and give
the comment its address, here with GitHub Pages from a `gh-pages` branch:

```yaml
  - name: The app map
    id: map
    run: |
      [ -f evidence/diff/crawl.json ] || exit 0    # no baseline yet, or the change reaches no screen
      apksim map evidence/diff --site site/pr-${{ github.event.number }} --no-full --no-open \
        --title "${{ github.event.repository.name }}" --link "${{ github.event.pull_request.html_url }}"
      pr-evidence.py comment --out evidence/comment.md --walk evidence/diff \
        --map "https://${{ github.repository_owner }}.github.io/${{ github.event.repository.name }}/pr-${{ github.event.number }}/"
      echo made=1 >> "$GITHUB_OUTPUT"
  - uses: peaceiris/actions-gh-pages@v4
    if: steps.map.outputs.made
    with:
      github_token: ${{ github.token }}
      publish_dir: site
      keep_files: true        # the other pull requests' maps stay
```

The comment then opens with a link to the map, and each changed, new or gone screen links to its place on it. GitHub Pages of
a public repository are public. For a private app use a host with a sign-in, or keep the map as an artifact:
`apksim map evidence/diff --file app-map.html` makes one file to upload.

(This workflow is a sketch for your repository: it was not run in CI here.)

## Limits

- The map shows what the crawl saw. A screen behind a control the crawl does not tap, or past its limits, is not on it;
  "The walk did not see everything" in the findings says what cut it short.
- Galaxy groups screens by the route the crawl took. A large branch can span several clusters, and a cluster can
  contain several small branches. At narrow widths some labels appear only when you zoom in.
- A screen has one place, under the screen it was first reached from. Its other ways in are in its panel, under "Reached from".
- `report.html` holds small pictures of every screen and up to 14 MB of larger ones; the rest and the full-size
  captures are read from the crawl's folder beside it.
- `crawl.json` is the data behind it, for other tools; the page's own format may change.

## Check

`scripts/appmap-check.py` checks the data on made-up crawls and drives the page in headless Chrome. It checks all three
layouts up to 600 screens, zoom continuity, pointer position, camera restoration, repeated titles, tap positions, opening a change from its mark, keyboard
review, addresses, search, phone sizes, a page that embeds the map and app texts that try to be code.
