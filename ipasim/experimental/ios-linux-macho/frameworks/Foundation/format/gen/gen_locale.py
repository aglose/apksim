#!/usr/bin/env python3
"""Writes ../LocaleData.c from the Unicode CLDR JSON packages (npm: cldr-core, cldr-dates-full, ...), version 43, which is
the data of iOS 17. Run again only to add a locale or a field:

  for p in core dates-full numbers-full units-full localenames-full misc-full rbnf bcp47; do npm pack cldr-$p@43.0.0; done
  (unpack each into CLDR/cldr-<name>/), then: gen_locale.py CLDR

Every value is a string under a short key ("M.fw.1" is the wide format name of January; see KEYS in Format_Private.h).
A locale stores only what differs from its parent. The data is under the Unicode license: UNICODE-LICENSE.txt.
"""
import json
import pathlib
import re
import sys

CLDR = pathlib.Path(sys.argv[1])
# CLDR's folder -> parent in this file. A locale not listed falls back to its language, then to en.
LOCALES = {
    "en": "root", "en-001": "en", "en-GB": "en-001", "en-AU": "en-001", "en-CA": "en-001", "en-IN": "en-001",
    "en-IE": "en-001", "en-NZ": "en-001", "en-ZA": "en-001", "de": "root", "de-AT": "de", "de-CH": "de", "fr": "root",
    "fr-CA": "fr", "fr-CH": "fr", "es": "root", "es-419": "es", "es-MX": "es-419", "es-US": "es-419", "it": "root",
    "it-CH": "it", "nl": "root", "pt": "root", "pt-PT": "pt", "ja": "root", "zh": "root", "zh-Hant": "root",
    "zh-Hant-HK": "zh-Hant", "ko": "root", "ru": "root", "sv": "root", "da": "root", "no": "root", "fi": "root",
    "pl": "root", "tr": "root", "uk": "root", "cs": "root", "he": "root", "ar": "root",
    "ar-AE": "ar", "ar-DZ": "ar", "ar-EG": "ar", "ar-EH": "ar", "ar-IL": "ar", "ar-IQ": "ar", "ar-JO": "ar",
    "ar-KM": "ar", "ar-LB": "ar", "ar-LY": "ar", "ar-MA": "ar", "ar-MR": "ar", "ar-PS": "ar", "ar-SA": "ar", "ar-SY": "ar", "ar-TN": "ar",
}
RBNF = {"en", "de", "fr", "es", "it", "nl", "pt", "ja", "zh", "zh-Hant", "ko", "ru", "sv", "da", "no", "fi", "pl", "tr", "uk", "cs",
        "ar", "he"}
