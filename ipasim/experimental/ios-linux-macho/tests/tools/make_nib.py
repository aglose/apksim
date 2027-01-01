#!/usr/bin/env python3
"""Reads and writes nibs (NIBArchive) and storyboards, for test apps on a machine without Xcode.

An app's apps/<Name>/resources.py describes what Interface Builder would hold; build.py calls it (see "Test resources"
there):

    def build(app, nib, car):                    # the .app folder, this module, make_car
        title = nib.label("Hello", (20, 100, 280, 30))
        root = nib.view((0, 0, 393, 852), [title])
        sb = nib.Storyboard("Main", initial="first")
        first = sb.scene("first", nib.controller("FirstViewController"), root)
        first.outlet("titleLabel", title)
        sb.write(app)

An object is Obj(class, {key: value}) with the keys a real nib has. Values: None, bool, int, float (F(x): 32 bits), str,
bytes, geometry (rect, point, size, insets), list, dict, Obj. What real nibs hold was learnt from the nibs of published
apps; keys that none of them had are marked "unverified" where they are used.

    make_nib.py FILE.nib...      prints the objects
    make_nib.py --check FILE...  reads each nib, writes it again and compares: does the writer know it all?
"""

import pathlib
import plistlib
import struct
import sys


class Bad(Exception):
    pass


# ---- The file ----
INT8, INT16, INT32, INT64, FALSE, TRUE, FLOAT, DOUBLE, DATA, NIL, OBJECT = range(11)
NUMBERS = {INT8: "<b", INT16: "<h", INT32: "<i", INT64: "<q", FLOAT: "<f", DOUBLE: "<d", OBJECT: "<I"}


def get_varint(b, p):
    value = shift = 0
    while True:
        byte = b[p]
        p += 1
        value |= (byte & 127) << shift
        shift += 7
        if byte & 128:
            return value, p
        if shift > 35:
            raise Bad("varint")


def varint(n):
    out = bytearray()
    while n > 127:
        out.append(n & 127)
        n >>= 7
    out.append(n | 128)
    return bytes(out)


class File:
    """What a nib holds: objects [(class, first value, count)], values [(key, type, value)], classes [(name,
    fallbacks)]."""

    def __init__(self, objects, values, classes, version=9, tail=b""):
        self.objects, self.values, self.classes, self.version, self.tail = objects, values, classes, version, tail

    def __eq__(self, other):
        return self.__dict__ == other.__dict__

    def name(self, i):
        return self.classes[self.objects[i][0]][0]

    def of(self, i):
        _, first, count = self.objects[i]
        return self.values[first:first + count]


def read(b):
    if b[:10] != b"NIBArchive":
        raise Bad("not a NIBArchive")
    one, version, n_objects, p, n_keys, at_keys, n_values, at_values, n_classes, at_classes = struct.unpack_from(
        "<10I", b, 10
    )
    if one != 1:
        raise Bad("format")
    objects, keys, values, classes = [], [], [], []
    for _ in range(n_objects):
        kind, p = get_varint(b, p)
        first, p = get_varint(b, p)
        count, p = get_varint(b, p)
        objects.append((kind, first, count))
    if p != at_keys:
        raise Bad("objects end elsewhere")
    for _ in range(n_keys):
        n, p = get_varint(b, p)
        keys.append(b[p:p + n].decode())
        p += n
    if p != at_values:
        raise Bad("keys end elsewhere")
    for _ in range(n_values):
        key, p = get_varint(b, p)
        kind, value = b[p], None
        p += 1
        if kind in NUMBERS:
            value = struct.unpack_from(NUMBERS[kind], b, p)[0]
            p += struct.calcsize(NUMBERS[kind])
        elif kind == DATA:
            n, p = get_varint(b, p)
            value = b[p:p + n]
            p += n
        elif kind not in (FALSE, TRUE, NIL):
            raise Bad(f"value type {kind}")
        values.append((keys[key], kind, value))
    if p != at_classes:
        raise Bad("values end elsewhere")
    for _ in range(n_classes):
        n, p = get_varint(b, p)
        extra, p = get_varint(b, p)
        fallbacks = struct.unpack_from(f"<{extra}i", b, p)
        p += 4 * extra
        classes.append((b[p:p + n].rstrip(b"\0").decode(), fallbacks))
        p += n
    return File(objects, values, classes, version, b[p:])


