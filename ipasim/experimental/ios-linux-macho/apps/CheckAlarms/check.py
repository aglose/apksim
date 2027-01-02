"""AlarmKit without a service that could ring: values that can be encoded, a request that is declined, nothing that can be scheduled."""
EXITS = 0
GAPS = {"AlarmKit: there is no alarm service, so the authorization is denied", "AlarmKit: there is no alarm service"}


def check(app):
    app.expect("alarms passed" in app.log, app.tail())
