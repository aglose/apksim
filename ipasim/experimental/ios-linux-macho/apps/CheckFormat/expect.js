// Writes Expected.h: what ICU 73 (the generation of iOS 17) formats, for Tables.m to compare with.
//   node expect.js [HOW_MANY_LOCALES] > Expected.h        needs a node built with ICU 73, such as 20.8: node -p process.versions.icu
// Where iOS is known to differ from ICU's own data, `apple` says how.
const locales = ['en_US', 'en_GB', 'de_DE', 'fr_FR', 'es_ES', 'it_IT', 'nl_NL', 'pt_BR', 'ja_JP', 'zh_CN', 'ko_KR', 'ru_RU', 'sv_SE',
  'en_AU', 'en_CA', 'fr_CA', 'de_AT', 'de_CH', 'es_MX', 'pt_PT', 'zh_TW', 'he_IL', 'ar_EG', 'ar_AE', 'da_DK', 'nb_NO', 'fi_FI', 'pl_PL', 'uk_UA', 'cs_CZ'].slice(0, process.argv[2] || 24);
const currency = {US: 'USD', GB: 'GBP', AU: 'AUD', CA: 'CAD', CH: 'CHF', MX: 'MXN', BR: 'BRL', JP: 'JPY', CN: 'CNY', KR: 'KRW', RU: 'RUB',
  SE: 'SEK', TW: 'TWD', DK: 'DKK', NO: 'NOK', PL: 'PLN', TR: 'TRY', UA: 'UAH', CZ: 'CZK', IL: 'ILS', EG: 'EGP', AE: 'AED'};