def write(f):
    keys = {}
    for key, _, _ in f.values:
        keys.setdefault(key, len(keys))
    parts = [b"".join(varint(x) for o in f.objects for x in o),
             b"".join(varint(len(k.encode())) + k.encode() for k in keys)]
    values = bytearray()
    for key, kind, value in f.values:
        values += varint(keys[key]) + bytes([kind])
        if kind in NUMBERS:
            values += struct.pack(NUMBERS[kind], value)
        elif kind == DATA:
            values += varint(len(value)) + value
    classes = b"".join(
        varint(len(n.encode()) + 1) + varint(len(e)) + struct.pack(f"<{len(e)}i", *e) + n.encode() + b"\0"
        for n, e in f.classes
    )
    parts += [bytes(values), classes]
    counts = [len(f.objects), len(keys), len(f.values), len(f.classes)]
    at, header = 50, []
    for count, part in zip(counts, parts):
        header += [count, at]
        at += len(part)
    return b"NIBArchive" + struct.pack("<10I", 1, f.version, *header) + b"".join(parts) + f.tail


def dump(f):
    out = []
    for i in range(len(f.objects)):
        out.append(f"#{i} {f.name(i)}")
        for key, kind, value in f.of(i):
            shown = f"#{value} {f.name(value)}" if kind == OBJECT else value.hex() if kind == DATA else \
                {FALSE: False, TRUE: True}.get(kind, value)
            out.append(f"    {key} = {shown}")
    return "\n".join(out)


# ---- Objects ----
class Obj:
    def __init__(self, cls, values=None, items=None, fallback=None):
        self.cls, self.values, self.items, self.fallback = cls, dict(values or {}), items, fallback

    def set(self, **values):
        self.values.update(values)
        return self


class F(float):
    """A 32-bit float."""


class Geometry(bytes):
    pass


def geometry(*numbers):
    return Geometry(b"\x07" + struct.pack(f"<{len(numbers)}d", *numbers))


rect = point = size = insets = geometry


def text(s, key=None):
    """A string; with a key, one that <storyboard or nib>.strings may translate."""
    o = Obj("NSLocalizableString" if key else "NSString", {"NS.bytes": s.encode()})
    if key:
        o.values["NSKey"] = key
    return o


def number(n):
    return Obj("NSNumber", {"NS.dblval" if isinstance(n, float) else "NS.intval": n})


def proxy(name):
    return Obj("UIProxyObject", {"UIProxiedObjectIdentifier": name})


OWNER, RESPONDER = proxy("IBFilesOwner"), proxy("IBFirstResponder")


class Encoder:
    def __init__(self, externals=()):
        self.objects, self.numbers, self.strings, self.kinds = [], {}, {}, []
        self.externals = dict(externals)  # id of an object that is not in this nib: its proxy
        self.keep = []

    def number_of(self, o):
        if isinstance(o, str):
            if o not in self.strings:
                self.strings[o] = text(o)
            o = self.strings[o]
        elif isinstance(o, (list, tuple)):
            o = Obj("NSArray", items=list(o))
        elif isinstance(o, dict):
            o = Obj("NSDictionary", items=[x for pair in o.items() for x in pair])
        elif isinstance(o, (bool, int, float)):
            o = number(o)
        o = self.externals.get(id(o), o)
        if id(o) not in self.numbers:
            self.numbers[id(o)] = len(self.objects)
            self.objects.append(None)
            self.keep.append(o)
            self.objects[self.numbers[id(o)]] = (o, self.values_of(o))
        return self.numbers[id(o)]

    def value(self, key, v):
        if v is None:
            return key, NIL, None
        if isinstance(v, bool):
            return key, TRUE if v else FALSE, None
        if isinstance(v, int):
            kind = (
                INT8 if -128 <= v < 128 else INT16 if -32768 <= v < 32768 else INT32 if -(2**31) <= v < 2**31 else INT64
            )
            return key, kind, v
        if isinstance(v, float):
            return key, FLOAT if isinstance(v, F) else DOUBLE, float(v)
        if isinstance(v, bytes):
            return key, DATA, bytes(v)
        return key, OBJECT, self.number_of(v)

    def values_of(self, o):
        out = [self.value(k, v) for k, v in o.values.items()]
        if o.items is not None:
            out.append(("NSInlinedValue", TRUE, None))
            out += [("UINibEncoderEmptyKey", OBJECT, self.number_of(x)) for x in o.items]
        return out

    def file(self):
        classes, values, objects = {}, [], []
        for o, own in self.objects:
            names = [o.cls, *([o.fallback] if o.fallback else [])]
            for n in names[::-1]:
                classes.setdefault(n, len(classes))
            objects.append((classes[o.cls], len(values), len(own)))
            values += own
        fallbacks = {o.cls: (classes[o.fallback],) for o, _ in self.objects if o.fallback}
        return File(objects, values, [(n, fallbacks.get(n, ())) for n in classes])


