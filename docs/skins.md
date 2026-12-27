# Skins

A skin is a device frame image plus the device it frames. apksim stores them and `apksim skin` adds, shows and
exports them. They are local data: anyone can add their own, and a private skin stays on the machine; apksim itself
carries skins for its named folding devices and Samsung phones ("Built-in skins"). This page is the format, the commands, and how a running instance draws one ("Drawing"). `serve` and `beam`
hand them to a browser tab, which draws the frame around its canvas (docs/serve.md "Skins").

## Format

A skin is a folder, `skins/NAME/` in the skin store (`~/Library/Application Support/apksim/skins/NAME/` for an installed release on a Mac):

```
skin.json
frame.png         the device, with a transparent screen hole
frame-land.png    optional: the landscape frame (else frame.png rotated)
mask.png          optional: the screen's shape (alpha), for round or notched screens; the screen's size
```

```json
{
  "name": "pixel-9",
  "title": "Pixel 9",
  "frame": "frame.png",
  "screen": { "x": 64, "y": 58, "width": 1080, "height": 2424, "cornerRadius": 96 },
  "device": "411x914@2.625",
  "kind": "phone",
  "cutout": { "type": "hole", "x": 540, "y": 52, "radius": 24 },
  "source": { "url": "https://...", "license": "CC BY 4.0", "author": "..." }
}
```

- `name` is `[a-z0-9-]+`, and the folder's name.
- `screen` is in the frame image's pixels: where the app's pixels go. `cornerRadius` clips its corners; `mask`
  overrides it for any other shape.
- `device` is a `--device` value: a preset (`phone`, `tablet`...), `WxH[@density]` in dp, or `WxHpx@Ndpi`. Using the
  skin implies it unless the launch names its own `--device` ("Drawing"). A device profile file is not supported yet.
- `kind` is `phone`, `foldable`, `tablet`, `desktop`, `tv` or `watch`; derived from `device` when absent.
- `cutout` is optional: `type` (`hole`), and `x`, `y`, `radius` in frame pixels: the centre and radius of the camera
  hole. A `notch` or `pill` written by hand with `width` and `height` instead of `radius` is that rectangle around the
  centre. The app receives this bounding box. The frame image draws the camera itself.
  For a camera in a corner, use the device’s cutout bounds, which may be larger than the visible lens.
  When the distances from the box’s centre to two edges differ by at most 1 device pixel, the safe inset follows the shorter edge of the screen.
  On all skins, including built-in phones with a camera hole, the visible status bar is the taller of
  24 dp and the top safe inset. For example, the Galaxy S25 skin raises it from 68 to 101 pixels.
- `frame-land.png` is the frame for the display turned to ROTATION_90 (the device's top edge on the left), the same
  image turned and redrawn (lighting, buttons); it must be `frame.png`'s size turned, or it is not used.
- `source` is free text shown by `skin show`, for attribution.
- `cover` is optional, for a folding device: `{"frame": "cover.png", "screen": {...}, "cutout": {...}}`, the frame
  around the cover display, with the same fields as the skin's own. It is drawn, and its corners and cutout told to
  the app, while the device is closed (`fold closed`, `--fold closed`); the skin stays on through a fold. `skin add`
  has no option for it: write it into skin.json by hand.
- `fold` is optional, for a folding device's fold animation in the Mac window: `{"back": "back.png", "edge":
  "#rrggbb", "body": {"x", "y", "width", "height", "radius"}, "keys": [[top, bottom], ...]}`. `back` is the open
  device seen from behind, upright (the front's left edge on its right), `frame.png`'s size: a panel's back that has
  no display (the Flip's bottom half, the TriFold's left panel) is drawn from it. `edge` is the frame's metal, the
  colour of the sides drawn between front and back; `body` is the body's rectangle and corner radius in `frame.png`'s
  pixels, the outline the sides follow; `keys` are the side keys on the body's right edge, as pixel rows. Without
  it a fold draws plain glass and grey sides around the picture's edge.
- The aspect of `screen` must match the device's pixels within 1%, or the skin is refused with both sizes.

## Commands

```
apksim skin add NAME --frame frame.png [--screen X,Y,W,H | --screen auto] [--corner-radius PX]
                     [--device NAME|WxH@D] [--kind KIND] [--title T] [--cutout hole:X,Y,R]
                     [--mask mask.png] [--frame-land F] [--license L] [--author A] [--source-url U] [--force]
