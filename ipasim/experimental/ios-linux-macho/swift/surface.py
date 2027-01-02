#!/usr/bin/env python3
"""The surface of SwiftUI: declarations for the names that apps import, and what keeps them apart from what is implemented.

  surface.py write   makes Surface/<Area>.swift from the names of swiftui-names.txt: every function, initializer and property that nothing
                     else in SwiftUI/ declares, with a body that says "gap" (or keeps what it was given). Run once for each growth of the
                     list; it replaces those files, so what is implemented has to be elsewhere by then.
  surface.py prune   takes out of Surface/ what SwiftUI/'s other folders declare by now. To be run after a merge.
  surface.py names [DEMAND]   adds to swiftui-names.txt those of a demand list (demand.py writes them): only names, none of the apps'.

A name says all of a declaration but the names of generic parameters, default values, attributes such as @ViewBuilder and `mutating`; those
are in tables here, from the documentation. By hand are the types, Surface/Types.swift, the protocols, Surface/Protocols.swift, and what
the documentation has beyond the names, Surface/Documented.swift.
"""
import collections
import functools
import importlib.util
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
BY_HAND = ("Types.swift", "Protocols.swift", "Documented.swift")
FOLDER, SURFACE, NAMES = HERE / "SwiftUI", HERE / "SwiftUI" / "Surface", HERE / "swiftui-names.txt"
MISSING = HERE / "swiftui-missing.txt"


# ---- Swift source, as far as it is needed: where declarations begin and end ----

def blank(text):
    """The text with the insides of comments and strings turned to spaces: braces and semicolons left are code."""
    out, i, n = list(text), 0, len(text)
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i) + 2 or n
        elif text[i] == '"':
            j = i + 1
            while j < n and text[j] not in '"\n':
                if text.startswith("\\(", j):  # an interpolation: to its end
                    depth, j = 1, j + 2
                    while depth and j < n:
                        depth += (text[j] == "(") - (text[j] == ")")
                        j += 1
                    continue
                j += 2 if text[j] == "\\" else 1
            j += 1
        else:
            i += 1
            continue
        for k in range(i, min(j, n)):
            if out[k] != "\n":
                out[k] = " "
        i = j
    return "".join(out)


class Unit:
    """A declaration: text[start:end] with the comments before it, `head` up to its body, the span inside its braces, its first line."""
    def __init__(self, text, code, start, first, end, body):
        self.start, self.first, self.end, self.body = start, first, end, body
        self.head = re.sub(r"\s+", " ", code[first:body[0] - 1 if body else end]).strip()
        self.text = text[first:end]


START = re.compile(r"(?:(?:@\w+(?:\([^)]*\))?|public|open|final|internal|private|fileprivate|static|class|mutating|nonmutating|override|required|dynamic|convenience|nonisolated(?:\(unsafe\))?|"
                   r"indirect|lazy|weak|unowned(?:\(\w+\))?|infix|prefix|package|consuming|borrowing)(?:\(set\))?\s+)*"
                   r"(?:struct|class|enum|protocol|extension|actor|func|init[?!]?|deinit|var|let|subscript|typealias|associatedtype|case|import|operator)\b")


def units(text, code, a, b):
    """The declarations between a and b, at that level."""
    out, i = [], a
    while i < b:
        before = i
        while i < b and (code[i].isspace() or code[i] == ";"):
            i += 1
        if i >= b:
            break
        if code[i] == "#":  # #if and the like, a line by itself
            i = code.find("\n", i)
            if i < 0:
                break
            continue
        m = START.match(code, i, b)
        if not m:
            raise ValueError(f"no declaration here: {text[i:i + 80]!r}")
        first, i, depth, body, end = i, m.end(), 0, None, None
        kind = m.group().split()[-1].rstrip("?!")
        while i < b:
            c = code[i]
            if c in "([":
                depth += 1
            elif c in ")]":
                depth -= 1
            elif c == "{" and not depth:
                level, j = 1, i + 1
                while level:
                    level += (code[j] == "{") - (code[j] == "}")
                    j += 1
                # `var x = { ... }()` and `var a = f { }`: only a body ends the declaration
                body, i = (i + 1, j - 1), j
                if kind in ("var", "let") and re.match(r"\s*(\(|,|\.)", code[j:j + 20]):
                    body = None
                    continue
                end = i
                break
            elif c == "{":
                level, j = 1, i + 1
                while level:
                    level += (code[j] == "{") - (code[j] == "}")
                    j += 1
                i = j
                continue
            elif c == ";" and not depth:
                end = i + 1
                break
            elif c == "\n" and not depth and not re.search(r"(,|->|=|\bwhere|&|:|\()\s*$", code[first:i]) and not re.match(r"\s*(where\b|\{|->|\.|\?|:)", code[i:i + 200]):
                end = i
                break
            i += 1
        end = end if end is not None else i
        # a comment behind it on the same line belongs to it, those right above too
        line = text.find("\n", end)
        line = len(text) if line < 0 else line
        if not code[end:line].strip():
            end = min(line, b) if b < len(text) else line
        start = first
        while True:
            p = text.rfind("\n", 0, start - 1) if start else -1
            s = text[p + 1:start].strip()
            if start and p + 1 >= before and s.startswith("///"):
                start = p + 1
            else:
                break
        out.append(Unit(text, code, start, first, end, body))
        i = max(i, end)
    return out


DECLARES = re.compile(r"(?:^|\s)(struct|class|enum|protocol|typealias|actor|extension)\s+([\w.]+)")


def kind_name(u):
    m = DECLARES.search(re.sub(r"@\w+(\([^)]*\))?", " ", u.head))
    m = m if m and not re.search(r"\b(func|var|let|init|case|subscript|associatedtype)\b", u.head[:m.start()]) else None
    return (m[1], m[2]) if m else (None, None)


def swift_files(but=SURFACE):
    return sorted(p for p in FOLDER.rglob("*.swift") if not (but and p.is_relative_to(but)))


def split(text, by=","):
    """At commas outside brackets."""
    out, depth, last = [], 0, 0
    for i, c in enumerate(text):
        if c in "(<[{":
            depth += 1
        elif c in ")]}" or c == ">" and text[i - 1] != "-":
            depth -= 1
        elif c == by and not depth:
            out.append(text[last:i].strip())
            last = i + 1
    return [x for x in [*out, text[last:].strip()] if x]


class Type:
    """A type as the source declares it. params: [(name, constraint)], fields: [(name, type, default)]."""
    def __init__(self, kind, params, area, home):
        self.kind, self.params, self.area, self.home, self.fields, self.tokened = kind, params, area, home, [], False


AREAS = {1: "Core", 2: "Layout", 3: "Draw", 4: "Controls", 5: "Lists", 6: "Navigation", 7: "Motion", 8: "Data"}


def source_types():
    """All types of the module, by path: what the generated extensions need to know of them."""
    out, folders = {}, {name: n for n, name in AREAS.items()}
    for p in [*swift_files(), SURFACE / "Types.swift", SURFACE / "Protocols.swift"]:
        text = p.read_text()
        code = blank(text)
        folder = folders.get(p.parent.name, 1)
        marks = [(m.start(), int(m[1])) for m in re.finditer(r"^// MARK: .*\((\d)\)$", text, re.M)]

        def walk(a, b, where, area):
            for u in units(text, code, a, b):
                area = next((n for at, n in reversed(marks) if at < u.start), area)
                kind, name = kind_name(u)
                if kind == "extension":
                    base = tuple(name.split("."))
                    if u.body and where == ():
                        walk(*u.body, base, area)
                    if base in out and out[base].home == p and re.search(r": .*_ApxTokened", u.head):
                        out[base].tokened = True
                    continue
                if kind in ("struct", "class", "enum", "protocol"):
                    here = where + (name,)
                    after = u.head.split(name, 1)[1]
                    params = []
                    if after.startswith("<") and kind != "protocol":
                        depth = 0
                        for i, c in enumerate(after):
                            depth += (c == "<") - (c == ">" and after[i - 1] != "-")
                            if not depth:
                                break
                        params = [tuple((x + ":").split(":", 2)[:2]) for x in split(after[1:i])]
                        params = [(n.strip(), c.strip()) for n, c in params]
                    t = out.setdefault(here, Type(kind, params, area, p))
                    t.area = area if t.area == 1 else t.area
                    t.tokened |= t.home == p and ("_ApxTokened" in after or "init(_apx t: _ApxToken)" in u.text)
                    if u.body:
                        walk(*u.body, here, area)
                elif where and out.get(where) and out[where].home == p and re.search(r"\b(var|let) ", u.head) and "static" not in u.head and where in out and not (u.body and "=" not in u.head) and "@" not in u.head.replace("@usableFromInline", ""):
                    decl = re.split(r"\b(?:var|let) ", re.sub(r"\s+", " ", u.text.rstrip("; ")), maxsplit=1)[1]
                    for f in split(decl):
                        m = re.match(r"`?(\w+)`?\s*(?::\s*([^=]+?))?\s*(?:=\s*(.+))?$", f)
                        if m and m[2]:
                            out[where].fields.append((m[1], m[2], m[3]))
        walk(0, len(text), (), folder)
    return out