CURRENCIES = """USD EUR GBP JPY CNY KRW RUB SEK NOK DKK CHF BRL INR CAD AUD NZD MXN PLN CZK HUF TRY UAH ILS SAR AED ZAR SGD HKD
TWD THB IDR MYR PHP VND ISK RON BGN ARS CLP COP PEN EGP NGN KES PKR BDT KZT""".split()
LANGUAGES = """en de fr es it nl pt ja zh ko ru sv da nb nn no fi pl tr uk cs ar he hi th vi id ms el hu ro bg hr sr sk sl et lv lt
is ga ca eu gl fa ur bn ta te ml mr gu pa kn sw af am hy ka kk mk mn my ne si sq uz zu cy la fil az be bs km lo mt
en_US en_GB en_AU en_CA es_ES es_MX es_419 fr_CA fr_CH de_AT de_CH pt_BR pt_PT zh_Hans zh_Hant""".split()
METAZONES = """America_Eastern America_Central America_Mountain America_Pacific Alaska Hawaii_Aleutian Atlantic Newfoundland
Europe_Central Europe_Eastern Europe_Western GMT Moscow Turkey Japan Korea China Hong_Kong Taipei Singapore Philippines
Indochina India Australia_Eastern Australia_Central Australia_Western New_Zealand Brasilia Argentina Chile Colombia Peru Venezuela
Mexico_Pacific Israel Arabian Gulf Iran Pakistan Bangladesh Africa_Eastern Africa_Southern Africa_Western Africa_Central
Indonesia_Western""".split()
UNITS = """acceleration-g-force acceleration-meter-per-square-second angle-revolution angle-radian angle-degree angle-arc-minute
angle-arc-second area-square-kilometer area-hectare area-square-meter area-square-centimeter area-square-mile area-acre
area-square-yard area-square-foot area-square-inch concentr-milligram-ofglucose-per-deciliter concentr-millimole-per-liter
concentr-permillion consumption-liter-per-100-kilometer consumption-mile-per-gallon consumption-mile-per-gallon-imperial
digital-petabyte digital-terabyte digital-terabit digital-gigabyte digital-gigabit digital-megabyte digital-megabit
digital-kilobyte digital-kilobit digital-byte digital-bit duration-year duration-month duration-week duration-day duration-hour
duration-minute duration-second duration-millisecond duration-microsecond duration-nanosecond electric-ampere
electric-milliampere electric-ohm electric-volt energy-kilocalorie energy-calorie energy-foodcalorie energy-kilojoule
energy-joule energy-kilowatt-hour frequency-gigahertz frequency-megahertz frequency-kilohertz frequency-hertz
length-kilometer length-meter length-decimeter length-centimeter length-millimeter length-micrometer length-nanometer
length-picometer length-mile length-yard length-foot length-inch length-parsec length-light-year length-astronomical-unit
length-furlong length-fathom length-nautical-mile length-mile-scandinavian light-lux mass-tonne mass-kilogram mass-gram
mass-milligram mass-microgram mass-ton mass-stone mass-pound mass-ounce mass-ounce-troy mass-carat power-gigawatt
power-megawatt power-kilowatt power-watt power-milliwatt power-horsepower pressure-millimeter-ofhg
pressure-pound-force-per-square-inch pressure-inch-ofhg pressure-bar pressure-millibar pressure-hectopascal
pressure-kilopascal pressure-megapascal speed-kilometer-per-hour speed-meter-per-second speed-mile-per-hour speed-knot
temperature-generic temperature-celsius temperature-fahrenheit temperature-kelvin volume-cubic-kilometer volume-cubic-meter
volume-cubic-centimeter volume-cubic-mile volume-cubic-yard volume-cubic-foot volume-cubic-inch volume-megaliter
volume-hectoliter volume-liter volume-deciliter volume-centiliter volume-milliliter volume-pint-metric volume-cup-metric
volume-acre-foot volume-bushel volume-gallon volume-gallon-imperial volume-quart volume-pint volume-cup volume-fluid-ounce
volume-fluid-ounce-imperial volume-tablespoon volume-teaspoon volume-quart-imperial""".split()
DAYS = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
WIDTH = {"wide": "w", "abbreviated": "a", "short": "s", "narrow": "n"}
STYLE = {"full": "F", "long": "L", "medium": "M", "short": "S"}
# What iOS shows differently from CLDR 43: "at" joins a medium date and a time as well, and the halves of a template.
MEDIUM_GLUE = {"en", "en-001", "en-GB", "en-AU", "en-CA", "en-IN", "en-IE", "en-NZ", "en-ZA"}


LETTER = {"zero": "0", "one": "1", "two": "2", "few": "f", "many": "m", "other": "o"}


def load(path):
    return json.loads((CLDR / path).read_text())


def main_of(loc, package, name):
    d = load(f"cldr-{package}/main/{loc}/{name}.json")["main"][loc]
    return next(iter(d[k] for k in d if k != "identity"))


supp = {n: load(f"cldr-core/supplemental/{n}.json")["supplemental"] for n in
        ("metaZones", "timeData", "weekData", "measurementData", "currencyData", "likelySubtags", "dayPeriods", "plurals",
         "ordinals", "numberingSystems")}


