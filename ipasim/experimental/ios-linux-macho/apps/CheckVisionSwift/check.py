"""Vision's Swift API of iOS 18 and VisionKit: codes and rectangles are found, the rest fails with the documented error and is named."""
REFUSED = """
    CalculateImageAestheticsScores ClassifyImage DetectAnimalBodyPose DetectContours DetectDocumentSegmentation DetectFaceCaptureQuality
    DetectFaceLandmarks DetectFaceRectangles DetectHorizon DetectHumanBodyPose3D DetectHumanBodyPose DetectHumanHandPose
    DetectHumanRectangles DetectTextRectangles DetectTrajectories GenerateAttentionBasedSaliencyImage GenerateForegroundInstanceMask
    GenerateImageFeaturePrint GenerateObjectnessBasedSaliencyImage GeneratePersonInstanceMask GeneratePersonSegmentation
    RecognizeAnimals RecognizeText TrackHomographicImageRegistration TrackObject TrackOpticalFlow TrackRectangle
    TrackTranslationalImageRegistration
"""
GAPS = {
    *(f"Vision: VN{n}Request" for n in REFUSED.split()),
    "VisionKit: the data scanner has no camera",
    "VisionKit: there is no camera for documents",
    "VisionKit: images are not analyzed",
}


def check(app):
    app.wait_for("the end", lambda: any(s.startswith("DONE") for s in app.log), 60)
    lines = [s for s in app.log if s.startswith("FAIL")]
    app.expect(not lines, "\n".join(lines))
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
    app.wait_text("No scanner on this device")
    app.tap_text("Scan paper")
    app.wait_text("Paper: true")  # the screen for it came, failed and went
    app.settle()
    app.expect(app.gaps() == GAPS, app.gaps())