# ---- What a name does not tell ----

C_NAMES = {"NSBundle": "Bundle", "NSUserDefaults": "UserDefaults", "OS_os_log": "OSLog"}
KEYWORDS = set("in for where is as default repeat if else import extension case self Type Self protocol switch return init operator struct class enum "
               "func var let static while do try throw throws rethrows guard break continue inout subscript internal private public".split())
BUILDERS = {"View": "@ViewBuilder ", "ToolbarContent": "@ToolbarContentBuilder ", "Commands": "@CommandsBuilder ", "Scene": "@SceneBuilder "}

# (label, type) or (function, label, type) -> the documented default. `_` is a parameter without a label.
DEFAULTS = {
    ("alignment", "Alignment"): ".center", ("alignment", "HorizontalAlignment"): ".center", ("alignment", "VerticalAlignment"): ".center",
    ("spacing", "CGFloat?"): "nil", ("onDismiss", "(() -> Void)?"): "nil", ("edges", "Edge.Set"): ".all", ("edges", "VerticalEdge.Set"): ".all",
    ("fillStyle", "FillStyle"): "FillStyle()", ("style", "FillStyle"): "FillStyle()", ("eoFill", "Bool"): "false", ("anchor", "UnitPoint"): ".center",
    ("anchor", "UnitPoint?"): "nil", ("placement", "ToolbarItemPlacement"): ".automatic", ("placement", "SearchFieldPlacement"): ".automatic",
    ("prompt", "Text?"): "nil", ("titleVisibility", "Visibility"): ".automatic", ("displayedComponents", "DatePickerComponents"): "[.hourAndMinute, .date]",
    ("onEditingChanged", "(Bool) -> Void"): "{ _ in }", ("onCommit", "() -> Void"): "{}", ("supportsOpacity", "Bool"): "true", ("including", "GestureMask"): ".all",
    ("count", "Int"): "1", ("minimumDuration", "Double"): "0.5", ("maximumDistance", "CGFloat"): "10", ("pressing", "((Bool) -> Void)?"): "nil",
    ("onAppear", "perform", "(() -> Void)?"): "nil", ("onDisappear", "perform", "(() -> Void)?"): "nil", ("resizingMode", "Image.ResizingMode"): ".stretch",
    ("capInsets", "EdgeInsets"): "EdgeInsets()", ("ignoresSafeAreaEdges", "Edge.Set"): ".all", ("shadow", "color", "Color"): "Color(.sRGBLinear, white: 0, opacity: 0.33)",
    ("shadow", "x", "CGFloat"): "0", ("shadow", "y", "CGFloat"): "0", ("offset", "x", "CGFloat"): "0", ("offset", "y", "CGFloat"): "0",
    ("position", "x", "CGFloat"): "0", ("position", "y", "CGFloat"): "0", ("antialiased", "Bool"): "false", ("isEnabled", "Bool"): "true", ("initial", "Bool"): "false",
    ("showsIndicators", "Bool"): "true", ("frame", "width", "CGFloat?"): "nil", ("frame", "height", "CGFloat?"): "nil", ("minWidth", "CGFloat?"): "nil",
    ("idealWidth", "CGFloat?"): "nil", ("maxWidth", "CGFloat?"): "nil", ("minHeight", "CGFloat?"): "nil", ("idealHeight", "CGFloat?"): "nil", ("maxHeight", "CGFloat?"): "nil",
    ("tableName", "String?"): "nil", ("bundle", "Bundle?"): "nil", ("comment", "StaticString?"): "nil", ("store", "UserDefaults?"): "nil",
    ("response", "Double"): "0.5", ("dampingFraction", "Double"): "0.825", ("blendDuration", "Double"): "0", ("autoreverses", "Bool"): "true",
    ("weight", "Font.Weight?"): "nil", ("design", "Font.Design?"): "nil", ("weight", "Font.Weight"): ".regular", ("design", "Font.Design"): ".default",
    ("Color.init", "opacity", "Double"): "1", ("allowsFullSwipe", "Bool"): "true", ("edge", "HorizontalEdge"): ".trailing", ("transaction", "Transaction"): "Transaction()",
    ("scale", "CGFloat"): "1", ("minimumInterval", "Double?"): "nil", ("paused", "Bool"): "false", ("padding", "_", "Edge.Set"): ".all", ("padding", "_", "CGFloat?"): "nil",
    ("bold", "_", "Bool"): "true", ("italic", "_", "Bool"): "true", ("monospaced", "_", "Bool"): "true", ("underline", "_", "Bool"): "true", ("strikethrough", "_", "Bool"): "true",
    ("color", "Color?"): "nil", ("disableAutocorrection", "_", "Bool?"): "true", ("interactiveDismissDisabled", "_", "Bool"): "true",
    ("navigationBarBackButtonHidden", "_", "Bool"): "true", ("onSubmit", "of", "SubmitTriggers"): ".text", ("axes", "Axis.Set"): "[.horizontal, .vertical]",
    ("ScrollView.init", "_", "Axis.Set"): ".vertical", ("ViewThatFits.init", "in", "Axis.Set"): "[.horizontal, .vertical]", ("properties", "MatchedGeometryProperties"): ".frame",
    ("isSource", "Bool"): "true", ("subject", "Text?"): "nil", ("message", "Text?"): "nil", ("attachmentAnchor", "PopoverAttachmentAnchor"): ".rect(.bounds)",
    ("arrowEdge", "Edge"): ".top", ("modifiers", "EventModifiers"): ".command", ("interactions", "FocusInteractions"): ".automatic", ("ignoresSafeArea", "_", "SafeAreaRegions"): ".all",
    ("horizontal", "Bool"): "true", ("vertical", "Bool"): "true", ("displayMode", "SearchFieldPlacement.NavigationBarDrawerDisplayMode"): ".automatic",
    ("sortDescriptors", "[NSSortDescriptor]"): None, ("predicate", "NSPredicate?"): "nil", ("animation", "Animation?"): "nil", ("role", "TabRole?"): "nil",
    ("dismissButton", "Alert.Button?"): "nil", ("Alert.Button.cancel", "_", "(() -> Void)?"): "{}", ("action", "(() -> Void)?"): "{}", ("blur", "options", "GraphicsContext.BlurOptions"): "GraphicsContext.BlurOptions()",
    ("options", "GraphicsContext.GradientOptions"): "GraphicsContext.GradientOptions()", ("options", "GraphicsContext.FilterOptions"): "GraphicsContext.FilterOptions()",
    ("lineWidth", "CGFloat"): "1", ("impact", "weight", "SensoryFeedback.Weight"): ".medium", ("impact", "intensity", "Double"): "1", ("isTargeted", "(Bool) -> Void"): "{ _ in }",
    ("removeLast", "_", "Int"): "1", ("transform", "CGAffineTransform"): "CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)", ("condition", None): None,
    ("SecureField.init", "prompt", "Text?"): None, ("SecureField.init", "onCommit", "() -> Void"): None, ("pinnedViews", "PinnedScrollableViews"): "PinnedScrollableViews()",
    ("children", "AccessibilityChildBehavior"): ".ignore", ("options", "SymbolEffectOptions"): ".default",
    ("total", "V"): "1.0", ("total", "T"): "1.0", ("countsDown", "Bool"): "true", ("showsHours", "Bool"): "true", ("pauseTime", "Date?"): "nil", ("dynamicTypeSize", None): None,
    ("coordinateSpace", None): None, ("in", "Gradient.ColorSpace"): ".perceptual", ("completionCriteria", "AnimationCompletionCriteria"): ".logicallyComplete",
    ("withAnimation", "_", "Animation?"): ".default", ("specifier", "String"): None, ("limitBehavior", None): None, ("isPresented", "Binding<Bool>?"): "nil",
}
# In Surface/Types.swift a field is called otherwise than the label of what goes there; and what a field has that nothing goes to.
SYNONYMS = {"in": "bounds", "displayedComponents": "components", "pinnedViews": "pinned", "minimumValueLabel": "minimum", "maximumValueLabel": "maximum", "dismissButton": "button"}
USUAL = {"onEditingChanged": "{ _ in }", "onCommit": "{}", "action": "{}", "axis": ".horizontal", "axes": ".vertical", "alignment": ".center", "placement": ".automatic",
         "pinned": "[]", "components": "[.hourAndMinute, .date]"}