def plural_forms(d, prefix):
    """"1{0} hour", "o{0} hours": the category's letter, then the form. Forms equal to "other" are left out."""
    other = d.get(prefix + "other")
    return [f"{LETTER[k[len(prefix):]]}{v}" for k, v in d.items()
            if k.startswith(prefix) and "-alt-" not in k and (k == prefix + "other" or v != other)]


def pattern(v):
    return v if isinstance(v, str) else v["_value"]


def collect(loc):
    out = {}
    g = main_of(loc, "dates-full", "ca-gregorian")["calendars"]["gregorian"]
    for form, f in (("format", "f"), ("stand-alone", "s")):
        for w, names in g["months"][form].items():
            for i, n in names.items():
                out[f"M.{f}{WIDTH[w]}.{i}"] = n
        for w, names in g["days"][form].items():
            for i, n in names.items():
                out[f"D.{f}{WIDTH[w]}.{DAYS.index(i)}"] = n
        for w, names in g["quarters"][form].items():
            for i, n in names.items():
                out[f"Q.{f}{WIDTH[w]}.{i}"] = n
        for w, names in g["dayPeriods"][form].items():
            for i, n in names.items():
                if "alt" not in i:
                    out[f"P.{f}{WIDTH[w]}.{i}"] = n
    for name, w in (("eraNames", "w"), ("eraAbbr", "a"), ("eraNarrow", "n")):
        for i in "01":
            out[f"E.{w}.{i}"] = g["eras"][name][i]
    dt = g["dateTimeFormats"]
    at = g.get("dateTimeFormats-atTime", {}).get("standard", dt)
    for style, s in STYLE.items():
        out[f"d.{s}"] = pattern(g["dateFormats"][style])
        out[f"t.{s}"] = pattern(g["timeFormats"][style])
        out[f"g.{s}"] = pattern(at[style])
    out["h.M"] = pattern(dt["medium"])
    if loc in MEDIUM_GLUE:
        out["g.M"] = out["g.L"]
    for k, v in dt["availableFormats"].items():
        if "-count-" in k:
            k, count = k.split("-count-")
            if count != "other":
                continue
        if "-alt-" not in k:
            out[f"s.{k}"] = pattern(v)
    for k, v in dt["appendItems"].items():
        out[f"a.{k}"] = v
    for k, v in dt["intervalFormats"].items():
        if k == "intervalFormatFallback":
            out["i.fb"] = v
        elif "G" not in k:
            for field, p in v.items():
                if "-alt-" not in field:
                    out[f"i.{k}.{field}"] = p

    fields = main_of(loc, "dates-full", "dateFields")["fields"]
    for unit in ("year", "quarter", "month", "week", "day", "hour", "minute", "second"):
        for suffix, w in (("", "l"), ("-short", "s"), ("-narrow", "n")):
            f = fields[unit + suffix]
            out[f"r.{unit}.{w}"] = f["displayName"]
            for k, v in f.items():
                if k.startswith("relative-type-"):
                    out[f"r.{unit}.{w}.{k[14:]}"] = v
                elif k.startswith("relativeTime-type-"):
                    for c, p in v.items():
                        out[f"r.{unit}.{w}.{k[18]}.{c.rsplit('-', 1)[1]}"] = p

    n = main_of(loc, "numbers-full", "numbers")
    system = n["defaultNumberingSystem"]
    if system != "latn":
        out["n.zero"] = supp["numberingSystems"]["numberingSystems"][system]["_digits"][0]
    s = n[f"symbols-numberSystem-{system}"]
    for k, key in (("decimal", "dec"), ("group", "grp"), ("minusSign", "min"), ("plusSign", "pls"), ("percentSign", "pct"),
                   ("perMille", "pml"), ("exponential", "exp"), ("infinity", "inf"), ("nan", "nan")):
        out[f"n.{key}"] = s[k]
    out["n.cdec"] = s.get("currencyDecimal", s["decimal"])
    out["n.cgrp"] = s.get("currencyGroup", s["group"])
    out["n.mgd"] = n["minimumGroupingDigits"]
    out["n.fdec"] = n[f"decimalFormats-numberSystem-{system}"]["standard"]
    out["n.fpct"] = n[f"percentFormats-numberSystem-{system}"]["standard"]
    out["n.fsci"] = n[f"scientificFormats-numberSystem-{system}"]["standard"]
    cf = n[f"currencyFormats-numberSystem-{system}"]
    out["n.fcur"], out["n.facc"] = cf["standard"], cf["accounting"]
    for k, v in cf.items():
        if k.startswith("unitPattern-count-"):
            out[f"n.ucp.{k[18:]}"] = v
    for code, c in main_of(loc, "numbers-full", "currencies")["currencies"].items():
        if c.get("symbol", code) != code:
            out[f"c.s.{code}"] = c["symbol"]
        if loc.startswith("en") or code in CURRENCIES:
            if c.get("symbol-alt-narrow", c.get("symbol")) != c.get("symbol"):
                out[f"c.a.{code}"] = c["symbol-alt-narrow"]
            if "displayName" in c:
                out[f"c.n.{code}"] = "|".join([c["displayName"], *plural_forms(c, "displayName-count-")])

    lists = main_of(loc, "misc-full", "listPatterns")
    for k, key in (("standard", "std"), ("unit", "ul"), ("unit-short", "us"), ("unit-narrow", "un")):
        for part, v in lists[f"listPattern-type-{k}"].items():
            out[f"l.{key}.{part[0]}"] = v
    delims = main_of(loc, "misc-full", "delimiters")
    for k, key in (("quotationStart", "b"), ("quotationEnd", "e"), ("alternateQuotationStart", "ab"),
                   ("alternateQuotationEnd", "ae")):
        out[f"q.{key}"] = delims[k]

    units = main_of(loc, "units-full", "units")
    for u in UNITS:
        name, forms = u.split("-", 1)[1], {}
        for w in ("long", "short", "narrow"):
            d = units[w].get(u)
            if d:
                forms[w[0]] = "|".join([d["displayName"], *([f"p{d['perUnitPattern']}"] if "perUnitPattern" in d else []),
                                        *plural_forms(d, "unitPattern-count-")])
        # Looked up as n, then s, then l.
        for w, wider in (("l", None), ("s", "l"), ("n", "s")):
            if w in forms and forms[w] != forms.get(wider):
                out[f"u.{w}.{name}"] = forms[w]
    for w in ("long", "short", "narrow"):
        out[f"u.{w[0]}.per"] = units[w]["per"]["compoundUnitPattern"]

    names = main_of(loc, "localenames-full", "languages")["languages"]
    for k in names if loc.startswith("en") else [x.replace("_", "-") for x in LANGUAGES]:
        if k in names and "-alt-" not in k:
            out[f"L.{k.replace('-', '_')}"] = names[k]
    for k, v in main_of(loc, "localenames-full", "territories")["territories"].items():
        if re.fullmatch("[A-Z]{2}|419|001|150", k):
            out[f"T.{k}"] = v
    for k, v in main_of(loc, "localenames-full", "scripts")["scripts"].items():
        if k in ("Hans", "Hant", "Latn", "Cyrl", "Arab"):
            out[f"S.{k}"] = v
    pat = main_of(loc, "localenames-full", "localeDisplayNames")["localeDisplayPattern"]
    out["L"], out["L.sep"] = pat["localePattern"], pat["localeSeparator"]

    z = main_of(loc, "dates-full", "timeZoneNames")["timeZoneNames"]
    for k, key in (("hourFormat", "hour"), ("gmtFormat", "gmt"), ("gmtZeroFormat", "gmt0"), ("regionFormat", "region"),
                   ("regionFormat-type-daylight", "regionD"), ("regionFormat-type-standard", "regionS")):
        out[f"z.{key}"] = z[k]

    def zone_names(prefix, d):
        for w in ("long", "short"):
            for k, v in d.get(w, {}).items():
                if v != "∅∅∅":
                    out[f"{prefix}.{w[0]}{k[0]}"] = v  # lg ls ld sg ss sd

    def zones(prefix, d):
        for k, v in d.items():
            if any(x in v for x in ("long", "short")) or "exemplarCity" in v:
                zone_names(f"z.Z.{prefix}{k}", v)
                city = v.get("exemplarCity")
                if city and (loc != "en" or city != k.rsplit("/")[-1].replace("_", " ")) and k in CITIES:
                    out[f"z.C.{prefix}{k}"] = city
            else:
                zones(f"{prefix}{k}/", v)
    zones("", z["zone"])
    for k, v in z["metazone"].items():
        if loc.startswith("en") or k in METAZONES:
            zone_names(f"z.M.{k}", v)
    if loc in RBNF:
        r = load(f"cldr-rbnf/rbnf/{loc}.json")["rbnf"]["rbnf"]
        for part, key, default in (("SpelloutRules", "R.s", "%spellout-numbering"), ("OrdinalRules", "R.o", "%digits-ordinal")):
            if part in r:
                out[key] = rbnf(r[part], default)
    return out