apksim skin add --from DIR|ZIP|URL      an existing skin folder (skin.json + images), zipped or not
apksim skin list [--json]               name, title, device, kind, local or shared
apksim skin show NAME [--json]          skin.json, the resolved device, a check of the images
apksim skin preview NAME [--out PNG]    the frame with a test pattern in the screen (default NAME-preview.png)
apksim skin remove NAME
apksim skin export NAME [--out ZIP]
```

- `--screen auto` finds the largest fully transparent (alpha 0) region that does not reach the image's edge: the
  transparent pixels around a rounded frame connect to the edge, the hole does not. Its corner radius is worked out
  from what the hole lacks of its bounding box. A camera cut-out drawn opaque inside the screen makes that radius too
  big: pass `--corner-radius` for such a frame. Anti-aliased hole edges (alpha above 0) are left out of the hole, so
  the rectangle can be a pixel smaller than the artist drew; use `--screen X,Y,W,H` to set it.
- With `--screen auto` or explicit coordinates and no `--device`, `skin add` prints sizes that fit (at densities 2.625
  and 2) and exits 2; it never guesses.
- `skin show` and `skin add` warn when the frame covers more than 10% of the screen rectangle (the position is
  probably wrong); `skin preview` draws the frame over the pattern, so any misfit shows.
- Direct `skin add` converts JPEG or GIF images to PNG; `skin add --from` requires PNG images. `--force` replaces a skin of the same name.
- `skin add --from` takes a folder, a zip (files at the top or inside one folder) or an http(s) URL of a zip, at most
  64 MB unpacked, with no paths that leave the folder. The name is the one in its skin.json. `skin export` writes the
  same layout, so the two round-trip.

## Drawing

`apksim --skin NAME app.apk` (or the `skin NAME` command, or Device > Skin in the window) puts a skin around the
screen. The launch takes the skin's `device` unless `--device` names one; that device must have the skin's screen shape
(either orientation, within 1%), or a line says so and no skin is drawn. An unknown or broken skin stops the launch with
exit 2, as a bad `--device` does. A skin edited or shared by hand is held to `skin add`'s rules there and by the `skin`
command (the screen inside the frame, its aspect within 1% of the device's, the mask the screen's size, a known kind). `skin` alone says where everything falls now and lists the stored skins; `skin off`
takes it away. `skin NAME` for a skin with another device switches to that device, as `device` does; a `device`,
`size` or Device Type switch to another shape turns the skin off and says so.

- **Geometry.** The display's pixels set the scale: device pixels per frame pixel, from the screen's long side. The
  display is centred in the hole; the shapes agree within 1%, so a pixel or a few of the hole can be left around it,
  drawn black as a device's glass is. The frame turns with the display's rotation as a device does (`rotate`:
  ROTATION_90 puts the device's top edge, and its camera, on the left), with `frame-land.png` when the skin has one,
  and turns a quarter more when a display's orientation still differs from the frame's (a landscape tablet in a
  portrait frame).
- **The window** (`Skinning`, `simwindow.m`'s `SkinView`) is the frame's size: the frame image above the screen, the
  screen and the black behind it clipped to `cornerRadius` or `mask` (stretched over the hole). Clicks on the bezel go nowhere; the screen's own view takes the rest,
  with the app's coordinates as before. While a skin is on the window is not resized by dragging (the frame has its
  own shape); Zoom In/Out, Actual Size and Fit Screen scale it. `skin off` gives the bare window back at actual size.
  The status bar, the gesture handle and the software keyboard are drawn inside the screen, clipped with it.
- **What the app is told** (`SkinShape`): the cutout as the display's `DisplayCutout` (its bounds on the nearest edge,
  the safe inset on that side clearing it), and `cornerRadius` as four `RoundedCorner`s, from `Display.getCutout()` and
  `getRoundedCorner()` and in every window's `WindowInsets` (`getDisplayCutout()`, `getRoundedCorner()`, and
  `getInsets(Type.displayCutout())`, from insets sources as a device's window manager adds them). They follow the
  rotation. With no skin the app sees none, as before. `insets` shows them as the app's windows have them.
- **Screenshots.** `shot FILE` is still the app's pixels alone (clipped to a circle on round watches unless `--raw` is passed). `shot --skin FILE` (File > Save Screen with Skin,
  Cmd+Opt+S) is the screen in the frame, at the frame's size scaled to the display, transparent outside the device.
- **Headless and Linux** there is no window, but the device, what the app is told and `shot --skin` are the same.
- **`--device-kind KIND`** (phone, foldable, tablet, desktop, tv, watch) gives a launch that cannot read the skin store
  (a beamed instance, a server skin's start on a visitor's Mac) the skin's kind with its `--device`.
- **The device's kind** is the skin's `kind` when it names one: a `227x227@2` skin of kind `watch` runs as a watch
  (round, UI_MODE_TYPE_WATCH, no bars), as `--device watch` would, at launch and with `skin NAME`.
- **Test runs** (`--instrument`) take the skin's device and report its cutout and corners; nothing is drawn. The
  shape follows the framework's display (its size and rotation), so UiDevice's rotation turns it too.
- **Flight recordings** keep the skin's shape (not its images) in each checkpoint's device, and a `skin NAME` command
  is journaled with its shape (`--shape TOKEN`). `apksim replay` starts with that shape (`-Dapksim.skinShape`) and the device's
  kind as each checkpoint records it (`-Dapksim.deviceKind`, never inferred from the skin) and repeats the switches, so the app gets the same device, cutout and corners with or without
  that skin stored where it replays: the recorded shape wins over a stored skin of that name whose shape has changed.
  `window click` is not journaled: its touches are.
- A warm launch has the standby's environment, so the launcher passes `APKSIM_SKINS_DIR` and `APKSIM_SKINS` on as
  `-Dapksim.skinsDir` and `-Dapksim.skinsShared`.

`scripts/skin-window-check.py APK [--window]` writes a fixture skin into a temporary store and checks the cutout and
corners the app sees, `shot --skin`'s pixels (bezel, camera, the app's pixels in the screen, transparency outside),
rotation, `skin off`, a device switch and an unknown skin's exit; with `--window` (Mac), clicks through the window at
the screen's corners, on the floating button and on the bezel (`window click X Y`, points of the window's content;
`window` reports the content's size and the device pixels per point). CI runs it headless in the Linux image
(`ci-smoke.sh`).

## Built-in skins

These skins come with apksim, inside apksim.jar (`runtime/src/main/resources/dev/apksim/skins/`). Each frames the
`--device` of the same name:

| Skin | Frames |
|---|---|
| `pixel-10-pro-fold` | open (2076x2152, the camera in the screen's top right corner) and, through `cover`, closed (the 1080x2364 panel, of which the display is 1079 px wide: whole dp; the camera top centre, the hinge on the left); Moonstone, the camera block on its back |
| `galaxy-z-fold7` | open (1968x2184, the camera at the top of the right half) and closed (1080x2520, the hinge on the left) |
| `galaxy-z-flip7` | open (1080x2520, the hinge's breaks in the side rails) and closed (the 948x1048 FlexWindow edge to edge, the two lenses and the flash inside its bottom left, the hinge below it) |
| `galaxy-z-trifold` | open (2160x1584, the hinges' breaks at its thirds) and closed (1080x2520, a hinge down each side) |
| `galaxy-s25`, `galaxy-s25-plus`, `galaxy-s25-ultra`, `galaxy-a56` | the phone (1080x2340, the punch hole top centre) |

They are found after the store and the shared folders, so a stored skin of the same name replaces one; `skin list`
shows them as `built-in`. A page of `serve` or `beam` is given a folding skin's cover frame (`cover.png`) and its
geometry (`cover` in `/api/skins`), but draws only the open frame itself: closed, it draws none unless it draws the
cover. Every frame is drawn from the device's published sizes, not taken from artwork, at the panel's own pixels per
millimetre, so the bezels are the device's, by `scripts/gen-device-skins.java` (`java scripts/gen-device-skins.java`
writes the frames, backs and skin.json files; the
panels must agree with `Fold.java`). In the Mac window a fold plays as the device closing or opening in its frame
(docs/internals/fold-and-skins.md, `Fold`); `scripts/fold-frames.m` renders that animation from a skin's frames, with no app running.

## Where skins are

The store is `skins/` in the state folder for an installed release (`~/Library/Application Support/apksim/skins` on a Mac,
`$XDG_STATE_HOME/apksim/skins`, else `~/.local/state/apksim/skins`, on Linux) and `~/.apksim/skins` for a source
checkout: `add` and `remove` work there, whatever the install (`APKSIM_SKINS_DIR` names another folder). A release
before 0.99.0 kept skins in `~/.apksim/skins`; the first launch of a newer one moves them. `APKSIM_SKINS` adds folders of skins (colon-separated), searched after the store, so a team can keep a
shared set in a repository; `skin list` shows them as `shared` and `skin remove` leaves them alone.

## Check

`scripts/skin-check.py` draws a frame with a known hole, adds it, and checks the found rectangle and radius, the
preview's pixels, the zip round trip and each refusal.