# Two names for the same call, of which the old one gives way: `system(size:weight:design:)` without optionals, `background(_:alignment:)`.
SECOND = {"init(_: UIColor)", "system(size: CGFloat, weight: Font.Weight, design: Font.Design)", "background(_: T, alignment: Alignment)", "overlay(_: T, alignment: Alignment)", "onLongPressGesture"}
MUTATING = {"Path": r"(?!applying)", "GraphicsContext": r"translateBy|scaleBy|rotate|concatenate|addFilter|clip", "NavigationPath": "", "PresentationMode": "",
            "LocalizedStringKey.StringInterpolation": "", "MutableCollection": "", "RangeReplaceableCollection": ""}
KEEPS = {"State", "LazyState", "Binding", "FocusState", "FocusState.Binding", "AppStorage", "SceneStorage", "FetchedResults", "AccessibilityFocusState",
         "AccessibilityFocusState.Binding", "UIHostingController", "ImageRenderer"}      # `nonmutating set`, or a class
# What a function of a protocol returns as `some`, when it is not the protocol itself.
OPAQUE = {"PreferenceKey": "View", "DynamicViewContent": "DynamicViewContent", "Shape": "View", "DynamicTableRowContent": "View", "WidgetBundleBuilder": "Widget",
          "ToolbarContentBuilder": "ToolbarContent"}
# The environment's defaults: those of the documentation, or of a view in a window without any modifier.
ENVIRONMENT = {
    "managedObjectContext": "NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)",  # one without a store, as documented
    "_buttonBorderShape": "ButtonBorderShape(_apx: _ApxToken(\"automatic\"))", "accessibilityReduceMotion": "false", "colorScheme": ".light", "contentTransition": "ContentTransition(_apx: _ApxToken(\"identity\"))", "controlSize": ".regular",
    "displayScale": "2", "dynamicTypeSize": ".large", "imageScale": ".medium", "isEnabled": "true", "isPresented": "false", "isSearching": "false",
    "layoutDirection": ".leftToRight", "lineLimit": "nil", "lineSpacing": "0", "locale": "Locale.current", "menuIndicatorVisibility": ".automatic",
    "minimumScaleFactor": "1", "multilineTextAlignment": ".leading", "navigationIndicatorVisibility": ".automatic", "scenePhase": ".active", "truncationMode": ".tail",
    "dismiss": "DismissAction(end: { _apxGap(\"dismiss, with nothing to dismiss\") })", "dismissSearch": "DismissSearchAction(end: {})",
    "openURL": "OpenURLAction(handler: { _ in .systemAction })", "presentationMode": ".constant(PresentationMode(isPresented: false))",
}
# Static values that the documentation lists for the types that are only a word here. No app was seen to import some of them; Xcode's module
# has them all, so an app that is compiled here may use them.
WORDS = """
SymbolRenderingMode: monochrome multicolor hierarchical palette
SymbolColorRenderingMode: flat gradient
SymbolVariants: none circle square rectangle fill slash
ContentTransition: identity opacity interpolate
Text.Scale: default secondary
Text.LineStyle.Pattern: solid dot dash dashDot dashDotDot
Gradient.ColorSpace: device perceptual
Glass: regular clear identity
GlassEffectTransition: identity matchedGeometry materialize
SubmitLabel: done go send join route search return next continue
TextInputAutocapitalization: never words sentences characters
MenuOrder: automatic priority fixed
ButtonBorderShape: automatic capsule roundedRectangle circle
ButtonRepeatBehavior: automatic enabled disabled
ButtonSizing: automatic fitted flexible
PresentationDetent: medium large
PresentationAdaptation: automatic none popover sheet fullScreenCover
PresentationContentInteraction: automatic resizes scrolls
PresentationBackgroundInteraction: automatic enabled disabled
SearchFieldPlacement: automatic toolbar toolbarPrincipal sidebar navigationBarDrawer
SearchFieldPlacement.NavigationBarDrawerDisplayMode: automatic always
SearchPresentationToolbarBehavior: automatic avoidHidingContent
ScrollBounceBehavior: automatic always basedOnSize
ScrollDismissesKeyboardMode: automatic immediately interactively never
ScrollIndicatorVisibility: automatic visible hidden never
ScrollEdgeEffectStyle: automatic hard soft
ContentMarginPlacement: automatic scrollContent scrollIndicators
ViewAlignedScrollTargetBehavior.LimitBehavior: automatic always alwaysByFew alwaysByOne never
ListSectionSpacing: default compact
ListItemTint: monochrome
NavigationSplitViewVisibility: automatic all doubleColumn detailOnly
TabRole: search
TabBarMinimizeBehavior: automatic onScrollDown onScrollUp never
SpacerSizing: flexible fixed
PageTabViewStyle.IndexDisplayMode: automatic always never
PageIndexViewStyle.BackgroundDisplayMode: automatic always interactive never
ToolbarItemPlacement: automatic principal navigation status primaryAction secondaryAction confirmationAction cancellationAction destructiveAction navigationBarLeading navigationBarTrailing topBarLeading topBarTrailing bottomBar keyboard
ToolbarPlacement: automatic navigationBar bottomBar tabBar
ToolbarRole: automatic navigationStack browser editor
ToolbarTitleDisplayMode: automatic inline large inlineLarge
ToolbarDefaultItemKind: title sidebarToggle
ContainerBackgroundPlacement: navigation navigationSplitView tabView widget
AnimationCompletionCriteria: logicallyComplete removed
AnyTransition: identity opacity slide scale
SensoryFeedback: success warning error selection increase decrease start stop alignment levelChange pathComplete impact
SensoryFeedback.Weight: light medium heavy
SensoryFeedback.Flexibility: rigid solid soft
AccessibilityActionKind: default escape magicTap
AccessibilityChildBehavior: ignore contain combine
CommandGroupPlacement: appInfo appSettings systemServices appVisibility appTermination newItem saveItem importExport printItem undoRedo pasteboard textEditing textFormatting toolbar sidebar windowSize windowArrangement help windowList singleWindowList
"""
# `.sidebar` for SidebarListStyle(): the programs that use one have its body in them.
SHORT = """
ToggleStyle: automatic=DefaultToggleStyle switch=SwitchToggleStyle button=ButtonToggleStyle
PrimitiveButtonStyle: glass=GlassButtonStyle glassProminent=GlassProminentButtonStyle
LabelStyle: automatic=DefaultLabelStyle iconOnly=IconOnlyLabelStyle titleOnly=TitleOnlyLabelStyle titleAndIcon=TitleAndIconLabelStyle
ProgressViewStyle: automatic=DefaultProgressViewStyle linear=LinearProgressViewStyle circular=CircularProgressViewStyle
GaugeStyle: automatic=DefaultGaugeStyle linearCapacity=LinearCapacityGaugeStyle accessoryLinear=AccessoryLinearGaugeStyle accessoryCircular=AccessoryCircularGaugeStyle accessoryCircularCapacity=AccessoryCircularCapacityGaugeStyle
MenuStyle: automatic=DefaultMenuStyle borderlessButton=BorderlessButtonMenuStyle button=ButtonMenuStyle
GroupBoxStyle: automatic=DefaultGroupBoxStyle
ControlGroupStyle: automatic=AutomaticControlGroupStyle navigation=NavigationControlGroupStyle compactMenu=CompactMenuControlGroupStyle palette=PaletteControlGroupStyle
FormStyle: automatic=AutomaticFormStyle grouped=GroupedFormStyle columns=ColumnsFormStyle
DatePickerStyle: automatic=DefaultDatePickerStyle compact=CompactDatePickerStyle graphical=GraphicalDatePickerStyle wheel=WheelDatePickerStyle
LabeledContentStyle: automatic=AutomaticLabeledContentStyle
DisclosureGroupStyle: automatic=AutomaticDisclosureGroupStyle
ListStyle: automatic=DefaultListStyle plain=PlainListStyle grouped=GroupedListStyle inset=InsetListStyle insetGrouped=InsetGroupedListStyle sidebar=SidebarListStyle
PickerStyle: automatic=DefaultPickerStyle inline=InlinePickerStyle menu=MenuPickerStyle segmented=SegmentedPickerStyle wheel=WheelPickerStyle palette=PalettePickerStyle navigationLink=NavigationLinkPickerStyle
TextFieldStyle: automatic=DefaultTextFieldStyle plain=PlainTextFieldStyle roundedBorder=RoundedBorderTextFieldStyle
TabViewStyle: automatic=DefaultTabViewStyle page=PageTabViewStyle sidebarAdaptable=SidebarAdaptableTabViewStyle tabBarOnly=TabBarOnlyTabViewStyle
IndexViewStyle: page=PageIndexViewStyle
NavigationViewStyle: automatic=DefaultNavigationViewStyle stack=StackNavigationViewStyle columns=ColumnNavigationViewStyle
NavigationSplitViewStyle: automatic=AutomaticNavigationSplitViewStyle balanced=BalancedNavigationSplitViewStyle prominentDetail=ProminentDetailNavigationSplitViewStyle
NavigationTransition: automatic=AutomaticNavigationTransition
TextSelectability: enabled=EnabledTextSelectability disabled=DisabledTextSelectability
ScrollTargetBehavior: paging=PagingScrollTargetBehavior viewAligned=ViewAlignedScrollTargetBehavior
Shape: rect=Rectangle capsule=Capsule circle=Circle ellipse=Ellipse containerRelative=ContainerRelativeShape
TimelineSchedule: everyMinute=EveryMinuteTimelineSchedule animation=AnimationTimelineSchedule
"""