CITIES = """Los_Angeles New_York Chicago Denver London Paris Berlin Madrid Rome Amsterdam Tokyo Shanghai Seoul Moscow Stockholm
Sao_Paulo Lisbon Vienna Zurich Brussels Copenhagen Oslo Helsinki Warsaw Istanbul Kiev Prague Dublin Sydney Melbourne Auckland
Hong_Kong Taipei Singapore Calcutta Dubai Toronto Vancouver Mexico_City Buenos_Aires Honolulu Anchorage Phoenix
Bangkok Jakarta Manila Cairo Johannesburg Lagos Nairobi Athens Jerusalem Riyadh Tehran Karachi""".split()


def rbnf(sets, default):
    """The rule sets reachable from the default one, that one first: "%name" lines, each followed by "base<TAB>body" lines."""
    if default not in sets:
        default = [s for s in sets if not s.startswith("%%")][-1]
    order, text = [default], []
    for name in order:
        text.append(name)
        for base, body in sets[name]:
            text.append(f"{base}\t{body.rstrip(';')}")
            for ref in re.findall(r"%%?[a-z0-9-]+", body):
                if ref in sets and ref not in order:
                    order.append(ref)
    return "\n".join(text)


def collect_root():
    out = {}
    mz = supp["metaZones"]["metaZones"]["metazoneInfo"]["timezone"]

    def walk(prefix, d):
        for k, v in d.items():
            if isinstance(v, list):
                last = v[-1]["usesMetazone"]
                if "_to" not in last:
                    out[f"mz.{prefix}{k}"] = last["_mzone"]
            else:
                walk(f"{prefix}{k}/", v)
    walk("", mz)
    for v in load("cldr-bcp47/bcp47/timezone.json")["keyword"]["u"]["tz"].values():
        if isinstance(v, dict) and " " in v.get("_alias", ""):
            first, *rest = v["_alias"].split()
            for a in rest:
                out[f"za.{a}"] = first
    for region, codes in supp["currencyData"]["currencyData"]["region"].items():
        cur = [c for d in codes for c, v in d.items() if "_to" not in v and v.get("_tender") != "false"]
        if cur:
            out[f"cur.{region}"] = cur[0]
    for code, f in supp["currencyData"]["currencyData"]["fractions"].items():
        out[f"cf.{code}"] = f["_digits"]
    week = supp["weekData"]["weekData"]
    for region in sorted({*week["firstDay"], *week["minDays"], *week["weekendStart"]}):
        if len(region) > 3:
            continue
        def of(name):
            return week[name].get(region, week[name]["001"])
        first, start, end = (DAYS.index(of(n)) + 1 for n in ("firstDay", "weekendStart", "weekendEnd"))
        out[f"wk.{region}"] = f"{first}{of('minDays')}{start}{end}"
    for region, v in supp["measurementData"]["measurementData"]["measurementSystem"].items():
        out[f"ms.{region}"] = v
    for region, v in supp["measurementData"]["measurementData"]["measurementSystem-category-temperature"].items():
        out[f"mt.{region}"] = v
    for region, v in supp["timeData"]["timeData"].items():
        out[f"hc.{region.replace('-', '_')}"] = v["_preferred"]
    for k, v in supp["likelySubtags"]["likelySubtags"].items():
        if re.fullmatch("[a-z]{2,3}|zh-[A-Z]{2}|zh-Hant", k):
            out[f"ls.{k.replace('-', '_')}"] = v.replace("-", "_")
    langs = sorted({l.split("-")[0] for l in LOCALES})
    for lang in langs:
        rules = supp["dayPeriods"]["dayPeriodRuleSet"].get(lang, {})
        out[f"dp.{lang}"] = ";".join(
            f"{k} {v.get('_at', v.get('_from')).split(':')[0]} {v.get('_at', v.get('_before')).split(':')[0]}"
            for k, v in sorted(rules.items(), key=lambda kv: "_at" not in kv[1]))
    return {k: v for k, v in out.items() if v}