# ---- Nibs ----
TOUCH_UP_INSIDE, VALUE_CHANGED, EDITING_CHANGED = 1 << 6, 1 << 12, 1 << 17


class Nib:
    def __init__(self, top=(), connections=()):
        self.top, self.connections, self.pairs, self.accessibility, self.traits, self.externals = \
            list(top), list(connections), [], [], [], {}

    def outlet(self, label, to, source=OWNER):
        self.connections.append(
            Obj("UIRuntimeOutletConnection", {"UILabel": label, "UISource": source, "UIDestination": to})
        )
        return self

    def collection(self, label, to, source=OWNER, adds=False, kind="NSArray"):
        self.connections.append(Obj("UIRuntimeOutletCollectionConnection", {
            "UILabel": label, "UISource": source, "UIDestination": list(to), "runtimeCollectionClassName": kind,
            "addsContentToExistingCollection": adds}))
        return self

    def action(self, source, selector, to=OWNER, events=TOUCH_UP_INSIDE):
        self.connections.append(Obj("UIRuntimeEventConnection", {
            "UILabel": selector, "UISource": source, "UIDestination": to, "UIEventMask": events}))
        return self

    def gesture(self, view, *recognizers):
        return self.collection("gestureRecognizers", recognizers, view, adds=True)

    def attribute(self, o, path, value):
        """A user-defined runtime attribute."""
        self.pairs.append(Obj("UINibKeyValuePair", {"UIObject": o, "UIKeyPath": path, "UIValue": boxed(value)}))
        return self

    def describe(self, o, label=None, identifier=None, hint=None, traits=None, element=None):
        given = {"UIAccessibilityLabel": label, "UIAccessibilityIdentifier": identifier, "UIAccessibilityHint": hint,
                 "UIAccessibilityTraits": boxed(traits), "UIIsAccessibilityElement": boxed(element)}
        self.accessibility.append(Obj("UIRuntimeAccessibilityConfiguration", {
            "UIAccessibileObject": o, **{k: v for k, v in given.items() if v is not None}}))
        return self

    def vary(self, o, path, records):
        """Values by size class: {(width, height): value}, 0 for any."""
        self.traits.append(
            Obj(
                "_UIAttributeTraitStorage",
                {
                    "UIObject": o,
                    "UIKeyPath": path,
                    "UIRecords": [
                        Obj(
                            "_UIAttributeTraitStorageRecord",
                            {
                                "UITraitCollection": traits(*k) if any(k) else None,
                                "UIValue": (
                                    Obj(
                                        "_NSLayoutConstraintConstant",
                                        {"UISymbolicConstant": None, "UINumericConstant": float(v)},
                                    )
                                    if path == "encodedConstant"
                                    else boxed(v)
                                ),
                            },
                        )
                        for k, v in records.items()
                    ],
                },
            )
        )
        return self

    def vary_members(self, view, path, records):
        """Which constraints ("traitStorageConstraints") or subviews ("traitStorageSubviews"): {(w, h): (added,
        removed)}."""
        everything = []
        for added, removed in records.values():
            everything += [x for x in [*added, *removed] if not any(x is y for y in everything)]
        self.traits.append(
            Obj(
                "_UIRelationshipTraitStorage",
                {
                    "UIObject": view,
                    "UIKeyPath": path,
                    "UIRelationshipCandidates": everything,
                    "UIRecords": [
                        Obj(
                            "_UIRelationshipTraitStorageRecord",
                            {
                                "UITraitCollection": traits(*k) if any(k) else None,
                                "UIAddedObjects": list(a),
                                "UIRemovedObjects": list(r),
                            },
                        )
                        for k, (a, r) in records.items()
                    ],
                },
            )
        )
        return self

    def data(self):
        encoder = Encoder({k: p for k, (_, p) in self.externals.items()})
        # UINibObjectsKey lists what is woken: every object of the nib that is no part of another.
        objects, seen = [], set()

        def walk(o):
            if isinstance(o, (list, tuple)):
                for x in o:
                    walk(x)
            elif isinstance(o, dict):
                walk(list(o.values()))
            elif isinstance(o, Obj) and id(o) not in seen and id(o) not in self.externals:
                seen.add(id(o))
                if o.cls not in PLAIN and not o.cls.startswith("NS") or o.cls == "NSLayoutConstraint":
                    objects.append(o)
                walk(list(o.values.values()))
                walk(o.items or [])
        walk(self.top)
        proxies = [OWNER, RESPONDER]
        lists = [Obj("_UITraitStorageList", {"UITopLevelObject": self.top[0], "UITraitStorages": self.traits,
                                             "UIDescendants": []})] if self.traits else []
        encoder.number_of(
            Obj(
                "NSObject",
                {
                    "UINibTopLevelObjectsKey": proxies + self.top,
                    "UINibObjectsKey": proxies + objects,
                    "UINibConnectionsKey": self.connections,
                    "UINibVisibleWindowsKey": [],
                    "UINibAccessibilityConfigurationsKey": self.accessibility,
                    "UINibTraitStorageListsKey": lists,
                    "UINibKeyValuePairsKey": self.pairs,
                },
            )
        )
        return write(encoder.file())

    def write(self, app, name):
        path = pathlib.Path(app) / f"{name}.nib"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(self.data())


