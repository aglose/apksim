import http.server
import json
import tempfile
import threading

from apptest import App

state = tempfile.TemporaryDirectory(prefix="checkradios-")  # peers are found by the runners of one state folder
ARGS = ["--state", state.name]
SECONDS = 120
GAPS = {
    "CoreBluetooth: an app is not launched again for its devices, so it gets no willRestoreState",
    "SFContentBlockerManager: Safari has no extensions here", "SSReadingList: Safari has no reading list here",
    'web pages (the plugin "web" is not there: PLUGINS.md)',
}



class Pages(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200 if self.path == "/page" else 404)
        self.send_header("Content-Length", "4")
        self.end_headers()
        self.wfile.write(b"text")

    def log_message(self, *args):
        pass


def talk(app):
    """What waits for the app's log lines, for one app."""
    seen = 0

    def said(*texts):
        """Waits until the app has logged these, in this order, after what was waited for before."""
        nonlocal seen
        for text in texts:
            def there():
                return next((i for i in range(seen, len(app.log)) if app.log[i].endswith("* " + text)), None)
            app.wait_for(f"the log line {text!r}, after {app.log[seen - 1:]}", lambda: there() is not None)
            seen = there() + 1

    def go(what, *texts):
        app.cmd("open check://" + what)
        said(*texts)

    def told(command, *texts):
        answer = app.cmd(command)
        app.expect(not answer.startswith("error"), f"{command}: {answer}")
        said(*texts)

    return app, go, told, said


def check(app):
    app, go, told, said = talk(app)
    said("uuid 180D 1 1 1 16", "ready")
    bluetooth(app, go, told, said)
    gamepad(app, go, told, said)
    watch(app, go, told, said)
    nfc(app, go, told, said)
    absent(app, go, told, said)
    nearby(app, go, told, said)


def bluetooth(app, go, told, said):
    ATT = "CBATTErrorDomain"
    told("bluetooth off")
    go("central", "central state=0 auth=0")
    app.wait_text("Reads a thermometer")
    app.tap_text("Allow")
    said("central is 4 auth=3 near=0")
    told("bluetooth on", "central is 5 auth=3 near=0")
    thermometer = {"name": "Thermometer", "rssi": -40, "manufacturer": "4C00", "services": [
        {"uuid": "1809", "includes": ["180F"], "characteristics": [
            {"uuid": "2A1C", "properties": ["read", "notify"], "value": "text:21", "descriptors": [{"uuid": "2901", "value": "text:Warmth"}]},
            {"uuid": "FFE1", "properties": ["write"], "replies": {"6F6E": {"2A1C": "text:22"}}}]},
        {"uuid": "180F", "primary": False, "characteristics": [{"uuid": "2A19", "value": "5F"}]}]}
    told("bluetooth add " + json.dumps(thermometer))
    app.expect(app.raw("bluetooth add {\"name\":\"X\",\"services\":[{\"uuid\":\"zz\"}]}").startswith("error: uuid"), "a wrong UUID is told")
    go("scan/180D", "scanning 1")
    go("scan/1809", "scanning 1", "found Thermometer -40 1809 connectable=1 made={length = 2, bytes = 0x4c00}")
    go("stop", "scanning 0")
    go("connect", "connected to Thermometer 2", "1809 includes 180F", "1809 has 2A1C:12 FFE1:8")
    app.expect("Thermometer\" rssi -40 connected" in app.cmd("bluetooth status"), app.cmd("bluetooth status"))
    go("connected/1809", "connected 1 known 1")
    go("read/2A1C", "value 2A1C 21 ")
    go("read/FFE1", f"value FFE1 {ATT} 2 ")
    go("descriptors/2A1C", "descriptor 2901 Warmth", "descriptor 2902 0")
    go("notify/2A1C", "notify 2A1C 1 ok")
    go("notify/FFE1", f"notify FFE1 0 {ATT} 6")
    told("bluetooth value Thermometer 2A1C text:23", "value 2A1C 23 notifying")
    go("write/FFE1", "wrote FFE1 ok", "value 2A1C 22 notifying")
    app.expect(app.cmd("bluetooth value Thermometer FFE1") == "6F6E", "what was written is there")
    go("write/2A1C", f"wrote 2A1C {ATT} 3")
    told("bluetooth fail Thermometer 2A1C 5")
    go("read/2A1C", f"value 2A1C {ATT} 5 notifying")
    for wrong in ("rssi Thermometer near", "rssi Thermometer 1000", "fail Thermometer 2A1C yes", "fail Thermometer 2A1C 5x"):
        app.expect(app.raw("bluetooth " + wrong).startswith("error"), wrong)
    told("bluetooth rssi Thermometer -70")
    go("rssi", "rssi -70")
    go("sound", "supports 0", "sounding 1")  # the radio cannot, and says so
    told("bluetooth drop Thermometer", "disconnected CBErrorDomain 7 again=0 services=0")
    app.cmd("open check://read/2A1C")  # of the old connection: ignored
    go("connect/again", "connected to Thermometer 2", "1809 has 2A1C:12 FFE1:8")
    told("bluetooth remove Thermometer", "disconnected CBErrorDomain 7 again=1 services=0")
    told("bluetooth add " + json.dumps(thermometer), "connected to Thermometer 2", "1809 has 2A1C:12 FFE1:8")
    go("cancel", "disconnected ok again=0 services=0")
    told("bluetooth add " + json.dumps({"name": "Lock", "refuses": True}))
    told("bluetooth remove Thermometer")
    go("scan/+", "scanning 1", "found Lock -50 (null) connectable=1 made=(null)", "found Lock -50 (null) connectable=1 made=(null)")
    go("connect", "no connection CBErrorDomain 10")
    # The other role.
    go("shop", "shop is 5", "added FFE0 ok", "advertising 1 ok")
    app.expect(app.cmd("bluetooth central") == "advertising \"Shop\" FFE0; service FFE0: FFE1 FFE2", app.cmd("bluetooth central"))
    told("bluetooth central subscribe FFE1", "subscribed FFE1")
    told("bluetooth central read FFE1")
    told("bluetooth central read FFE2")
    told("bluetooth central write FFE1 text:late", "asked to write late")
    go("news/closed", "sent 1 to 1")
    got = app.cmd("bluetooth central received")
    app.expect(sorted(got.split("; ")) == ["notify FFE1 636C6F736564", "read FFE1 392D3137", "read FFE2 73686F70", "write FFE1 error 8"], got)
    told("bluetooth off", "shop is 4")
    app.wait_for("the central's word, on its own queue", lambda: sum("* central is 4 " in line for line in app.log) == 2)
    go("scan/180D", "scanning 0")


