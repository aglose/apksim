"""What Interface Builder would hold for this app: Main.storyboard, More.storyboard, three xibs."""
import struct
import zlib


def png(side, colour):
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + bytes(colour) * side) * side
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 6, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def build(app, n, car):
    screen = (0, 0, 393, 852)
    white = n.color("systemBackgroundColor")
    sb = n.Storyboard("Main", initial="tabs")

    # ---- Trips: a table with a prototype cell whose selection shows the trip ----
    name = n.label("Name", autolayout=True, points=17.0)
    days = n.label("Days", autolayout=True, points=13.0, UITextColor=n.color("secondaryLabelColor"))
    row = n.custom(n.cell("trip", [name, days], constraints=[
        n.constraint(name, "leading", "content", constant=20), n.constraint(name, "centerY", "content"),
        n.constraint(days, "trailing", "content", constant=-20), n.constraint(days, "centerY", "content")],
        UIAccessoryType=1), "TripCell")
    add = n.bar_item(system=4)
    trips = sb.scene("trips", n.controller("TripsViewController", "UITableViewController", UITitle="Trips",
                                           UINavigationItem=n.navigation_item("Trips", right=add)), n.table(screen))
    trips.segue("Show", "trip", "showTrip")
    trips.segue("Presentation", "add", "addTrip", source=add)
    trips.prototype(row, segue=trips.segues[0], nameLabel=name, daysLabel=days)
    trips.outlet("dataSource", n.OWNER, trips.root).outlet("delegate", n.OWNER, trips.root)

    # ---- One trip: Auto Layout, an embedded controller, buttons with and without code ----
    title = n.label("Title", autolayout=True, font=n.font(28.0, "Bold"))
    hint = n.label(n.text("Pack light", "hint.text"), autolayout=True)
    book = n.button("Book", autolayout=True)
    never = n.button("Forbidden", autolayout=True)
    sheet = n.button("Card", autolayout=True)
    box = n.view((0, 0, 0, 0), background=n.color(r=.9, g=.95, b=1.0), autolayout=True)
    root = n.view(screen, [title, hint, book, never, sheet, box], background=white)
    safe = n.safe_area(root)
    root.values["UIViewAutolayoutConstraints"] = [
        n.constraint(title, "top", safe, constant=16),
        n.constraint(title, "leading", safe, constant=20),
        n.constraint(hint, "top", title, "bottom", constant=8),
        n.constraint(hint, "leading", root, "leadingMargin"),
        n.constraint(book, "top", hint, "bottom", constant=24),
        n.constraint(book, "leading", title),
        n.constraint(never, "centerY", book),
        n.constraint(never, "leading", book, "trailing", constant=24),
        n.constraint(sheet, "centerY", book),
        n.constraint(sheet, "leading", never, "trailing", constant=24),
        n.constraint(box, "top", book, "bottom", constant=24, identifier="gap"),
        n.constraint(box, "leading", safe, constant=20),
        n.constraint(box, "trailing", safe, constant=-20),
        n.constraint(box, "height", constant=120),
    ]
    trip = sb.scene("trip", n.controller("TripViewController"), root)
    trip.outlet("titleLabel", title).outlet("box", box).action(book, "book:")
    trip.segue("Embed", "map", "embedMap", container=box)
    trip.segue("Show", "map", "forbidden", source=never)
    trip.segue("Show", "card", "card", source=sheet, UISegueClassName="CardSegue")

    where = n.label("Map", (10, 10, 200, 30))
    sb.scene("map", n.controller("MapViewController"), n.view(screen, [where], background=n.color("clearColor"))) \
        .outlet("label", where)

    # ---- Adding a trip: text, an unwind segue home ----
    field = n.text_field("Where to?", autolayout=True, UIAutocorrectionType=1, UIReturnKeyType=9)
    save, cancel = n.button("Save", autolayout=True), n.button("Cancel", autolayout=True)
    form = n.stack([field, save, cancel], vertical=True, spacing=12.0, autolayout=True)
    root = n.view(screen, [form], background=white)
    safe = n.safe_area(root)
    root.values["UIViewAutolayoutConstraints"] = n.pin(form, safe, 24, 20, None, 20)
    adding = sb.scene("add", n.controller("AddViewController"), root)
    adding.outlet("field", field)
    adding.segue("Unwind", identifier="save", source=save, UIAction="saveTrip:")
    adding.segue("Unwind", identifier="cancel", source=cancel, UIAction="cancelTrip:")

    # ---- Controls, outlet collections, gestures, runtime attributes, size classes ----
    on, amount = n.switch(True, autolayout=True), n.slider(3.0, 0.0, 10.0, autolayout=True)
    pick = n.segments(["Day", "Week", "Month"], 1, autolayout=True)
    stars = [n.label("★", autolayout=True, UITag=i + 1) for i in range(3)]
    row_of_stars = n.stack(stars, spacing=6.0, autolayout=True)
    state = n.label("ready", autolayout=True, UINumberOfLines=0)
    badge = n.custom(n.view((0, 0, 0, 0), autolayout=True, background=n.color("systemOrangeColor")), "BadgeView")
    all_of_it = n.stack(
        [state, on, amount, pick, row_of_stars, badge], vertical=True, spacing=16.0, alignment=1, autolayout=True
    )
    root = n.view(screen, [all_of_it], background=white)
    safe = n.safe_area(root)
    high = n.constraint(badge, "height", constant=40)
    badge.values["UIViewAutolayoutConstraints"] = [n.constraint(badge, "width", constant=120), high]
    amount.values["UIViewAutolayoutConstraints"] = [n.constraint(amount, "width", constant=200)]
    root.values["UIViewAutolayoutConstraints"] = n.pin(all_of_it, safe, 20, 20, None, None)
    controls = sb.scene("controls", n.controller("ControlsViewController", UITabBarItem=n.tab_item(
        "Controls", n.image(symbol="slider.horizontal.3"))), root)
    controls.outlet("state", state).outlet("badge", badge).collection("stars", stars).outlet("high", high)
    controls.action(on, "changed:", events=n.VALUE_CHANGED).action(amount, "changed:", events=n.VALUE_CHANGED)
    controls.action(pick, "changed:", events=n.VALUE_CHANGED)
    twice = n.tap(2)
    controls.gesture(badge, twice).action(twice, "badgeTapped:", events=0)
    controls.attribute(badge, "caption", "Gold").attribute(badge, "layer.cornerRadius", 12)
    controls.attribute(badge, "caps", True)
    controls.describe(badge, label="Rank", identifier="rank", element=True)
    controls.vary(high, "encodedConstant", {(0, 0): 40.0, (1, 2): 60.0, (2, 2): 90.0})

    # ---- A collection view with prototypes of a cell and a header, whose cells lead to a text and a picker ----
    letter = n.label("A", (0, 0, 100, 100), UITextAlignment=1, UIAutoresizingMask=18)
    photo = n.custom(n.cell("photo", [letter], (0, 0, 100, 100), "UICollectionViewCell",
                            UIBackgroundColor=n.color("systemIndigoColor")), "PhotoCell")
    heading = n.label("Header", (16, 0, 300, 40))
    header = n.custom(
        n.view((0, 0, 393, 40), [heading], "UICollectionReusableView", UIReuseIdentifier="heading"), "PhotoHeader"
    )
    photos = sb.scene(
        "photos",
        n.controller(
            "PhotosViewController",
            "UICollectionViewController",
            UITitle="Photos",
            UINavigationItem=n.navigation_item("Photos"),
        ),
        n.collection(screen, n.flow_layout((100.0, 100.0), 12.0, 8.0, (50.0, 40.0), (0.0, 16.0, 10.0, 16.0))),
    )
    photos.segue("Show", "note", "showNote")
    photos.prototype(photo, segue=photos.segues[0], letter=letter).prototype(
        header, kind="UICollectionElementKindSectionHeader", heading=heading
    )
    photos.outlet("dataSource", n.OWNER, photos.root).outlet("delegate", n.OWNER, photos.root)

    words = n.scroll_view(
        (16, 110, 361, 120),
        cls="UITextView",
        UIText="Written in the storyboard",
        UIFont=n.font(16.0),
        UITextColor=n.color("labelColor"),
        UIEditable=False,
        UIBackgroundColor=n.color("systemGray6Color"),
        UIAutocapitalizationType=2,
    )
    size = n.view((16, 240, 361, 160), cls="UIPickerView")
    root = n.view(screen, [words, size], background=white)
    note = sb.scene("note", n.controller("NoteViewController"), root)
    note.outlet("words", words).outlet("size", size).outlet("dataSource", n.OWNER, size).outlet(
        "delegate", n.OWNER, size
    )

    # ---- A fixed table ----
    def fixed(title):
        return n.cell(None, [n.label(title, (20, 12, 200, 20))])
    settings = sb.scene("settings", n.controller("SettingsViewController", "UITableViewController", UITitle="Settings",
        UITabBarItem=n.tab_item("Settings", n.image(symbol="gearshape"), UISelectedImage=n.image(symbol="gearshape.fill")),
        UIStaticDataSource=n.fixed_rows(("General", [fixed("Language"), fixed("Units")], None),
                                        ("About", [fixed("Licences")], "Version 1.0"))), n.table(screen, 1))
    settings.outlet("dataSource", n.OWNER, settings.root).outlet("delegate", n.OWNER, settings.root)

    home = sb.container(
        "home", "UINavigationController", [trips], UITabBarItem=n.tab_item("Trips", n.image(symbol="airplane"))
    )
    album = sb.container(
        "album", "UINavigationController", [photos], UITabBarItem=n.tab_item("Photos", n.image(symbol="photo"))
    )
    sb.container("tabs", "UITabBarController", [home, controls, album, settings])
    # The card is opened by a segue class of the app's and by name.
    line = n.label("A card", (20, 100, 300, 30))
    close = n.button("Close", (20, 150, 100, 40))
    sb.scene(
        "card",
        n.controller("CardViewController"),
        n.view(screen, [line, close], background=n.color("systemYellowColor")),
    ).action(close, "close:").outlet("line", line)
    sb.write(app, "Base")

    # ---- Nibs without a storyboard ----
    caption = n.label("caption", (8, 8, 200, 24))
    top = n.view((0, 0, 240, 40), [caption], background=n.color("systemTealColor"))
    n.Nib([top]).outlet("banner", top).outlet("bannerLabel", caption).write(app, "Banner")
    text = n.label("From its own nib", (20, 120, 300, 30))
    close = n.button("Done", (20, 170, 100, 40))
    # Interface Builder writes no picture for a button of the kit's own kinds, and that of a background into its configuration.
    cross = n.button("", (320, 120, 30, 30), kind=7, contents={0: {}})
    behind = n.Obj("UIBackgroundConfiguration", {"hasCustomized-image": True, "image": n.image(symbol="square.fill")})
    star = n.button("", (20, 230, 44, 44), contents={0: {}}, UIButtonConfiguration=n.Obj("UIButtonConfiguration", {
        "UIButtonConfigurationButtonStyle": 0, "UIButtonConfigurationBackground": behind}))
    root = n.view(screen, [text, close, cross, star], background=white)
    n.Nib([root]).outlet("view", root).outlet("text", text).action(close, "done:").write(app, "HelpView")

    # Tab items as Interface Builder writes them: pictures by name and by symbol, both keys of the selected one, an item
    # of the system's own (which has no title or picture), and what only some items set.
    for name, side, colour in ("tab", 50, (255, 0, 0, 255)), ("tab-selected", 60, (0, 200, 0, 255)), \
            ("tab-wide", 40, (0, 0, 255, 255)):
        (app / f"{name}@2x.png").write_bytes(png(side, colour))
    named = n.tab_item("Named", n.image("tab", template=True), UISelectedImage=n.image("tab-selected"), UITag=1,
                       UILandscapeImagePhone=n.image("tab-wide"), UIImageInsets=n.insets(6.0, 0.0, -6.0, 0.0),
                       UILandscapeImagePhoneInsets=n.insets(1.0, 2.0, 3.0, 4.0), UILargeContentSizeImage=n.image("tab-wide"),
                       UITitlePositionAdjustment=n.size(2.0, -3.0), UIBadgeValue="7",
                       UIBadgeColor=n.color("systemGreenColor"))
    symbol = n.tab_item("Symbol", n.image(symbol="house"), selected=n.image(symbol="house.fill"), UITag=2)
    system = n.tab_item(None, UIIsSystemItem=True, UISystemItem=8, UITag=3)
    n.Nib([named, symbol, system]).write(app, "TabItems")