PLAIN = {
    "UIProxyObject",
    "UIColor",
    "UIFont",
    "UIFontDescriptor",
    "UIImageNibPlaceholder",
    "UIButtonContent",
    "UISegment",
    "UITapRecognizer",
    "UITraitCollection",
    "UINib",
}


def boxed(v):
    if isinstance(v, (bool, int, float)):
        return number(int(v) if isinstance(v, bool) else v)
    if isinstance(v, Geometry):
        n = [f"{x:g}" for x in struct.unpack(f"<{len(v) // 8}d", v[1:])]
        if len(n) == 4:
            return Obj("NSValue", {"NS.special": 3, "NS.rectval": "{{%s, %s}, {%s, %s}}" % tuple(n)})
        return Obj("NSValue", {"NS.special": 2, "NS.sizeval": "{%s, %s}" % tuple(n)})
    return v


def traits(width=0, height=0):
    key = "UITraitCollectionBuiltinTrait-_UITraitName"
    return Obj("UITraitCollection", {k: v for k, v in {
        key + "HorizontalSizeClass": width, key + "VerticalSizeClass": height}.items() if v})


# ---- Views ----
def color(name=None, r=0.0, g=0.0, b=0.0, a=1.0):
    values = {
        "UIColorComponentCount": 4,
        "UIRed": F(r),
        "UIGreen": F(g),
        "UIBlue": F(b),
        "UIAlpha": F(a),
        "UIRed-Double": float(r),
        "UIGreen-Double": float(g),
        "UIBlue-Double": float(b),
        "UIAlpha-Double": float(a),
    }
    return Obj("UIColor", {**({"UISystemColorName": name} if name else {}), **values})


def font(points=17.0, weight="", style=None, name=None):
    if style:
        return Obj("UIFont", {"UIFontName": ".SFUI-Regular", "UIFontPointSize": float(points), "UIFontTraits": 0,
                              "UISystemFont": True, "UIIBTextStyle": "UICTFontTextStyle" + style})
    usage = {"": "Regular", "Bold": "Emphasized", "Semibold": "Demi"}.get(weight, weight)
    values = {"UIFontName": name or ".SFUI-" + (weight or "Regular"), "UIFontPointSize": float(points),
              "UIFontTraits": 2 if weight == "Bold" else 0, "UISystemFont": name is None}
    if not name:
        values["UIFontDescriptor"] = Obj("UIFontDescriptor", {"UIFontDescriptorAttributes": {
            "NSCTFontUIUsageAttribute": f"CTFont{usage}Usage", "NSFontSizeAttribute": float(points)}})
    return Obj("UIFont", values)


def image(name=None, symbol=None, width=0, height=0, template=False):
    return Obj("UIImageNibPlaceholder", {
        "UIImageWidth": F(width), "UIImageHeight": F(height), "UIResourceName": name or symbol,
        "UISystemSymbolResourceName": symbol, "UISymbolImageConfiguration": None, "UIResourceCatalogName": None,
        "UIRenderingMode": 2 if template else 0})


def custom(o, cls):
    """The object with a class of the app's."""
    o.values = {"UIClassName": cls, "UIOriginalClassName": o.cls, **o.values}
    o.cls = "UIClassSwapper"
    return o


def view(frame, subviews=(), cls="UIView", background=None, autolayout=False, constraints=(), **more):
    x, y, w, h = frame
    o = Obj(
        cls,
        {
            "UIBounds": rect(0.0, 0.0, w, h),
            "UICenter": point(x + w / 2, y + h / 2),
            "UIAutoresizeSubviews": True,
            "UIAutoresizingMask": 0,
            "UIOpaque": True,
        },
    )
    if subviews:
        o.values["UISubviews"] = list(subviews)
    if background:
        o.values["UIBackgroundColor"] = background
    if autolayout:
        o.values["UIViewDoesNotTranslateAutoresizingMaskIntoConstraints"] = True
    if constraints:
        o.values["UIViewAutolayoutConstraints"] = list(constraints)
    o.values.update(more)
    return o