if (!process.versions.icu.startsWith('73.')) throw new Error('needs ICU 73, this is ' + process.versions.icu);
const quote = s => '"' + s.replace(/["\\]/g, '\\$&').replace(/[\u00a0\u00ad\u2009\u200e\u200f\u202f\u061c]/g,
  c => [...Buffer.from(c)].map(b => '\\' + b.toString(8).padStart(3, '0')).join('')) + '"';
// V8 writes a plain space for the narrow no-break one in dates; CLDR 43 has it before am and pm, and the year's mark in ru and uk.
const narrow = s => s.replace(/ (?=[ap]\.?m\b)/ig, '\u202f').replace(/(20\d\d) (?=[гр]\.)/g, '$1\u202f');
const row = (kind, loc, arg, text) => console.log(`{"${kind}", "${loc}", "${arg}", ${quote(/^(date|time|both|template)$/.test(kind) ? narrow(text) : text)}},`);
const summer = new Date('2023-07-04T22:08:09Z'), winter = new Date('2023-01-01T08:00:00Z'), zone = 'America/Los_Angeles';
const n = 'numeric', two = '2-digit', short = 'short', long = 'long';
const templates = {
  yMMMd: {year: n, month: short, day: n}, yMMMEd: {year: n, month: short, day: n, weekday: short}, MMMd: {month: short, day: n},
  MMMMd: {month: long, day: n}, MMMEd: {month: short, day: n, weekday: short}, yMMMM: {year: n, month: long}, yMMM: {year: n, month: short},
  Md: {month: n, day: n}, yMd: {year: n, month: n, day: n}, yyyyMMdd: {year: n, month: two, day: two}, MMMMEEEEd: {month: long, weekday: long, day: n},
  yMMMMEEEEd: {year: n, month: long, weekday: long, day: n}, jm: {hour: n, minute: two}, j: {hour: n}, jms: {hour: n, minute: two, second: two},
  Hmm: {hour: n, minute: two, hourCycle: 'h23'}, yMdjm: {year: n, month: n, day: n, hour: n, minute: two},
  MMMdjm: {month: short, day: n, hour: n, minute: two}, yMMMMdjm: {year: n, month: long, day: n, hour: n, minute: two}, Ejm: {weekday: short, hour: n, minute: two},
  MMMMM: {month: 'narrow'}, MMM: {month: short}, d: {day: n}, y: {year: n},
};
for (const loc of locales) {
  const tag = loc.replace('_', '-'), region = loc.slice(3), en = loc.startsWith('en');
  const num = (o, v) => new Intl.NumberFormat(tag, o).format(v);
  for (const v of [1234567.891, 1234.5, -0.25, 0]) row('decimal', loc, v, num({}, v));
  for (const v of [0.256, -12.5]) row('percent', loc, v, num({style: 'percent'}, v));
  for (const c of new Set([currency[region] || 'EUR', 'USD', 'EUR', 'JPY'])) {
    // Half goes to even in NSNumberFormatter.
    row('currency:' + c, loc, 1234.5, num({style: 'currency', currency: c, roundingMode: 'halfEven'}, 1234.5));
    row('currency:' + c, loc, -12345.678, num({style: 'currency', currency: c}, -12345.678));
  }
  row('accounting:USD', loc, -1234.5, num({style: 'currency', currency: 'USD', currencySign: 'accounting'}, -1234.5));
  row('code:USD', loc, 1234.5, num({style: 'currency', currency: 'USD', currencyDisplay: 'code'}, 1234.5));
  for (const v of [1, 2, 5, 1234.5]) row('plural:EUR', loc, v, num({style: 'currency', currency: 'EUR', currencyDisplay: 'name'}, v));

  // iOS joins a medium date and a time with "at" in English, as a long one.
  const apple = s => en ? s.replace(/^(.*(?:20\d\d|[A-Z][a-z]{2,3} \d+|\d+ [A-Z][a-z]{2,3})), (\d+:\d+)/, '$1 at $2') : s;
  const appleTwice = s => en ? s.replace(/, (?=1\d:)/g, ' at ') : s;
  const styles = ['short', 'medium', 'long', 'full'];
  for (const s of styles) row('date', loc, s, new Intl.DateTimeFormat(tag, {dateStyle: s, timeZone: zone}).format(summer));
  for (const s of styles) row('time', loc, s, new Intl.DateTimeFormat(tag, {timeStyle: s, timeZone: zone}).format(summer));
  for (const s of styles) {
    const text = new Intl.DateTimeFormat(tag, {dateStyle: s, timeStyle: 'short', timeZone: zone}).format(winter);
    row('both', loc, s, s === 'medium' ? apple(text) : text);
  }
  for (const [t, o] of Object.entries(templates)) {
    const text = new Intl.DateTimeFormat(tag, {...o, timeZone: zone}).format(summer);
    row('template', loc, t, t === 'MMMdjm' || t === 'yMMMMdjm' ? apple(text).replace(/(July.*), (\d+:)/, '$1 at $2') : text);
  }
  const rel = new Intl.RelativeTimeFormat(tag, {numeric: 'auto'}), num1 = new Intl.RelativeTimeFormat(tag);
  for (const [v, u] of [[-1, 'day'], [1, 'day'], [0, 'second'], [1, 'week'], [-1, 'year'], [2, 'day']]) row('named', loc, `${v} ${u}`, rel.format(v, u));
  for (const [v, u] of [[-1, 'day'], [2, 'hour'], [-5, 'minute'], [22, 'day'], [3, 'month'], [-1, 'week'], [5, 'year']]) {
    row('numeric', loc, `${v} ${u}`, num1.format(v, u));
    row('short', loc, `${v} ${u}`, new Intl.RelativeTimeFormat(tag, {style: 'short'}).format(v, u));
    row('narrow', loc, `${v} ${u}`, new Intl.RelativeTimeFormat(tag, {style: 'narrow'}).format(v, u));
  }
  for (const k of [2, 3, 4]) row('list', loc, k, new Intl.ListFormat(tag).format(['A', 'B', 'C', 'D'].slice(0, k)));
  for (const [u, v] of [['kilometer', 1], ['kilometer', 2.5], ['liter', 5], ['hour', 2], ['mile-per-hour', 60], ['kilogram', 21], ['celsius', -3]])
    for (const d of ['long', 'short', 'narrow']) row('unit-' + d, loc, `${v} ${u}`, num({style: 'unit', unit: u, unitDisplay: d}, v));
  const interval = (o, a, b) => new Intl.DateTimeFormat(tag, {...o, timeZone: zone}).formatRange(new Date(a), new Date(b));
  const pairs = [['2023-07-04T17:00:00Z', '2023-07-04T18:30:00Z'], ['2023-07-04T17:00:00Z', '2023-07-04T22:30:00Z'], ['2023-07-04T17:00:00Z', '2023-07-06T17:00:00Z'],
    ['2023-07-04T17:00:00Z', '2023-09-06T17:00:00Z'], ['2023-07-04T17:00:00Z', '2024-01-06T18:00:00Z']];
  pairs.forEach(([a, b], i) => {
    for (const t of ['yMMMd', 'jm', 'MMMd', 'yMMMEd', 'yMMMM', 'yMd', 'MMMdjm', 'Hmm', 'MMMMd']) {
      // V8 loses the interval's own pattern where a month alone has another form than in a date.
      if (t === 'yMMMM' && i > 2 && /^(ru|uk|fi|pl|cs)/.test(loc)) continue;
      const text = interval(templates[t], a, b);
      row('interval:' + t, loc, i, t === 'MMMdjm' && i > 1 ? appleTwice(text) : /[–～~至]/.test(text) ? text : narrow(text));
    }
  });
}