def gamepad(app, go, told, said):
    go("pads", "no pad")
    go("made", "made 1 1 X=1 down=1 vendor=(null) motion=1")
    told("gamepad connect dualsense", "connected DualSense Wireless Controller", "current DualSense Wireless Controller")
    told("gamepad battery 0.5 charging")
    go("pads", "pad DualSense extended=1 micro=0 elements=19 battery=0.5 2 motion=1")
    go("play", "weapon 2 3")
    app.expect("player 2 current light 1,0,0" in app.cmd("gamepad list"), app.cmd("gamepad list"))
    told("gamepad press a", "A 1 1", "changed Button A", "A 0 0", "changed Button A")
    told("gamepad set r2 0.25", "trigger 0.25 1", "changed Right Trigger")
    told("gamepad set LeftThumbstick -0.5 1", "stick -0.5 1 left=0.5 up=1", "changed Left Thumbstick")
    told("gamepad set dpad 1 0", "right 1 in Direction Pad", "changed Direction Pad")
    told('gamepad motion {"attitude": [0.5, 0, 0, 1], "userAcceleration": [0, 3, 0]}', "motion 0.5 2")
    for wrong in ("set r2 much", "set leftstick 0 1x", "battery half full", "use one", "press nothing"):
        app.expect(app.raw("gamepad " + wrong).startswith("error"), wrong)
    go("snapshot", "snapshot 1 live=0 stick=-0.5 B=1 left=1")
    go("modern", "modern 14 5")
    told("gamepad press b", "B 1", "element Button B", "B 0", "element Button B")
    told("gamepad set leftstick 0 0", "axes {0, 0}", "element Left Thumbstick")
    go("states", "state Button B B=1", "state Button B B=0", "state Left Thumbstick B=0")
    told("gamepad connect micro Remote Two", "connected Remote Two", "current Remote Two")
    app.expect(app.raw("gamepad press y").startswith("error"), "a remote has no Y")
    told("gamepad disconnect 2", "gone Remote Two")
    told("gamepad disconnect", "gone DualSense Wireless Controller")
    told("gamepad keyboard connect", "typing on Keyboard")
    told("gamepad mouse connect", "pointing with Mouse")
    go("keys", "space is 44")
    told("gamepad keyboard press Spacebar", "key 44 1 any=1", "key 44 0 any=0")
    told("gamepad keyboard press W", "key 26 1 any=1", "key 26 0 any=0")
    told("gamepad mouse move 3 -4", "moved 3 -4")
    told("gamepad mouse press left", "click 1", "click 0")
    go("virtual", "connected Virtual Controller", "virtual ok")
    app.wait_for("the button", lambda: "Button A" in app.raw("nodes"))
    app.tap_text("Button A")
    said("on screen 1", "on screen 0")
    go("virtual", "gone Virtual Controller")