def label(string, frame=(0, 0, 0, 0), points=17.0, **more):
    kind = more.pop("font", None) or font(points)
    base = {
        "UIContentMode": 7,
        "UIUserInteractionDisabled": True,
        "UIText": string,
        "UIFont": kind,
        "UITextColor": color("darkTextColor"),
        "UIShadowOffset": size(0.0, -1.0),
        "UITextAlignment": 4,
        "UIOpaque": False,
        "UIViewContentHuggingPriority": "{251, 251}",
    }
    return view(frame, cls="UILabel", **{**base, **more})


def button(title, frame=(0, 0, 0, 0), kind=1, contents=None, **more):
    states = contents or {0: {"UITitle": title}}
    return view(
        frame,
        cls="UIButton",
        **{
            "UIOpaque": False,
            "UIButtonType": kind,
            "UIFont": font(15.0),
            "UIButtonStatefulContent": {
                s: Obj("UIButtonContent", {"UIShadowColor": color(r=0.5, g=0.5, b=0.5), **c}) for s, c in states.items()
            },
            **more,
        },
    )


def image_view(picture, frame=(0, 0, 0, 0), mode=0, **more):
    return view(
        frame,
        cls="UIImageView",
        **{"UIContentMode": mode, "UIUserInteractionDisabled": True, "UIImage": picture, "UIOpaque": False, **more},
    )


def text_field(placeholder, frame=(0, 0, 0, 0), **more):
    return view(frame, cls="UITextField", **{
        "UIBorderStyle": 3, "UIPlaceholder": placeholder, "UIFont": font(14.0), "UITextColor": color("darkTextColor"),
        "UIContentHorizontalAlignment": 1, "UITextAlignment": 4, "UIOpaque": False, "UIAdjustsFontSizeToFit": True,
        "UIMinimumFontSize": F(17), "UIClearButtonOffset": size(0.0, 0.0), "UIAutocorrectionType": 0, **more})


def switch(on, frame=(0, 0, 51, 31), **more):
    return view(
        frame,
        cls="UISwitch",
        **{"UIOpaque": False, "UISwitchEnabled": True, **({"UISwitchOn": True} if on else {}), **more},
    )


def slider(value, low=0.0, high=1.0, frame=(0, 0, 0, 0), **more):
    return view(
        frame,
        cls="UISlider",
        **{"UIOpaque": False, "UIValue": F(value), "UIMinValue": F(low), "UIMaxValue": F(high), **more},
    )


def segments(titles, selected=0, frame=(0, 0, 0, 0), **more):
    return view(
        frame,
        cls="UISegmentedControl",
        **{
            "UIOpaque": False,
            "UISelectedSegmentIndex": selected,
            "UISegments": [
                Obj("UISegment", {"UISegmentInfo": t, "UISegmentPosition": i}) for i, t in enumerate(titles)
            ],
            **more,
        },
    )


def stack(arranged, vertical=False, spacing=0.0, alignment=0, distribution=0, frame=(0, 0, 0, 0), **more):
    return view(
        frame,
        arranged,
        "UIStackView",
        **{
            "UIOpaque": False,
            "UIStackViewAxis": int(vertical),
            "UIStackViewDistribution": distribution,
            "UIStackViewAlignment": alignment,
            "UIStackViewSpacing": float(spacing),
            "UIStackViewBaselineRelative": False,
            "UIStackViewLayoutMarginsRelative": False,
            "UIStackViewArrangedSubviews": list(arranged),
            "UIViewLayoutMargins": insets(0.0, 0.0, 0.0, 0.0),
            **more,
        },
    )


def scroll_view(frame, subviews=(), cls="UIScrollView", **more):
    return view(frame, subviews, cls, **{"UIClipsToBounds": True, "UIMultipleTouchEnabled": True, "UIBouncesZoom": True,
                                         "UIScrollViewContentInsetAdjustmentBehavior": 0, **more})


def bar_item(title=None, system=None, picture=None, **more):
    values = {"UIEnabled": True, "UIStyle": 1, "UIWidth": F(0)}
    if system is not None:
        values.update(UIIsSystemItem=True, UISystemItem=system)
    if title is not None:
        values["UITitle"] = title
    if picture is not None:
        values["UIImage"] = picture
    return Obj("UIBarButtonItem", {**values, **more})


def tap(taps=1, touches=1):
    return Obj("UITapGestureRecognizer", {"UITapGestureRecognizer._imp": Obj("UITapRecognizer", {
        "UITapRecognizer.numberOfTapsRequired": taps, "UITapRecognizer.numberOfTouchesRequired": touches})})