def table(text):
    return [(line.split(": ", 1)[0], line.split(": ", 1)[1].split()) for line in text.strip().split("\n")]


# Which owner a modifier of `View` belongs to; the first that matches.
MODIFIERS = [
    ("Core", r"modifier|environment|environmentObject|transformEnvironment|preference|transformPreference|onPreferenceChange|anchorPreference|onAppear|onDisappear|onChange|onReceive|task|id|tag|_trait|equatable|"
             r"backgroundPreferenceValue|overlayPreferenceValue|onOpenURL|onContinueUserActivity|userActivity|handlesExternalEvents"),
    ("Layout", r"padding|frame|fixedSize|position|offset|aspectRatio|scaledToFit|scaledToFill|layoutPriority|zIndex|alignmentGuide|ignoresSafeArea|edgesIgnoringSafeArea|safeArea\w*|containerRelativeFrame|"
               r"coordinateSpace|onGeometryChange|grid\w*|layoutValue|arrangement\w*|splitArrangement\w*"),
    ("Navigation", r"navigation\w*|toolbar\w*|tabItem|tabView\w*|tabBar\w*|badge|sheet|fullScreenCover|popover\w*|alert|confirmationDialog|actionSheet|presentation\w*|interactiveDismissDisabled|fileImporter|fileExporter|"
                   r"photosPicker|containerBackground|statusBar\w*|persistentSystemOverlays|defersSystemGestures|matchedTransitionSource|fileMover|inspector\w*|quickLookPreview"),
    ("Lists", r"list\w*|scroll\w*|refreshable|swipeActions|searchable|searchFocused|searchPresentation\w*|searchCompletion|searchSuggestions|searchScopes|deleteDisabled|moveDisabled|formStyle|"
              r"defaultScrollAnchor|contentMargins|section\w*|headerProminence|indexViewStyle|selectionDisabled"),
    ("Controls", r"button\w*|toggleStyle|labelStyle|labelsHidden|pickerStyle|datePickerStyle|textFieldStyle|textEditorStyle|progressViewStyle|gaugeStyle|menu\w*|contextMenu|controlGroupStyle|controlSize|groupBoxStyle|"
                 r"disclosureGroupStyle|labeledContentStyle|disabled|focused|focusable|focus\w*|defaultFocus|submitLabel|submitScope|onSubmit|keyboardType|keyboardShortcut|textContentType|textInput\w*|disableAutocorrection|"
                 r"autocorrectionDisabled|autocapitalization|textSelection|tint|accentColor|horizontalRadioGroupLayout|onPasteCommand"),
    ("Motion", r"animation|transition|transaction|contentTransition|matchedGeometryEffect|geometryGroup|gesture|highPriorityGesture|simultaneousGesture|on\w*Gesture|onHover|onContinuousHover|hoverEffect\w*|"
               r"allowsHitTesting|accessibility\w*|sensoryFeedback|onDrag|onDrop|draggable|dropDestination|phaseAnimator|keyframeAnimator|symbolEffect\w*|help|speech\w*"),
    ("Draw", ""),
]


# ---- From names to declarations ----

class Node:
    def __init__(self, kind, text, index):
        self.kind, self.text, self.index, self.children = kind, text, index, []

    def get(self, kind):
        return next((c for c in self.children if c.kind == kind), None)

    def all(self, kind):
        return [c for c in self.children if c.kind == kind]

    def find(self, kind):
        if self.kind == kind:
            yield self
        for c in self.children:
            yield from c.find(kind)


class Left(Exception):
    """A name that no declaration here can stand for, and why."""


@functools.cache
def builder():
    """swift/build.py's module, its Build, and SwiftUI/build.py's module."""
    def load(path, name):
        spec = importlib.util.spec_from_file_location(name, path)
        module = sys.modules[name] = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module
    b = load(HERE / "build.py", "swift_build")
    return b, b.Build(), load(HERE / "SwiftUI" / "build.py", "swiftui_build")


def demangler():
    return builder()[1].tools / "bin" / "swift-demangle"


def trees(names):
    said = subprocess.run([demangler(), "-tree-only"], input="\n".join(names) + "\n", text=True, capture_output=True, check=True).stdout
    if "kind=" not in said:
        said = subprocess.run([demangler(), "-tree-only", *names], text=True, capture_output=True, check=True).stdout
    out, stack, now = {}, [], None
    for line in said.split("\n"):
        if line.startswith("Demangling for "):
            now = line[15:]
        elif m := re.match(r'( *)kind=(\w+)(?:, text="(.*)")?(?:, index=(\d+))?$', line):
            n, depth = Node(m[2], m[3], int(m[4]) if m[4] else None), len(m[1]) // 2
            if depth:
                stack[depth - 1].children.append(n)
            else:
                out[now] = n
            stack[depth:] = [n]
    return out


NOMINAL = ("Structure", "Enum", "Class", "Protocol", "TypeAlias")


def path(n):
    """The names of a nominal type, its module first."""
    if n.kind == "Module":
        return (n.text,)
    if n.kind == "Extension":
        return path(n.children[1])
    if n.kind in NOMINAL:
        name = n.get("Identifier")
        if not name:
            raise Left("a private type")
        return path(n.children[0]) + (name.text,)
    if n.kind.startswith("BoundGeneric"):
        return path(n.children[0].children[0])
    raise Left("in " + n.kind)


def tick(s):
    return f"`{s}`" if s in KEYWORDS else s