CATS = ["zero", "one", "two", "few", "many", "other"]


def plural_c(name, kind):
    out = [f"int {name}(const char *lang, double n, long i, int v, int w, long f, long t) {{", "  (void)w, (void)t, (void)f, (void)v;"]
    bodies = {}
    table = supp["plurals" if kind == "cardinal" else "ordinals"][f"plurals-type-{kind}"]
    for lang in sorted({l.split("-")[0] for l in LOCALES} | {"pt-PT"} & set(table)):
        rules = table[lang]
        body = ""
        for k, rule in rules.items():
            cat = k.rsplit("-", 1)[1]
            cond = rule.split("@")[0].strip()
            if cat != "other" and cond:
                body += f" if ({plural_expr(cond)}) return {CATS.index(cat)};"
        bodies.setdefault(body, []).append(lang)
    for body, langs in bodies.items():
        if body:
            test = " || ".join(f'IS("{l}")' for l in langs)
            out.append(f"  if ({test}) {{")
            out += ["   " + b + ";" for b in body.strip(";").split(";")]
            out.append("  }")
    return out + ["  return 5;", "}"]


def plural_expr(cond):
    def rel(m):
        lhs, op, rhs = m.group(1).strip(), m.group(2), m.group(3)
        operand, _, mod = lhs.partition(" % ")
        operand = {"e": "0", "c": "0"}.get(operand, operand)
        tests = []
        for r in rhs.split(","):
            a, _, b = r.strip().partition("..")
            if operand == "n":
                x = f"fmod(n, {mod})" if mod else "n"
                tests.append(f"({x} >= {a} && {x} <= {b} && {x} == floor({x}))" if b else f"{x} == {a}")
            else:
                x = f"{operand} % {mod}" if mod else operand
                tests.append(f"({x} >= {a} && {x} <= {b})" if b else f"{x} == {a}")
        text = " || ".join(tests)
        if op == "!=":
            return f"!({text})"
        return f"({text})" if len(tests) > 1 else text
    parts = []
    for alt in cond.split(" or "):
        parts.append(" && ".join(re.sub(r"(.+?) (!?=) (.+)", rel, p) for p in alt.split(" and ")))
    return " || ".join(f"({p})" for p in parts) if len(parts) > 1 else parts[0]