def safe_area(owner):
    guide = Obj(
        "UILayoutGuide", {"UILayoutGuideIdentifier": "UIViewSafeAreaLayoutGuide", "UILayoutGuideOwningView": owner}
    )
    owner.values.setdefault("UIViewLayoutGuides", []).append(guide)
    return guide


ATTRIBUTES = {
    n: i + 1
    for i, n in enumerate(
        "left right top bottom leading trailing width height centerX centerY lastBaseline firstBaseline leftMargin "
        "rightMargin topMargin bottomMargin leadingMargin trailingMargin centerXMargins centerYMargins".split()
    )
}


def constraint(first, attribute, second=None, attribute2=None, constant=0.0, multiplier=1.0, relation=0, priority=1000,
               identifier=None):
    a, b = ATTRIBUTES[attribute], ATTRIBUTES[attribute2 or attribute]
    # The keys without V2 are for systems without margins: there a margin is the edge, 8 points further.
    plain = lambda x: {13: 1, 14: 2, 15: 3, 16: 4, 17: 5, 18: 6, 19: 9, 20: 10}.get(x, x)
    inset = lambda x: {13: 8, 15: 8, 17: 8, 14: -8, 16: -8, 18: -8}.get(x, 0)
    old = constant - inset(a)
    values = {"NSFirstItem": first, "NSFirstAttribute": plain(a), "NSFirstAttributeV2": a}
    if second is not None:
        values.update(NSSecondItem=second, NSSecondAttribute=plain(b), NSSecondAttributeV2=b)
        old += inset(b)
    if relation:
        values["NSRelation"] = relation
    if multiplier != 1:
        values["NSMultiplier"] = float(multiplier)
    if old:
        values["NSConstant"] = float(old)
    if constant:
        values["NSConstantV2"] = float(constant)
    if priority != 1000:
        values["NSPriority"] = priority
    if identifier:
        values["NSLayoutIdentifier"] = identifier
    return Obj("NSLayoutConstraint", {**values, "NSShouldBeArchived": True})


def pin(child, to, top=0, leading=0, bottom=0, trailing=0):
    """Constraints for the edges given (None leaves one out); positive distances go inwards."""
    edges = [("top", top, 1), ("leading", leading, 1), ("bottom", bottom, -1), ("trailing", trailing, -1)]
    return [constraint(child, e, to, constant=float(d * sign)) for e, d, sign in edges if d is not None]


# ---- Tables: prototype cells and fixed rows (keys unverified) ----
def cell(identifier, content=(), frame=(0, 0, 393, 44), cls="UITableViewCell", constraints=(), **more):
    """A cell of a table or (cls="UICollectionViewCell") a collection view. constraints: may name the content view
    "content"."""
    table_cell = cls == "UITableViewCell"
    inner = view((0, 0, frame[2], frame[3]), content, "UITableViewCellContentView" if table_cell else "UIView",
                 **{"UIMultipleTouchEnabled": True, "UIClipsToBounds": True, "UIOpaque": False})
    for k in constraints:
        k.values = {key: inner if v == "content" else v for key, v in k.values.items()}
    inner.values["UIViewAutolayoutConstraints"] = list(constraints) or None
    return view(frame, [inner], cls, **{"UIContentView": inner, "UIReuseIdentifier": identifier,
                                        **({"UITableViewCellStyle": 0} if table_cell else {}), **more})


def table(frame, style=0, cls="UITableView", **more):
    return scroll_view(
        frame,
        cls=cls,
        **{
            "UIStyle": style,
            "UITableViewStyle": style,
            "UISeparatorStyle": 1,
            "UIRowHeight": F(-1),
            "UIEstimatedRowHeight": F(-1),
            "UISectionHeaderHeight": F(-1),
            "UISectionFooterHeight": F(-1),
            "UIAlwaysBounceVertical": True,
            "UIBackgroundColor": color("systemBackgroundColor"),
            **more,
        },
    )


def flow_layout(item=(50.0, 50.0), line=10.0, between=10.0, header=(0.0, 0.0), inset=(0.0, 0.0, 0.0, 0.0)):
    return Obj(
        "UICollectionViewFlowLayout",
        {
            "UILineSpacing": F(line),
            "UIInteritemSpacing": F(between),
            "UIItemSize": size(*item),
            "UIEstimatedItemSize": size(0.0, 0.0),
            "UIHeaderReferenceSize": size(*header),
            "UISectionInset": insets(*inset),
            "UIScrollDirection": 0,
        },
    )