class Maker:
    def __init__(self, types):
        self.types, self.members, self.left, self.areas = types, {}, {}, {}

    # -- one name --
    def levels(self, owner):
        return [self.types[owner[:i]].params for i in range(1, len(owner) + 1) if owner[:i] in self.types and self.types[owner[:i]].params]

    def begin(self, owner, protocol):
        self.owner, self.protocol = owner, protocol
        levels = self.levels(owner) if owner else []
        self.names = [["Self"]] if protocol else [[n for n, _ in level] for level in levels]
        self.known = {n for level in self.names for n in level}
        self.where = {n: {c} for level in ([] if protocol else levels) for n, c in level if c}
        self.depth = len(self.names)

    def param(self, depth, i):
        if depth < self.depth:
            try:
                return self.names[depth][i]
            except IndexError:
                raise Left("a generic parameter that the type here does not have")
        for n in [x for x in "TUVWXYZ" if x not in self.known][i:]:
            return n

    def name(self, p):
        module = p[0]
        if module == "__C":
            s = p[-1]
            if s.startswith(("CG", "CT", "CF")) and s.endswith("Ref"):
                return s[:-3]
            return C_NAMES.get(s, s)
        s = ".".join(tick(x) for x in p[1:])
        if module == "SwiftUI" and p[1:] not in self.types:
            raise Left("no type " + s)
        if module in ("SwiftUI", "Swift") and p[1] in self.known | {"Label", "Content", "Body", "Value"} and (p[1] in self.known or self.owner and any((*self.owner[:i], p[1]) in self.types for i in range(1, len(self.owner) + 1))):
            return module + "." + s
        if module == "Swift" and p[1:] in self.types:
            return "Swift." + s
        return s

    def type(self, n, place=""):
        k = n.kind
        if k == "Type":
            return self.type(n.children[0], place)
        if k in ("Structure", "Enum", "Class", "TypeAlias"):
            if n.children[0].kind.startswith("BoundGeneric"):
                return self.type(n.children[0]) + "." + tick(path(n)[-1])
            return self.name(path(n))
        if k == "Protocol":
            return "any " + self.name(path(n))
        if k.startswith("BoundGeneric"):
            inner = n.children[0].children[0]
            base, args = path(inner), [self.type(a) for a in n.get("TypeList").children]
            if base == ("Swift", "Optional"):
                return args[0] + "?" if re.fullmatch(r"[\w.<>, \[\]]+|\((?:[^()]|\([^()]*\))*\)", args[0]) and not args[0].startswith("any ") else f"({args[0]})?"
            if base == ("Swift", "Array"):
                return f"[{args[0]}]"
            if inner.children[0].kind.startswith("BoundGeneric"):
                return self.type(inner.children[0]) + "." + tick(base[-1]) + (f"<{', '.join(args)}>" if self.types.get(base[1:]) is None or self.types[base[1:]].params else "")
            return self.name(base) + f"<{', '.join(args)}>"
        if k == "DependentGenericParamType":
            depth, i = n.children[0].index, n.children[1].index
            self.used |= depth >= self.depth
            return self.param(depth, i)
        if k == "DependentMemberType":
            return self.type(n.children[0]) + "." + n.get("DependentAssociatedTypeRef").get("Identifier").text
        if k == "Tuple":
            out = []
            for x in n.children:
                label = x.get("TupleElementName")
                out.append((tick(label.text) + ": " if label else "") + self.type(x.get("Type"), "element") + ("..." if x.get("VariadicMarker") else ""))
            return "(" + ", ".join(out) + ")" if out else "Void"
        if k in ("FunctionType", "NoEscapeFunctionType", "EscapingAutoClosureType", "AutoClosureType"):
            a, r = n.get("ArgumentTuple").children[0].children[0], n.get("ReturnType").children[0]
            if a.kind == "Tuple":
                s = "(" + ", ".join(self.type(x.get("Type"), "element") + ("..." if x.get("VariadicMarker") else "") for x in a.children) + ")"
            else:
                s = f"({self.type(a, 'element')})"
            extra = [c.kind for c in n.children if c.kind not in ("ArgumentTuple", "ReturnType", "ThrowsAnnotation", "AsyncAnnotation", "ConcurrentFunctionType", "GlobalActorFunctionType", "IsolatedAnyFunctionType")]
            if extra:
                raise Left("a function type with " + extra[0])
            attributes = "@isolated(any) " if n.get("IsolatedAnyFunctionType") else ""
            attributes += "@Sendable " if n.get("ConcurrentFunctionType") else ""
            attributes += "@MainActor " if n.get("GlobalActorFunctionType") else ""
            if place == "parameter" and k in ("FunctionType", "EscapingAutoClosureType"):
                attributes += "@escaping "
            if "AutoClosure" in k:
                attributes = "@autoclosure " + attributes
            s = f"{attributes}{s}{' async' if n.get('AsyncAnnotation') else ''}{' throws' if n.get('ThrowsAnnotation') else ''} -> {self.type(r)}"
            return s if place else f"({s})"
        if k == "InOut":
            return "inout " + self.type(n.children[0])
        if k in ("Owned", "Shared"):
            return ("__owned " if k == "Owned" else "__shared ") + self.type(n.children[0], place)
        if k in ("Metatype", "ExistentialMetatype"):
            return self.type(n.children[-1]) + ".Type"
        if k == "ProtocolList":
            parts = n.get("TypeList").children
            return "any " + " & ".join(self.name(path(x.children[0])) for x in parts) if parts else "Any"
        if k == "ProtocolListWithClass":
            parts = n.children[0].get("TypeList").children
            return self.type(n.children[1]) + " & " + " & ".join(self.name(path(x.children[0])) for x in parts)
        if k == "OpaqueReturnType":
            return "some"
        raise Left("a type of the kind " + k)

    def signature(self, n):
        counts, out = [c.index for c in n.all("DependentGenericParamCount")], []
        for r in n.children:
            if r.kind == "DependentGenericConformanceRequirement":
                t, p = self.type(r.children[0]), self.name(path(r.children[1].children[0]))
                self.where.setdefault(t, set()).add(p)
                out.append(f"{t}: {p}")
            elif r.kind == "DependentGenericSameTypeRequirement":
                a, b = self.type(r.children[0]), self.type(r.children[1])
                self.same[a] = b
                out.append(f"{a} == {b}")
            elif r.kind == "DependentGenericLayoutRequirement":
                out.append(f"{self.type(r.children[0])}: AnyObject")
            elif r.kind != "DependentGenericParamCount":
                raise Left("a signature with " + r.kind)
        return counts, out

    def closure_builder(self, t):
        m = re.search(r"-> ([\w.]+)$", t)
        if not m:
            return ""
        for c in self.where.get(m[1], ()):
            for one in c.replace("&", " ").split():
                if one in BUILDERS:
                    return BUILDERS[one]
                if one == "TabContent":
                    return ""  # says which value it has: @TabContentBuilder<V>
        return ""

    def add(self, symbol, tree):
        n, static, accessor = tree.children[0], False, None
        if n.kind in ("OpaqueReturnTypeDescriptor", "OpaqueTypeDescriptor"):
            return
        if n.kind == "Static":
            static, n = True, n.children[0]
        if n.kind in ("Getter", "Setter", "ModifyAccessor"):
            accessor, n = n.kind, n.children[0]
        if n.kind not in ("Function", "Allocator", "Constructor", "Variable", "Subscript"):
            return
        context = n.children[0]
        self.used, self.same = False, {}
        clause = ""
        if context.kind == "Module":
            self.begin(None, False)
        else:
            if context.kind == "Extension" and context.children[0].text != "SwiftUI":
                raise Left("an extension of another module")
            owner = path(context)
            foreign = owner[0] != "SwiftUI"
            if not foreign and owner[1:] not in self.types:
                raise Left("no type " + ".".join(owner[1:]))
            nominal = context.children[1] if context.kind == "Extension" else context
            while nominal.kind.startswith("BoundGeneric"):
                nominal = nominal.children[0].children[0]
            protocol = nominal.kind == "Protocol"
            if protocol and context.kind != "Extension":
                raise Left("a requirement: Protocols.swift")
            self.begin(owner[1:], protocol)
            if context.kind == "Extension" and (s := context.get("DependentGenericSignature")):
                clause = " where " + ", ".join(self.signature(s)[1])
        bare, generics, more = n.get("Type").children[0] if n.get("Type") else None, "", ""
        if bare is not None and bare.kind == "DependentGenericType":
            counts, req = self.signature(bare.get("DependentGenericSignature"))
            self.used = False
            depths = {x.children[0].index for x in n.get("Type").find("DependentGenericParamType")}
            count = 0
            if self.owner is None:
                count = counts[0]
            elif self.depth in depths:
                count = max(x.children[1].index + 1 for x in n.get("Type").find("DependentGenericParamType") if x.children[0].index == self.depth)
            generics = "<" + ", ".join(self.param(self.depth, i) for i in range(count)) + ">" if count else ""
            more = " where " + ", ".join(req) if req else ""
            bare = bare.get("Type").children[0]
        word = "static " if static else ""
        ident = n.get("Identifier") or n.get("InfixOperator") or n.get("PrefixOperator")
        kind = getattr(self.types.get(self.owner), "kind", None)
        if kind and n.get("InfixOperator") and ident.text == "==" or kind == "enum" and "rawValue" in [x.text for x in ([ident] if n.kind == "Variable" else n.get("LabelList").children if n.get("LabelList") else [])]:
            return  # the compiler makes it
        if n.get("PrivateDeclName"):
            raise Left("a private name")
        owner = ".".join(self.owner) if self.owner else ""
        labels = [c.text if c.kind == "Identifier" else "_" for c in n.get("LabelList").children] if n.get("LabelList") else []

        def parameters(a, function):
            each = [(x.get("Type"), x.get("VariadicMarker")) for x in a.children] if a.kind == "Tuple" else [(a, None)]
            out, taken = [], set()
            for i, (x, variadic) in enumerate(each):
                t = self.type(x, "parameter")
                label = labels[i] if i < len(labels) else "_"
                name = label if label != "_" else guess(t, self.where)
                while name in taken:
                    name += "2"
                taken.add(name)
                plain = re.sub(r"@escaping |@Sendable |@autoclosure |@MainActor |__owned ", "", t)
                default = None
                for key in ((function, label, plain), (f"{owner}.{function}" if owner else "", label, plain), (label, plain)):
                    if key in DEFAULTS:
                        default = DEFAULTS[key]
                        break
                out.append((label, name, t + ("..." if variadic else ""), plain, default, self.closure_builder(plain)))
            return out

        def written(ps):  # a parameter of a subscript has a label only if it is written twice
            return ", ".join(builder + (f"{l} {tick(p)}" if l != p or n.kind == "Subscript" else l) + f": {t}" + (f" = {d}" if d is not None else "") for l, p, t, _, d, builder in ps)

        def alone(ps):  # else a protocol like View makes it @MainActor @preconcurrency, whose names do not have @Sendable
            return "nonisolated " if owner and any(re.search("@Sendable|@isolated", p[2]) for p in ps) else ""

        key = (self.area(owner, ident.text if ident else "init"), owner, clause)
        group = self.members.setdefault(key, {})
        if n.kind == "Variable":
            t = self.type(bare)
            group = self.members.setdefault((key[0], owner, clause), {})
            group.setdefault(("var", word, ident.text, t), set()).add((accessor, symbol))
            return
        if bare is None or "FunctionType" not in bare.kind:
            raise Left(n.kind + " without a function type")
        a, r = bare.get("ArgumentTuple").children[0].children[0], bare.get("ReturnType").children[0]
        effects = (" async" if bare.get("AsyncAnnotation") else "") + (" throws" if bare.get("ThrowsAnnotation") else "")
        function = ident.text if ident else "init"
        ps = parameters(a, function)
        if any(" throws ->" in p for _, _, _, p, _, _ in ps):
            effects = effects.replace("throws", "rethrows")  # a name does not tell the two apart
        key = (key[0], owner, clause)
        group = self.members.setdefault(key, {})
        second = "@_disfavoredOverload " if ps and (re.search(r"^[TUVWXYZ]$", ps[0][3]) and "StringProtocol" in self.where.get(ps[0][3], ()) or
                                                   f"{function}({', '.join(f'{l}: {p}' for l, _, _, p, _, _ in ps)})" in SECOND or
                                                   function in SECOND) else ""
        if n.kind == "Subscript":
            group.setdefault(("subscript", second, word, generics, written(ps), self.type(r), more, tuple(ps)), set()).add((accessor, symbol))
        elif n.kind in ("Allocator", "Constructor"):
            failable = r.children[0].kind == "BoundGenericEnum" and path(r.children[0].children[0].children[0]) == ("Swift", "Optional")
            outside = tuple(owner.split(".")) not in self.types
            text = f"{second}{alone(ps)}public {'convenience ' if outside else ''}init{'?' if failable else ''}{generics}({written(ps)}){effects}{more}"
            group[("init", text)] = (symbol, f'_apxGap("{owner}.init"); self.init()' if outside else self.init_body(owner, ps))
        else:
            back = self.type(r)
            if "some" in re.split(r"\W", back):
                protocol = OPAQUE.get(owner, owner if self.protocol else "View")
                back = re.sub(r"\bsome\b", "some " + protocol, back)
            operator = bool(n.get("InfixOperator") or n.get("PrefixOperator"))
            changes = "" if static or owner not in MUTATING or not re.match(MUTATING[owner], function) else "mutating "
            text = f"{second}{alone(ps)}public {word}{changes}func {function if operator else tick(function)}{generics}({written(ps)}){effects}{'' if back == 'Void' else ' -> ' + back}{more}"
            group[("func", text)] = (symbol, self.func_body(owner, function, static, ps, back))

    def add_documented(self):
        """What the tables have and no name does: WORDS and SHORT."""
        for owner, words in table(WORDS):
            t = self.types.get(tuple(owner.split(".")))
            group = self.members.setdefault((self.area(owner, ""), owner, ""), {}) if t and t.tokened else {}
            for w in words if t and t.tokened else ():
                if not any(k[0] == "var" and k[2] == w for k in group):
                    group[("func", f"public static var {tick(w)}: {owner}")] = ("", f'{owner}(_apx: _ApxToken("{w}"))')
        for protocol, pairs in table(SHORT):
            for w, name in (p.split("=") for p in pairs):
                if (name,) in self.types and self.types[(name,)].home.parent == SURFACE:
                    group = self.members.setdefault((self.area(name, ""), protocol, f" where Self == {name}"), {})
                    if not any(k[0] == "var" and k[2] == w for k in group):
                        group[("func", f"@inlinable public static var {tick(w)}: {name}")] = ("", f"{name}()")

    # -- bodies --
    def area(self, owner, member):
        if owner == "View" or not owner:
            if not owner:
                return "Motion"
            return next(a for a, pattern in MODIFIERS if re.fullmatch(pattern or r"\w*", member))
        if owner in ("MutableCollection", "RangeReplaceableCollection"):
            return "Lists"
        t = self.types.get(tuple(owner.split(".")))
        return AREAS[t.area] if t else "Data"

    def fits(self, name, kind, p, sure):
        """What puts parameter `p` into a field of this name and type; `sure`: when the names say so as well."""
        label, inner, _, plain, _, _ = p
        inner, base = tick(inner), kind.rstrip("?")
        base = self.same.get(base, base)
        same = name in (label, inner, SYNONYMS.get(label))
        number = "BinaryFloatingPoint" in " ".join(self.where.get(re.sub(r"\W|Binding|ClosedRange|Stride", "", plain), ()))
        if plain.rstrip("?") == base and (kind.endswith("?") or not plain.endswith("?")):
            return inner if same or not sure and (label == "_" or "Binding" in kind) else None
        if re.fullmatch(r"\(\) -> " + re.escape(base), plain):
            return f"{inner}()" if same or not sure else None
        if plain == f"({base})?" and same and base == "() -> Void":
            return f"{inner} ?? {{}}"
        if base == "Text" and label == "_" and name in ("label", "title", "text") and (plain == "LocalizedStringKey" or "StringProtocol" in self.where.get(plain, ())):
            return f"Text({inner})"
        if base == "Image" and label in ("systemImage", "image") and plain == "String":
            return f"Image({'systemName: ' if label == 'systemImage' else ''}{inner})"
        if not number or not same:
            return None
        g = re.sub(r"\W|Binding|ClosedRange|Stride", "", plain)
        return {("Double", g): f"Double({inner})", ("Double", f"{g}.Stride"): f"Double({inner})", ("ClosedRange<Double>", f"ClosedRange<{g}>"): f"Double({inner}.lowerBound)...Double({inner}.upperBound)",
                ("Binding<Double>", f"Binding<{g}>"): f"Binding(get: {{ Double({inner}.wrappedValue) }}, set: {{ {inner}.wrappedValue = {g}($0) }})"}.get((base, plain))

    def init_body(self, owner, ps):
        """Keeps what it is given in the fields of the type, where it is clear which is which."""
        t = self.types.get(tuple(owner.split(".")))
        stop = f'_apxStop("{owner}.init")'
        if not t or t.kind != "struct" or t.home.parent != SURFACE:  # another's type is another's to fill
            return stop
        if t.tokened:
            return f'self.init(_apx: _ApxToken("{owner}", {", ".join(tick(p[1]) for p in ps)}))' if ps else f'self.init(_apx: _ApxToken("automatic"))'
        free, given = list(ps), {}
        fields = [(name, kind, default) for name, kind, default in t.fields]
        for sure in (True, False):
            for name, kind, _ in fields:
                for p in free if name not in given else ():
                    if found := self.fits(name, self.same.get(kind, kind), p, sure):
                        given[name] = found
                        free.remove(p)
                        break
        ranges = {"ClosedRange<Date>": ("lowerBound", "upperBound"), "PartialRangeFrom<Date>": ("lowerBound", None), "PartialRangeThrough<Date>": (None, "upperBound")}
        for p in [p for p in free if p[3] in ranges and {"from", "to"} <= {f[0] for f in fields}]:
            given.update({f: f"{tick(p[1])}.{bound}" for f, bound in zip(("from", "to"), ranges[p[3]]) if bound})
            free.remove(p)
        out = []
        for name, kind, default in fields:
            found = given.get(name)
            if found is None and default is None:
                found = "EmptyView()" if self.same.get(kind, kind).rstrip("?") == "EmptyView" else "nil" if kind.endswith("?") else USUAL.get(name)
                if found is None:
                    return stop
            if found is not None:
                out.append(f"self.{name} = {found}")
        lost = [p[1] for p in free]
        if lost:
            out.append(f'_apxGap("{owner}.init({", ".join(lost)}:)")')
        return "; ".join(out) if out or not t.fields else stop

    def func_body(self, owner, function, static, ps, back):
        what = f"{owner + '.' if owner else ''}{function}"
        t = self.types.get(tuple(owner.split("."))) if owner else None
        given = "".join(f", {tick(p[1])}" for p in ps)
        if back == owner and t and t.tokened:
            return f'{owner}(_apx: _ApxToken("{function}"{given if static else ", self" + given}))'
        gap = f'_apxGap("{what}")'
        if back == "Void":
            return gap
        if back == "ModifiedContent<Self, AccessibilityAttachmentModifier>":
            return f"{gap}; return ModifiedContent(content: self, modifier: AccessibilityAttachmentModifier())"
        if not static and (back.startswith("some ") or back == owner or back == "Self" or back.startswith(owner + "<")):
            return f"{gap}; return self"
        if back.endswith("?"):
            return f"{gap}; return nil"
        if back.startswith("["):
            return f"{gap}; return []"
        if ps and (ps[0][3] == back or back.startswith("some ") and back[5:] in self.where.get(ps[0][3], ())):
            return f"{gap}; return {ps[0][1]}"
        if function in ("withAnimation", "withTransaction"):
            return f"{gap}; return try {ps[1 if len(ps) < 3 else 2][1]}()"
        return f'_apxStop("{what}")'

    def var_body(self, owner, name, static, t, accessors):
        what = f"{owner + '.' if owner else ''}{name}"
        o = self.types.get(tuple(owner.split("."))) if owner else None
        setter = any(a in ("Setter", "ModifyAccessor") for a, _ in accessors)
        if owner == "EnvironmentValues":
            return None
        if static and o and t == owner and (o.tokened or owner == "AccessibilityTraits"):
            return f'{owner}(_apx: _ApxToken("{name}"))'
        zero = ("nil" if t.endswith("?") else {"Bool": "false", "CGFloat": "0", "Double": "0", "Int": "0"}.get(t) or (f"{t}()" if (tuple(t.split("."))) in self.types and static and not self.types[tuple(t.split("."))].fields else None))
        get = f'_apxGap("{what}"); return {zero}' if zero else f'_apxStop("{what}")'
        if setter:
            return f'get {{ {get} }} {"nonmutating " if owner in KEEPS and owner not in ("UIHostingController", "ImageRenderer") else ""}set {{ _apxGap("{what} =") }}'
        return get