def watch(app, go, told, said):
    WC = "WCErrorDomain"
    go("watch", f"watch early 1 {WC} 3", "watch 2 ok paired=0 installed=0 reachable=0")
    go("tell/time", f"not told {WC} 4")
    told("watch install", "watch changed paired=1 installed=1 face=0")
    told("watch complication on", "watch changed paired=1 installed=1 face=1")
    go("tell/time", f"not told {WC} 6")
    told("watch reach", "watch reachable=1")
    app.expect(not any("watch changed" in line for line in app.log[-2:]), "only what changed is told")
    go("tell", f"not told {WC} 9")
    go("tell/time")
    app.wait_for("the message", lambda: "message?1" in app.cmd("watch received"))
    app.expect(app.raw("watch reply 1 text:noon").startswith("error"), "a dictionary is answered with one")
    told('watch reply 1 {"a": "noon"}', "answer noon")
    go("telldata/hi")
    app.wait_for("the data", lambda: "data?1 6869" in app.cmd("watch received"))
    app.expect(app.raw('watch reply 1 {"a": 1}').startswith("error"), "data is answered with data")
    told("watch reply 1 text:noon", "data answer noon")
    go("tell/date")
    app.wait_for("the message", lambda: 'message?1 {"q":"date"}' in app.cmd("watch received"))
    told("watch fail 1", f"not told {WC} 10")
    go("info", "context 1 ok", "info sent ok left=0", "file sent ok 1")
    app.expect(app.cmd("watch received") == 'context {"page":3}; userinfo {"d":"6162"}; file note.txt 5 bytes {"k":1}', "what the watch got")
    told('watch message {"hello": "you"}', "watch says you")
    told('watch context {"page": 4}', "watch context 4 1")
    told("watch file a/b.txt some text", "watch file b.txt some text")
    told('watch ask {"n": 21}')
    app.wait_for("the reply", lambda: app.cmd("watch received") == 'reply {"twice":42}')
    told("watch switch", "watch inactive", "watch off", "watch 2 ok paired=1 installed=1 reachable=1")
    told("watch unpair", "watch changed paired=0 installed=0 face=0", "watch reachable=0")
    told("watch reach", "watch changed paired=1 installed=1 face=0", "watch reachable=1")


def nfc(app, go, told, said):
    NFC = "NFCErrorDomain"
    told("nfc off")
    go("nfc", "no reader")
    told("nfc on")
    go("nfc", "scanning")
    app.wait_text("Hold it near the poster")
    app.tap_text("Cancel")
    said(f"scan over {NFC} 4")
    app.no_text("Hold it near the poster")
    go("nfc", "scanning")
    told('nfc tag {"ndef": [{"uri": "https://www.example.com/a"}, {"text": "hi", "language": "fr"}]}',
         "record 1 https://www.example.com/a", "record 1 hi fr", f"scan over {NFC} 0")
    go("nfc/write", f"unconnected {NFC} 11", "status 2 888", "written ok 14", f"locked {NFC} 5", f"scan over {NFC} 4")
    app.expect(app.cmd("nfc read") == "text Grüße", app.cmd("nfc read"))
    told('nfc tag {"type": "iso15693", "id": "E004010203040506", "blocks": ["text:ABCD", "text:EFGH"]}')
    go("cards", "tag 0 ok available=1", "blocks ABCD EFGH maker=4", "block written ok", f"block 9 {NFC} 12", f"cards over {NFC} 4")
    app.expect(app.cmd("nfc read") == "blocks text:ABCD 5758595A", app.cmd("nfc read"))
    told('nfc tag {"family": "desfire", "answers": {"9060000000": "76 31 91 00"}}')
    go("cards", "tag 3 ok available=1", "answer v1 9100 family=3 le=256")
    told("nfc remove")