def collection(frame, layout, **more):
    return scroll_view(
        frame,
        cls="UICollectionView",
        **{
            "UICollectionLayout": layout,
            "UIBackgroundColor": color("systemBackgroundColor"),
            "UIAlwaysBounceVertical": True,
            **more,
        },
    )


def nested(nib):
    return Obj(
        "UINib", {"captureEnclosingNIBBundleOnDecode": True, "archiveData": Obj("NSData", {"NS.bytes": nib.data()})}
    )


def fixed_rows(*sections):
    """The data source of a static table: (header, [cells], footer)."""
    return Obj("UITableViewDataSource", {"UITableViewSections": [Obj("UITableViewSection", {
        "UITableViewSectionHeaderTitle": header, "UITableViewSectionFooterTitle": footer,
        "UITableViewSectionRows": [Obj("UITableViewRow", {"UITableViewRowCell": c}) for c in cells]})
        for header, cells, footer in sections]})


# ---- Storyboards ----
def controller(cls="UIViewController", base="UIViewController", **more):
    o = Obj(base, {"UIKeyEdgesForExtendedLayout": 15, "UIKeyAutomaticallyAdjustsScrollViewInsets": True, **more})
    return o if cls == base else custom(o, cls)


def navigation_item(title=None, left=None, right=None, **more):
    values = {"UITitle": title, "UILeftBarButtonItem": left, "UIRightBarButtonItem": right}
    return Obj("UINavigationItem", {**{k: v for k, v in values.items() if v is not None}, **more})


def tab_item(title, picture=None, selected=None, **more):
    values = {"UIEnabled": True, "UITitle": title, "UIImage": picture, "UISelectedTemplateImage": selected}
    return Obj("UITabBarItem", {**{k: v for k, v in values.items() if v is not None}, **more})


class Scene:
    """One controller with its view. Connections are made as in Interface Builder, with the controller as OWNER; which
    of the two nibs (the scene's or its view's) they belong to is worked out here."""

    def __init__(self, board, name, vc, root):
        self.board, self.name, self.vc, self.root, self.segues = board, name, vc, root, []
        self.view_nib = Nib([root] if root else [])
        self.scene_connections, self.outside = [], {}

    # In the view's nib.
    def outlet(self, label, to, source=None):
        if source is None and self.in_view(to) or source is not None:
            self.view_nib.outlet(label, to, source or OWNER)
        else:
            self.scene_connections.append(("outlet", self.vc, label, to))
        return self

    def in_view(self, o):
        return o is not None and not any(o is s for s in self.segues)

    def __getattr__(self, name):  # action, collection, gesture, attribute, describe, vary...
        def forward(*a, **k):
            getattr(self.view_nib, name)(*a, **k)
            return self
        if name.startswith("_") or not hasattr(Nib, name):
            raise AttributeError(name)
        return forward

    def bar_action(self, item, selector):
        """The action of an item of the controller's navigation item, which is in the scene's nib."""
        self.scene_connections.append(("action", item, selector, self.vc))
        return self

    def segue(
        self, kind, to=None, identifier=None, source=None, events=TOUCH_UP_INSIDE, label=None, container=None, **more
    ):
        """kind: Show, ShowDetail, Embed (as real storyboards have them); Push, Modal, Presentation,
        PopoverPresentation, Unwind (keys unverified). source: the control or gesture recognizer in the view, a bar
        item, or a cell."""
        values = {"UIIdentifier": identifier} if identifier else {}
        name = {"ShowDetail": "Show"}.get(kind, kind)
        if to:
            values["UIDestinationViewControllerIdentifier"] = to
        if name == "Show":
            values["UIActionName"] = (
                "showDetailViewController:sender:" if kind == "ShowDetail" else "showViewController:sender:"
            )
        if kind == "Embed":
            values.update(UIPerformOnViewLoad=True, UIContainerView=None)
        values.update(more)
        template = Obj(f"UIStoryboard{name}SegueTemplate", values)
        self.segues.append(template)
        self.scene_connections.append(("outlet", template, "viewController", self.vc))
        if container is not None:
            self.view_nib.outlet("containerView", container, template)
        if source is not None and label:
            self.view_nib.outlet(label, template, source)
        elif source is not None and source.cls == "UIBarButtonItem":
            self.scene_connections.append(("action", source, "perform:", template))
        elif source is not None:
            self.view_nib.action(source, "perform:", template, events if "Gesture" not in source.cls else 0)
        return self

    def prototype(self, row, segue=None, kind=None, **outlets):
        """A prototype cell of the scene's table or collection view, or with a kind a header or footer of the latter;
        the keys are unverified. segue: one of the scene's, for the cell's selection."""
        name, nib = row.values["UIReuseIdentifier"], Nib([row])
        for label, o in outlets.items():
            nib.outlet(label, o, row)
        words = ("UITableViewCellPrototypeNibs", "UITableViewCellPrototypeNibExternalObjects")
        if "UICollectionLayout" in self.root.values:
            words = ("UICollectionViewCellNibDict", "UICollectionViewCellPrototypeNibExternalObjects")
        if kind:
            name, words = f"{kind}/{name}", ("UICollectionViewSupplementaryViewNibDict", None)
        if segue:
            nib.outlet("selectionSegueTemplate", proxy("UpstreamPlaceholder-segue"), row)
            self.root.values.setdefault(words[1], {})[name] = {"UpstreamPlaceholder-segue": segue}
        self.root.values.setdefault(words[0], {})[name] = nested(nib)
        return self

    def prepare(self):
        """The view's nib, with stand-ins for what is in the scene's; and the values that belong to the controller."""
        names = {}
        for i, o in enumerate([self.vc, *self.segues, *self.outside.values()]):
            names[f"UpstreamPlaceholder-{self.name}-{i + 1}"] = o
        self.view_nib.externals = {id(o): (o, proxy(n)) for n, o in names.items()}
        self.vc.values["UIExternalObjectsTableForViewLoading"] = names
        if self.segues:
            self.vc.values["UIStoryboardSegueTemplates"] = list(self.segues)
        self.vc.values["UIStoryboardIdentifier"] = self.name
        if self.root:
            name = f"{self.name}-view"
            if not any(c.values["UILabel"] == "view" for c in self.view_nib.connections):
                self.view_nib.outlet("view", self.root)
            self.vc.values["UINibName"] = name
            self.board.files[name] = self.view_nib.data()

    def connect(self, nib):
        nib.outlet("storyboard", self.board.placeholder, self.vc)
        for kind, source, name, to in self.scene_connections:
            nib.outlet(name, to, source) if kind == "outlet" else nib.action(source, name, to, 0)


