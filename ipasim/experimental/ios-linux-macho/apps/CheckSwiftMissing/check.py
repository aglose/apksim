"""An app in Swift that is linked with a framework which the runner lacks: it starts, names what it lacks, and ends by name when it uses it."""
from apptest import App

EXITS = 0
GAPS = [
    "class _TtC6Needed7Station",
    "class SceneOfTomorrow",
    "Needed in Swift, for CheckSwiftMissing: async function pointer to Needed.Center.fetch() async throws -> Swift.Int; "
    "Needed.Reading; Needed.Station; Needed.Station.report() -> Swift.String",
]


def check(app):
    text = "\n".join(app.log)
    app.expect("started 3" in text and "DONE" in text, text)
    app.expect("shines" not in text and "class nil" in text and "classes nil nil" in text and "greeting mine true" in text, text)
    app.expect("in a type Array<Optional<SceneOfTomorrow>>" in text, text)
    app.expect("Later" not in text, "a weakly linked framework is nothing to report:\n" + text)
    for use, status, wants in [
        ("nothing", 0, ["gap: function Needed.makeNothing(", "went on", "DONE"]),
        ("number", 134, ["the app called the function Needed.makeNumber() -> Swift.Int, which the Linux runner does not have"]),
        ("static", 134, ["the app called the function type metadata accessor for Needed.Center"]),
        ("type", 134, ["Needed.Reading"]),
        ("name", 134, ["the app used Needed.Reading, which the Linux runner does not have"]),
        ("value", 134, ["Needed.Reading"]),
        ("class", 134, ["class with missing weak-linked ancestor", "CheckSwiftMissing10OwnStation"]),
        ("protocol", 0, ["protocol false"]),
        ("async", 134, ["Needed.Center"]),
    ]:
        other = App(app.ipa, app.name, env={"USE": use}, exits=True)
        try:
            other.wait_exit(status, 60)
            said = "\n".join(s for s in other.log if "in Swift, for" not in s and "refers to functions" not in s)
            for w in wants:
                app.expect(w in said, f"{use}: nothing says {w!r}:\n{other.tail()}")
        finally:
            other.close()
