#!/usr/bin/env python3
"""Writes PDFWords.m: the constants of PDFKit.h that are words, from the names that ISO 32000 has for them. UNDOCUMENTED where that has none."""
import pathlib
import re

HERE = pathlib.Path(__file__).resolve().parent
KEYS = dict(AppearanceDictionary="AP", AppearanceState="AS", Border="Border", Color="C", Contents="Contents", Flags="F", Date="M", Name="NM", Page="P", Rect="Rect", Subtype="Subtype",
            Action="A", AdditionalActions="AA", BorderStyle="BS", DefaultAppearance="DA", Destination="Dest", HighlightingMode="H", Inklist="InkList", InteriorColor="IC", LinePoints="L",
            LineEndingStyles="LE", IconName="Name", Open="Open", Parent="Parent", Popup="Popup", Quadding="Q", QuadPoints="QuadPoints", TextLabel="T", WidgetDefaultValue="DV",
            WidgetFieldFlags="Ff", WidgetFieldType="FT", WidgetAppearanceDictionary="MK", WidgetMaxLen="MaxLen", WidgetOptions="Opt", WidgetTextLabelUI="TU", WidgetValue="V",
            WidgetBackgroundColor="BG", WidgetBorderColor="BC", WidgetRotation="R", WidgetCaption="CA", WidgetRolloverCaption="RC", WidgetDownCaption="AC")
WORDS = {
    "PDFAnnotationKey": KEYS,
    "PDFAnnotationWidgetSubtype": dict(Button="Btn", Choice="Ch", Signature="Sig", Text="Tx"),
    "PDFAnnotationHighlightingMode": dict(Invert="I", Outline="O", Push="P"),
    "PDFBorderKey": dict(LineWidth="W", Style="S", DashPattern="D"),
    "PDFAppearanceCharacteristicsKey": dict(BackgroundColor="BG", BorderColor="BC", Rotation="R", Caption="CA", RolloverCaption="RC", DownCaption="AC"),
}
SAME = ["PDFAnnotationSubtype", "PDFAnnotationLineEndingStyle", "PDFAnnotationTextIconType", "PDFAnnotationHighlightingMode"]  # what it is called is the name
OPTIONS = dict(OwnerPassword="kCGPDFContextOwnerPassword", UserPassword="kCGPDFContextUserPassword")
ATTRIBUTES = dict(CreationDate="CreationDate", ModificationDate="ModDate")

text = re.sub(r"\n +", " ", (HERE.parents[2] / "sdk/include/PDFKit/PDFKit.h").read_text())
out = ["// Written by words.py: the constants of PDFKit.h that are words, by the names that ISO 32000 has for them.", '#import "PDFKit_Private.h"', ""]
for kind, names in re.findall(r"^PDFKIT_EXTERN (\w+ ?\*?)(?:const )?((?:const )?\w+(?:, \w+)*);", text, re.M):
    kind = kind.strip()
    for n in names.replace("const ", "").split(", "):
        if n == "kPDFDestinationUnspecifiedValue" or kind == "const":
            continue
        value = f'@"{n}"'
        if kind in WORDS and n[len(kind):] in WORDS[kind]:
            value = f'@"/{WORDS[kind][n[len(kind):]]}"'
        elif kind in SAME:
            value = f'@"/{n[len(kind):]}"'
        elif kind == "PDFDocumentAttribute":
            short = n[len("PDFDocument"):-len("Attribute")]
            value = f'@"{ATTRIBUTES.get(short, short)}"'
        elif kind == "PDFDocumentWriteOption" and n[len("PDFDocument"):-len("Option")] in OPTIONS:
            value = {"OwnerPassword": '@"kCGPDFContextOwnerPassword"', "UserPassword": '@"kCGPDFContextUserPassword"'}[n[len("PDFDocument"):-len("Option")]]
        elif n.endswith("Key"):
            value = f'@"{n[:-3]}"'  # documented
        out.append(f"{'NSString *' if kind == 'NSString *' else kind + ' '}const {n} = {value};")
(HERE / "PDFWords.m").write_text("\n".join(out) + "\n")