def c_string(s):
    """A C string literal's inside: UTF-8 kept readable, invisible characters as escapes."""
    out = ""
    for ch in s:
        if ch in '"\\':
            out += "\\" + ch
        elif ch == "\n":
            out += "\\n"
        elif ch == "\t":
            out += "\\t"
        elif ch == "\0":
            out += "\\0"
        elif ch in "\u00a0\u202f\u2009\u200e\u200f\u200b\u00ad\u061c":
            out += "".join(f"\\{b:03o}" for b in ch.encode())
        else:
            out += ch
    return out


def main():
    data = {"root": collect_root()}
    for loc in LOCALES:
        data[loc] = collect(loc)
    full = {k: dict(v) for k, v in data.items()}
    stored = {"root": data["root"]}
    for loc, parent in LOCALES.items():
        # What the parent has and the child does not would leak in: only within one language, where CLDR has the same keys.
        base = full[parent] if parent != "root" else {}
        stored[loc] = {k: v for k, v in full[loc].items() if base.get(k) != v}
        # Only a language has rules for numbers in words: its regions share them.
        gone = [k for k in base if k not in full[loc] and not k.startswith("R.")]
        for k in gone:
            stored[loc][k] = ""
    keys = sorted({k for v in stored.values() for k in v}, key=lambda k: k.encode())
    index = {k: i for i, k in enumerate(keys)}
    assert len(keys) < 65536
    pool, offsets, size = [], {}, 0

    def intern(s):
        nonlocal size
        if s not in offsets:
            offsets[s] = size
            pool.append(s)
            size += len(s.encode()) + 1
        return offsets[s]
    key_off = [intern(k) for k in keys]
    out = ["// Generated by gen/gen_locale.py from Unicode CLDR 43 (https://cldr.unicode.org). Do not edit.",
           "// Copyright (c) 1991-2023 Unicode, Inc. Distributed under the Unicode license: see UNICODE-LICENSE.txt.",
           '#include "LocaleData.h"', "#include <math.h>", "#include <string.h>"]
    tables, locs, start = [], [], 0
    ks, vs = [], []
    order = list(stored)
    for loc in order:
        items = sorted((index[k], intern(v)) for k, v in stored[loc].items())
        parent = order.index(LOCALES[loc]) if loc in LOCALES and LOCALES[loc] != "root" else -1
        locs.append(f'  {{"{"nb" if loc == "no" else loc.replace("-", "_")}", {parent}, {start}, {len(items)}}},')
        start += len(items)
        ks += [str(k) for k, _ in items]
        vs += [str(v) for _, v in items]

    def table(decl, items):
        out.append(f"{decl} = {{")
        line = ""
        for i in items:
            if len(line) + len(i) + 2 > 120:
                out.append(line)
                line = ""
            line += i + ","
        out.append(line)
        out.append("};")
    out.append("const char apx_loc_pool[] =")
    line = ""
    for s, after in zip(pool, pool[1:] + [""]):
        piece = c_string(s) + ("\\000" if after[:1].isdigit() else "\\0")  # "\\01" would be one character
        while piece:
            room = 116 - len(line)
            if len(piece) <= room:
                line += piece
                break
            cut = room
            while cut > 0 and ("\\" in piece[max(0, cut - 4):cut]):
                cut -= 1
            if cut > 0:
                line += piece[:cut]
                piece = piece[cut:]
            out.append(f'"{line}"')
            line = ""
    out.append(f'"{line}";')
    table("const uint32_t apx_loc_keys[]", [str(k) for k in key_off])
    out.append(f"const int apx_loc_key_count = {len(keys)};")
    table("const uint16_t apx_loc_item_key[]", ks)
    table("const uint32_t apx_loc_item_value[]", vs)
    out.append("const ApxLocaleEntry apx_locales[] = {")
    out += locs
    out.append("};")
    out.append(f"const int apx_locale_count = {len(order)};")
    out.append("#define IS(l) (!strcmp(lang, l))")
    out += plural_c("apx_plural_cardinal", "cardinal")
    out += plural_c("apx_plural_ordinal", "ordinal")
    target = pathlib.Path(__file__).resolve().parent.parent / "LocaleData.c"
    target.write_text("\n".join(out) + "\n")
    print(f"{target}: {len(keys)} keys, {len(ks)} items, {size} bytes of text, {target.stat().st_size} bytes of C")
    if "-v" in sys.argv:
        import collections
        count, text = collections.Counter(), collections.Counter()
        for loc in order[1:]:
            for k, v in stored[loc].items():
                count[k[:3]] += 1
                text[k[:3]] += len(v.encode())
        print(*(f"{k!r}: {c} items, {text[k]} bytes" for k, c in count.most_common()), sep="\n")


main()