def guess(t, where):
    plain = re.sub(r"@\w+ |__owned ", "", t)
    if "->" in plain:
        return "content" if re.fullmatch(r"\(\) -> [TUVWXYZ]", plain) else "action"
    if plain == "LocalizedStringKey" or "StringProtocol" in where.get(plain, ()):
        return "title"
    base = re.sub(r"\W.*", "", plain.rstrip("?").split(".")[-1].split("<")[0])
    if len(base) < 2:
        return "value"
    base = base[0].lower() + base[1:]
    return {"bool": "isOn", "int": "count", "double": "value", "cGFloat": "length", "string": "name", "set": "edges", "uIKeyboardType": "type", "cGRect": "rect", "cGPoint": "point"}.get(base, base)


HEADER = """// Generated by ../../surface.py from the names that apps import: the declarations of {area}/ that nothing implements yet. Each says so when it
// runs, once, as a gap. What is implemented moves out of here into {area}/, and nobody leaves a copy (`surface.py prune`).
"""
IMPORTS = "Combine CoreData CoreGraphics CoreTransferable DeveloperToolsSupport Foundation Observation Symbols UIKit UniformTypeIdentifiers os".split()


def write():
    types = source_types()
    maker = Maker(types)
    missing = {line.split()[0] for line in MISSING.read_text().split("\n") if line and not line.startswith("#")}
    symbols = [s for s in NAMES.read_text().split() if s not in missing]  # their types are not here
    parsed = trees(symbols)
    for s in symbols:
        try:
            maker.add(s, parsed[s])
        except Left as e:
            maker.left[s] = str(e)
    maker.add_documented()
    lines = {}
    for (area, owner, clause), group in maker.members.items():
        out = lines.setdefault(area, [])
        body = []
        for key, value in group.items():
            if key[0] in ("init", "func"):
                body.append(f"{key[1]} {{ {value[1]} }}")
            elif key[0] == "var":
                _, word, name, t = key
                if "some" in t.split():
                    maker.left.update({s: "an opaque variable" for _, s in value})
                    continue
                if owner == "EnvironmentValues":
                    d = "nil" if t.endswith("?") else ENVIRONMENT.get(name)
                    if d is None:
                        maker.left.update({s: "an environment value whose default is not known" for _, s in value})
                        continue
                    writable = any(a == "Setter" for a, _ in value)
                    out.append(f"private enum _ApxKey_{name}: EnvironmentKey {{ static var defaultValue: {t} {{ {d} }} }}")
                    body.append(f"public {'' if writable else 'internal(set) '}var {tick(name)}: {t} {{ get {{ self[_ApxKey_{name}.self] }} set {{ self[_ApxKey_{name}.self] = newValue }} }}")
                else:
                    body.append(f"public {word}var {tick(name)}: {t} {{ {maker.var_body(owner, name, bool(word), t, value)} }}")
            else:
                _, second, word, generics, args, t, more, ps = key
                setter = any(a == "Setter" for a, _ in value)
                what = f'{owner}[{", ".join(p[0] if p[0] != "_" else p[3] for p in ps)}]'
                get = f'_apxGap("{what}"); return nil' if t.endswith("?") else f'_apxStop("{what}")'
                body.append(f"{second}public {word}subscript{generics}({args}) -> {t}{more} {{ " + (f'get {{ {get} }} set {{ _apxGap("{what} =") }} }}' if setter else get + " }"))
        if not body:
            continue
        if owner:
            out += [f"extension {owner}{clause} {{", *("    " + b for b in body), "}"]
        else:
            out += body
    for area in AREAS.values():
        if lines.get(area):
            imports = [f"import {m}" for m in IMPORTS]
            (SURFACE / f"{area}.swift").write_text("\n".join([HEADER.format(area=area), *imports, "", *lines[area]]) + "\n")
    return maker