class Storyboard:
    def __init__(self, name, initial=None):
        self.name, self.initial, self.scenes, self.files = name, initial, {}, {}
        self.placeholder = proxy("UIStoryboardPlaceholder")

    def scene(self, name, vc, root=None):
        self.scenes[name] = s = Scene(self, name, vc, root)
        s.children = []
        return s

    def container(self, name, base, scenes, bar=None, cls=None, **more):
        """A UINavigationController or UITabBarController with the scenes whose controllers it starts with."""
        vcs = [s.vc for s in scenes]
        key, bar_cls = (
            ("UINavigationBar", "UINavigationBar") if base == "UINavigationController" else ("UITabBar", "UITabBar")
        )
        bar = bar or view((0, 0, 393, 44 if key == "UINavigationBar" else 49), cls=bar_cls)
        s = self.scene(
            name, controller(cls or base, base, UIViewControllers=vcs, UIChildViewControllers=vcs, **{key: bar}, **more)
        )
        s.children = list(scenes)
        return s

    def write(self, app, localization=None):
        def together(s):
            return [s, *(x for c in s.children for x in together(c))]
        for s in self.scenes.values():
            s.prepare()
        for s in self.scenes.values():
            nib = Nib([s.vc])
            nib.outlet("sceneViewController", s.vc)
            for x in together(s):
                x.connect(nib)
            self.files[s.name] = nib.data()
        folder = pathlib.Path(app) / (localization + ".lproj" if localization else "") / f"{self.name}.storyboardc"
        folder.mkdir(parents=True, exist_ok=True)
        for name, data in self.files.items():
            (folder / f"{name}.nib").write_bytes(data)
        info = {"UIViewControllerIdentifiersToNibNames": {n: n for n in self.scenes}, "UIStoryboardVersion": 1}
        if self.initial:
            info["UIStoryboardDesignatedEntryPointIdentifier"] = self.initial
        with (folder / "Info.plist").open("wb") as f:
            plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)


def main():
    checking = sys.argv[1:2] == ["--check"]
    bad = total = 0
    for path in sys.argv[2 if checking else 1:]:
        data = pathlib.Path(path).read_bytes()
        if not checking:
            print(dump(read(data)))
            continue
        if data[:8] == b"bplist00":
            continue
        total += 1
        try:
            f = read(data)
            if read(write(f)) != f:
                raise Bad("differs when written again")
        except (Bad, IndexError, struct.error, UnicodeDecodeError) as e:
            bad += 1
            print(f"{path}: {e}")
    if checking:
        print(f"{total - bad} of {total} nibs read and written again")
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