def absent(app, go, told, said):
    go("record", "recorder 0 0", "start 1", "stop 0 1")
    app.wait_text("No app on this phone can broadcast.")
    app.tap_text("Cancel")
    said("broadcast RPRecordingErrorDomain 35")
    go("picker")
    app.wait_for("the button", lambda: "Screen Broadcast" in app.raw("nodes"))
    app.tap_text("Screen Broadcast")
    app.wait_text("OK")
    app.tap_text("OK")
    go("mail", "mail 0 0")
    go("accessory", "accessories 0")
    app.wait_text("Select an Accessory")
    app.tap_text("Cancel")
    said("accessory EABluetoothAccessoryPickerErrorDomain 2")
    go("apple", "token (null) 1", "device 0 DCErrorDomain 0")
    go("share")
    app.wait_text("Say something")
    app.wait_text("Album: Cats")
    app.tap_text("Album: Cats")
    app.wait_text("Album: Dogs")
    app.tap_text("Say something")
    app.cmd("type hello")
    app.wait_text("5")
    app.no_text("Say something")
    app.tap_text("Post")
    said("post hello")
    go("social", "social 0 https://example.com/a?q=a%20b", "form q=a%2Bb", "parts 1")
    app.wait_text("There is no account for this service.")
    app.tap_text("Cancel")
    said("composed 1")
    go("safari", "list 1 0 SSReadingListErrorDomain", "session 0")  # there is no web engine
    go("right", "can ok", "saved ok", "locked (null) 1")
    go("open", "domain 1 1", "right is 0")
    told("biometrics match", "right is 1", "authorized ok", "secret 1234", "signature ok", "closed 2")
    go("forget", "forgotten 1")


def nearby(app, go, told, said):
    MC = "MCErrorDomain"
    go("party/Ann", "peer Ann 1 0", "threw 6")
    go("browse/unlisted", "no search NSNetServicesErrorDomain -65555")
    go("browse")
    app.wait_text("Finds the other players")
    app.tap_text("Allow")
    ben = App(app.ipa, "ben", [*ARGS, "--permissions", "allow"])
    cat = App(app.ipa, "cat", [*ARGS, "--permissions", "allow"])
    try:
        ben, ben_go, ben_told, ben_said = talk(ben)
        cat, cat_go, cat_told, cat_said = talk(cat)
        ben_go("party/Ben", "peer Ben 1 0")
        ben_go("advertise/tea")
        said("found Ben tea")
        ben_go("advertise/milk")
        said("lost Ben", "found Ben milk")
        go("alone", f"alone {MC} 1")
        go("invite/Ben/no")
        ben_said("Ann invites with no")
        said("Ben is 0")
        go("invite/Ben/wait")
        ben_said("Ann invites with wait")
        said("Ben is 0")
        ben_go("accept", "Ann is 0")
        go("eager")
        go("invite/Ben/hello", "Ben is 1", "Ben is 2 of 1")
        ben_said("Ann invites with hello", "Ann is 1", "Ann is 2 of 1", "Ann streams early", "stream has now", "stream ends")
        go("say/hi", "said 1 ok")
        go("say/much", "said 1 ok")
        ben_said("Ann says hi", "Ann says 3000000")
        go("stream/tralala", "wrote 7")
        ben_said("Ann streams tune", "stream has tralala")
        go("endstream")
        ben_said("stream ends")
        go("file/big.bin", "file ok 1")
        ben_said("gets big.bin of 5000000", "got ok big.bin 5000000")
        go("file/unwanted")
        ben_said("gets unwanted of 5000000", f"got {MC} 5 (null) 0")
        said_file = f"file {MC} 5 "
        app.wait_for("the refusal", lambda: any(said_file in line for line in app.log))
        go("file/ftp", f"file {MC} 3 0")
        go("file/none", "file NSCocoaErrorDomain 260 0")
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Pages) as pages:
            threading.Thread(target=pages.serve_forever, daemon=True).start()
            go(f"web/{pages.server_port}/page", "web ok")
            ben_said("gets page of 4", "got ok page 4")
            go(f"web/{pages.server_port}/none", "web NSURLErrorDomain -1011")
            pages.shutdown()
        # A third one, asked by the framework's own views, gets to know both.
        cat_go("party/Cat", "peer Cat 1 0")
        cat_go("assist")
        said("found Cat (null)")
        ben_go("pick")
        ben.wait_text("Cat")
        ben.tap_text("Cat")
        cat.wait_text("“Ben” Wants to Connect")
        cat.tap_text("Accept")
        ben_said("Cat is 1", "Cat is 2 of 2")
        ben.wait_text("Connected")
        said("Cat is 1", "Cat is 2 of 2")
        ben.tap_text("Done")
        ben_said("picked 2")
        cat.wait_for("both", lambda: sum(" is 2 of " in line for line in cat.log) == 2)
        cat_go("say/hello", "said 1 ok")
        said("Cat says hello")
        ben_said("Cat says hello")
        ben_go("stream/la", "wrote 2")
        ben_go("leave", "Ann is 0", "Cat is 0")
        said("Ben is 0")
        cat.cmd("quit")
        said("lost Cat")
        app.wait_for("Cat to be gone", lambda: any("Cat is 0" in line for line in app.log))
    finally:
        ben.close()
        cat.close()
    go("room")
    app.wait_for("the two", lambda: all(any(f"* {name} is 2 of 1" in line for line in app.log) for name in ("Left", "Right")))