def names(demand):
    """swiftui-names.txt: the list, without the names of the apps it is from."""
    rows = [line.split("\t") for line in Path(demand).read_text().split("\n")[1:] if line]
    NAMES.write_text("\n".join(sorted({*NAMES.read_text().split(), *(r[3] for r in rows)})) + "\n")


# ---- With the compiler ----

ERROR = re.compile(r"^(/.*?):(\d+):(\d+): (error|note): (.*)$", re.M)


def complaints(extra=(), client=False, bodies=True):
    """What the compiler says of all of SwiftUI/: [(file, line, column, message, notes)]. With their bodies, some that use what is there
    twice make it give up before it has said the rest."""
    extra = [*extra, *([] if bodies else ["-experimental-skip-all-function-bodies"])]
    b, build, ours = builder()
    files = [*swift_files(), *sorted(SURFACE.glob("*.swift"))]
    said = subprocess.run([str(c) for c in [*ours.command(build, b, client), "-diagnostic-style", "llvm", "-typecheck", *extra, *files]], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout
    out = []
    for m in ERROR.finditer(said):
        at = (Path(m[1]), int(m[2]), int(m[3]))
        if m[4] == "error":
            out.append((*at, m[5], []))
        elif out:
            out[-1][4].append((*at, m[5]))
    if not out and "error:" in said:
        sys.exit("surface.py: " + said[:4000])
    return out


def unit_at(text, offset):
    """The innermost declaration there that can go by itself, and the one it is in."""
    code = blank(text)
    a, b, chain = 0, len(text), []
    while True:
        u = next((u for u in units(text, code, a, b) if u.first <= offset < u.end), None)
        if not u:
            return chain
        chain.append(u)
        if not u.body or not kind_name(u)[0] or not u.body[0] <= offset < u.body[1]:
            return chain
        a, b = u.body


AGAIN = re.compile(r"invalid redeclaration of|redundant conformance of|conflicts with previous")
CANDIDATE = re.compile(r"found this candidate|candidate exactly matches")


def declared(files):
    """The paths of all types and typealiases in these files."""
    out = set()

    def walk(text, code, a, b, where):
        for u in units(text, code, a, b):
            kind, name = kind_name(u)
            if kind:
                here = where + tuple(name.split("."))
                if kind != "extension":
                    out.add(here)
                if u.body:
                    walk(text, code, *u.body, here)
    for p in files:
        text = p.read_text()
        walk(text, blank(text), 0, len(text), ())
    return out


def properties(text, code=None):
    """[(type, the constraints it is under, static?, name), unit] of the properties in a file. The compiler gives up on code that uses one that
    is there twice, so these go before it is asked."""
    code, out = code or blank(text), []

    def walk(a, b, where, under):
        for u in units(text, code, a, b):
            kind, name = kind_name(u)
            if kind and u.body:
                rule = m[1] if kind == "extension" and (m := re.search(r"\bwhere (.*)", u.head)) else ""
                walk(*u.body, where + tuple(name.split(".")), under + re.sub(r"\s|\bSwiftUI\.", "", rule))
            elif not kind and (m := re.search(r"\b(?:var|let) `?(\w+)`?", re.split(r"[({=]", re.sub(r"(?:@\w+|\bset|\w+)\((?:set|unsafe|\w+)\)", " ", u.head))[0])):
                out.append(((where, under, bool(re.search(r"\bstatic\b", u.head)), m[1]), u))
    walk(0, len(text), (), "")
    return out


def prune(extra=(), say=print):
    """Takes out what is declared elsewhere: types by their name, the rest by what the compiler finds declared twice. A public type inside one
    that goes stays, in an extension, when nobody declares it."""
    there, gone = declared(swift_files()), 0
    for p in sorted(SURFACE.glob("*.swift")):
        text = p.read_text()
        code = blank(text)
        spans, more = [], []
        for u in units(text, code, 0, len(text)):
            kind, name = kind_name(u)
            if kind in (None, "extension") or (name,) not in there:
                continue
            spans.append((u.start, u.end))
            inner = [v for v in units(text, code, *u.body) if u.body and kind != "protocol" and kind_name(v)[0] in ("struct", "enum", "class") and re.search(r"\bpublic\b", v.head)
                     and (name, kind_name(v)[1]) not in there] if u.body else []
            if inner:
                more.append(f"extension {name} {{\n" + "".join(f"    {v.text.strip()}\n" for v in inner) + "}\n")
        text = without(text, spans)
        p.write_text(text + ("\n// MARK: Inside types that are elsewhere\n\n" + "".join(more) if more else ""))
        gone += len(spans)
    say(f"{gone} types that are declared elsewhere")
    there, gone = {key for p in swift_files() for key, _ in properties(p.read_text())}, 0
    for p in sorted(SURFACE.glob("*.swift")):
        text = p.read_text()
        spans = [(u.start, u.end) for key, u in properties(text) if key[0] and key in there]
        p.write_text(tidy(without(text, spans)))
        gone += len(spans)
    say(f"{gone} properties that are declared elsewhere")
    whole = False
    for _ in range(30):
        cut = collections.defaultdict(set)
        for f, line, column, message, notes in [*complaints(extra, bodies=False), *(complaints(extra) if whole else [])]:
            if AGAIN.search(message):
                all_of_them = [(f, line, column, message), *notes]
            else:
                all_of_them = [n for n in notes if CANDIDATE.search(n[3])]
                if all(n[0].parent == SURFACE for n in all_of_them):
                    continue
            here = [at for at in all_of_them if at[0].parent == SURFACE]
            if here:  # rather one that was generated than one by hand
                at = min(here, key=lambda at: at[0].name in BY_HAND)
                cut[at[0]].add(at[1:3])
        if not cut:
            if whole:
                break
            whole = True  # now with them
            continue
        n = 0
        for p, places in cut.items():
            text = p.read_text()
            begins = [0] + [m.end() for m in re.finditer("\n", text)]
            spans = set()
            for line, column in places:
                chain = unit_at(text, begins[line - 1] + column - 1)
                if chain:
                    spans.add((chain[-1].start, chain[-1].end))
            p.write_text(tidy(without(text, spans)))
            n += len(spans)
        say(f"{n} declarations that are there twice")


def without(text, spans):
    """The text less these declarations, each with its line if that has nothing else."""
    spans = sorted(spans)
    for i in range(len(spans) - 1, -1, -1):
        a, b = spans[i]
        if any(x <= a and b <= y for j, (x, y) in enumerate(spans) if j != i and (x, y) != (a, b)):
            continue  # inside one that goes as a whole
        line, after = text.rfind("\n", 0, a) + 1, text.find("\n", b)
        after = len(text) if after < 0 else after
        if not text[line:a].strip() and (not text[b:after].strip() or text[b:after].strip().startswith("//")):
            a, b = line, after + 1
        text = text[:a] + text[b:]
    return text


def tidy(text):
    """Without extensions that have nothing in them any more."""
    text = re.sub(r"^extension [^{}:]*\{\s*\}\n", "", text, flags=re.M)
    text = re.sub(r"^#if [^\n]*\n(?:extension [^{}:]*\{\s*\}\n)?#endif\n", "", text, flags=re.M)
    for m in re.findall(r"^private enum (_ApxKey_\w+):", text, re.M):  # of an environment value that is elsewhere now
        if text.count(m) == 1:
            text = re.sub(rf"^private enum {m}:.*\n", "", text, flags=re.M)
    return re.sub(r"\n{3,}", "\n\n", text)


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "names" and len(sys.argv) == 3:
        names(sys.argv[2])
    elif command == "write":
        maker = write()
        prune()
        for reason, n in collections.Counter(maker.left.values()).most_common():
            print(f"left out, {reason}: {n}")
    elif command == "prune":
        prune()
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
