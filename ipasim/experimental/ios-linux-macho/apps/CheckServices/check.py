"""The app checks itself. What comes from outside it asks for with "PLEASE COMMAND"."""
import json

ENV = {"CHECKSERVICES_DRIVER": "1"}
ARGS = ["--permissions", "allow", "--health", "grant", "--biometrics", "auto"]
GAPS = {
    'web pages (the plugin "web" is not there: PLUGINS.md)',
    "Intents: nobody listens for the phrase of a shortcut",
    "FileProvider: a provider that keeps its files itself is asked only for a file that is read and for its services",
    "HomeKit: no accessory can be set up, as there is no home",
    "PassKit: a card cannot be added, as there is no chip to hold it",
    "PassKit: there is no identity document to ask for",
    "AuthenticationServices: the answer of a credential provider goes nowhere, as no keyboard asked",
}


def check(app):
    done = 0
    app.cmd("permission allow passkeys")

    def result():
        nonlocal done
        log = list(app.log)
        for line in log[done:]:
            if "PLEASE " in line:
                command = line.split("PLEASE ", 1)[1]
                if command.startswith("tap-text "):
                    app.tap_text(command[9:])  # waits for the text
                else:
                    app.cmd(command)
        done = len(log)
        return next((s for s in log if s.endswith(" failed")), None)

    line = app.wait_for("the result", result, 60)
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
    # Wallet's side: the app's extensions of a bank and of a shop
    cards = json.loads(app.cmd("wallet cards"))
    app.expect(cards == {"authentication": 1, "cards": [{"id": "card-1", "title": "Debit"}], "watch": []}, f"wallet cards: {cards}")
    app.expect(json.loads(app.cmd("wallet add card-1"))["encryptedPassData"] == 4, "the request of a card")
    app.cmd("wallet code configure")
    signed = json.loads(app.cmd("wallet code sign 12.5 EUR Corner Shop"))["signedData"]
    app.expect(bytes.fromhex(signed) == b"32 12.5 EUR Corner Shop", f"wallet code sign: {signed}")
    app.expect(json.loads(app.cmd("wallet code info last"))["paymentInformation"] == b"last".hex(), "the information of a code")

    app.cmd("permission deny wallet")
    app.expect(not any("no service is called wallet" in s for s in app.log), "wallet is a service to give and take")
    app.relaunch()
    line = app.wait_for("the result after a launch", lambda: next((s for s in list(app.log) if "after a launch" in s), None), 30)
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
