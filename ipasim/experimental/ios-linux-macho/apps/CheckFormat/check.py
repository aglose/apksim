# main() runs every check and returns 1 when one fails; its log names them.
EXITS = 0
GAPS = {  # Whole.m asks every formatter for made-up locales; numbers are spelled out in some languages, and not read
    "-[NSNumberFormatter getObjectValue:forString:errorDescription:]: reading spelled-out numbers",
    "-[NSNumberFormatter stringFromNumber:]: number spelling for this language",
    "NSLocale: no data for language a, using English",
    "NSLocale: no data for language sr, using English",
    "NSLocale: no data for language xx, using English",
}
