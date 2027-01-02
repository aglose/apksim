# Error numbers are those of sdk/include/CallKit: 0 unknown, 1 unentitled, and so on in their order.
import pathlib

IN, REQ, DIR = "CXErrorDomainIncomingCall", "CXErrorDomainRequestTransaction", "CXErrorDomainCallDirectoryManager"


def check(app):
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

    said("defaults 2 5 0 1", "without provider 2", "begin")
    # A call comes in and is answered in the banner.
    go("incoming/555", "incoming ok")
    app.wait_text("Ada")
    app.wait_text("CheckCalls Audio")
    app.expect("incoming ringing 555 \"Ada\"" in app.cmd("call list"), app.cmd("call list"))
    go("again/555", f"incoming {IN} 2")
    app.tap_text("Accept")
    said("transaction 1 pending=1", "perform answer", "audio on 1")
    app.no_text("Ada")
    go("observer", "observer 1 connected=1 held=0 outgoing=0 center=CTCallStateConnected")
    go("name/Ada%20Lovelace")
    app.expect("connected 555 \"Ada Lovelace\"" in app.cmd("call list"), "an update of the name")
    for command, text in (("mute on", "mute"), ("mute off", "unmute"), ("dtmf 12#", "digits 12#")):
        app.cmd("call " + command)
        said("perform " + text)
    app.cmd("call hold on")
    said("perform hold", "audio off")
    app.cmd("call hold off")
    said("perform unhold", "audio on 1")
    # A second one: the first goes on hold. Then they are one conference.
    go("incoming/14085550100", "incoming ok")
    app.wait_text("14085550100")
    app.cmd("call answer")
    said("transaction 2 pending=1", "perform hold", "perform answer")
    app.expect(app.cmd("call list").count("connected") == 1, app.cmd("call list"))
    app.cmd("call hold off 1")
    said("perform unhold")
    app.cmd("call group")
    said("perform group")
    app.cmd("call ungroup")
    said("perform ungroup")
    go("remote", "changed outgoing=0 connected=1 held=0 ended=1")
    app.cmd("call end")
    said("perform end", "audio off")
    app.expect(app.cmd("call list") == "no calls", "all calls are over")
    # The app calls.
    go("start/1234", "archive 1", "request CXStartCallAction ok", "transaction 1 pending=1", "asked 1", "perform start 1234", "audio on 1")
    go("observer", "observer 1 connected=0 held=0 outgoing=1 center=CTCallStateDialing")
    go("connected", "changed outgoing=1 connected=1 held=0 ended=0")
    go("mute", "request CXSetMutedCallAction ok", "perform mute")
    app.expect("muted" in app.cmd("call list"), "the call is muted")
    go("whole/1")
    go("end", "request CXEndCallAction ok", "transaction 1 pending=1", "changed outgoing=1 connected=1 held=0 ended=1")
    go("whole/0")
    # What is refused.
    go("unknown", f"request CXSetMutedCallAction {REQ} 4")
    go("empty", "empty 3")
    app.cmd("call dnd on")
    go("incoming/555", f"incoming {IN} 3")
    app.cmd("call dnd off")
    app.cmd("call block 555")
    go("incoming/555", f"incoming {IN} 4")
    app.cmd("call unblock 555")
    # A call is declined; one is not answered by the app in time.
    go("incoming/555", "incoming ok")
    app.wait_text("Ada")
    go("name/Grace")  # while it rings
    app.wait_text("Grace")
    app.no_text("Ada")
    app.tap_text("Decline")
    said("perform end", "changed outgoing=0 connected=0 held=0 ended=1")
    app.cmd("call timeout 0.5")
    go("lazy/1")
    go("incoming/555", "incoming ok")
    app.cmd("call answer")
    said("perform answer", "timed out CXAnswerCallAction", "changed outgoing=0 connected=0 held=0 ended=1")
    go("lazy/0")
    app.cmd("call timeout 60")
    # A call of another provider: each provider gets its own action.
    go("incoming/555", "incoming ok")
    app.cmd("call answer")
    said("transaction 1 pending=1", "perform answer", "audio on 1")
    go("second/600", "begin", "second 1")
    app.cmd("call answer")
    said("transaction 1 pending=1", "perform hold", "transaction 1 pending=1", "perform answer")
    app.expect("held 555" in app.cmd("call list") and "connected 600" in app.cmd("call list"), app.cmd("call list"))
    go("nosecond", "changed outgoing=0 connected=1 held=0 ended=1")
    app.cmd("call end")
    said("perform end", "changed outgoing=0 connected=1 held=0 ended=1")
    app.expect(app.raw("call timeout 5s").startswith("error"), "5s is no number")
    # A call without the app: observers see it.
    app.cmd("call phone 0800123")
    app.wait_text("iPhone")
    said("CTCallStateIncoming")
    app.tap_text("Accept")
    said("CTCallStateConnected")
    app.cmd("call end")
    said("CTCallStateDisconnected")
    # The call directory
    go("directory/good", "directory status 1 0", f"directory reload {DIR} 7")
    go("directory/none", f"directory reload {DIR} 1")
    app.cmd("call directory enable")
    said("directory asked incremental=0", "directory done expired=0")
    app.expect("enabled labels=2 blocked=1" in app.cmd("call directory list"), app.cmd("call directory list"))
    archive = pathlib.Path(app.tmp.name) / "data.zip"
    app.cmd(f"export-data {archive}")
    app.cmd("call directory disable")
    app.cmd(f"import-data {archive}")
    app.expect("enabled labels=2 blocked=1" in app.cmd("call directory list"), "import-data brings the directory back")
    go("directory/disorder", "directory status 2 0", "directory asked incremental=1", "directory failed 4", f"directory reload {DIR} 4")
    go("directory/twice", "directory failed 5")
    go("directory/good", "directory reload ok")
    go("incoming/+14085559999", f"incoming {IN} 4")
    go("incoming/+14085550101", "incoming ok")
    app.wait_text("Taxi")
    app.cmd("call reset")
    said("changed outgoing=0 connected=0 held=0 ended=1", "reset")
    # Pushes
    app.expect(app.raw('push voip {"from": "555"}').startswith("error"), "nobody has registered")
    go("register", "token before (null)", "credentials 32 1")
    app.cmd('push voip {"from": "555"}')
    said("push 555 PKPushTypeVoIP", "incoming ok")
    app.wait_text("Ada")
    app.cmd("call end")
    said("perform end")
    app.expect(app.raw("push voip nothing").startswith("error"), "not JSON")
    go("silent/1")
    app.cmd('push voip {"from": "555"}')  # in the foreground nothing has to be reported
    said("push 555 PKPushTypeVoIP")
    go("incoming/555", "incoming ok")
    app.cmd("call end")
    said("perform end")
    # In the background a push has to become a call: with one the app lives, without it ends.
    go("silent/0")
    app.cmd("home")
    app.cmd('push voip {"from": "555"}')
    said("push 555 PKPushTypeVoIP", "incoming ok")
    app.cmd("resume")
    go("invalidate", "changed outgoing=0 connected=0 held=0 ended=1")
    go("incoming/555", f"incoming {IN} 1")
    go("silent/1")
    app.cmd("home")
    app.raw('push voip {"from": "555"}')
    app.wait_exit(1, 20)
    app.expect(any("reported no call to CallKit" in line for line in app.log), "the reason is logged")
