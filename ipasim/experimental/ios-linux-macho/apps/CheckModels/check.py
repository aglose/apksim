"""The app checks itself: Core ML with models that it writes, compiles, runs and teaches, and ARKit on a device without support."""
ENV = {"APKSIM_COREML_ROUNDS": "20000"}  # loops without an end are stopped after so many rounds, not after a million
GAPS = {
    "CoreML: a model that Xcode compiled is of a layout that is not public: only one that the app compiles itself (compileModelAtURL:) loads",
    "CoreML: weights of fewer than 8 bits are read with the lowest bits first, as those of programs are: for networks it is not documented",
    "CoreML: the weights of a transposed convolution in three dimensions are taken to lie as in two: the order is not documented",
    "CoreML: the operation of_no_kind of a program does not run",
    "ARKit: a world map that this runner has not kept is not read",
    "ARKit: a scanned object that this runner has not written is not read",
}


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in app.log if s.endswith(" failed")), None), 60)
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
