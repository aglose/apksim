# After a crash: the other engine, and a report

Some crashes are apksim's fault, not the app's: a class or method that apksim lacks, code it translated wrongly, or its own
code failing. After one of those, `apksim` names what may help on stderr:

```
[apksim] exit 10: the app crashed (FATAL EXCEPTION above)
[apksim] tell apksim about it: apksim report (shows what it would send, and asks first)
[apksim] another engine may run this app: apksim --engine art APP.apk (docs/art.md)
```

An exception that the app threw itself gets neither line.

## The questions

When you launched the app from a terminal, `apksim` also asks:

```
[apksim] This crash looks like apksim's fault, not the app's.
[apksim] Report it as a public GitHub issue? You see all of it first. [y/N/never]
[apksim] Try the app with apksim's other engine, ART, now? It starts with empty app data. [y/N/never]
```

- Enter means no. Then `apksim` ends with the crash's [exit status](exit-statuses.md), as without the questions.
- Yes to the second one starts the same launch with [`--engine art`](art.md). The engines do not share app data, and ART does not
  take every option: it says which one it refuses. After a crash on ART the default engine is offered. Each engine is offered once, and the default one not for a launch with options that only ART has.
- `never` ends the questions for good. The file `crash-questions-off` in apksim's state folder remembers it: delete it to be asked again.
  `APKSIM_ASK=0` in the environment turns them off for one launch.

Nobody is asked, and nothing waits, when input or output is not a terminal, with `--headless`, `--instrument`, `--timeout`,
`--exit-after-first-frame`, `--header` or `--engine droidsim` (typed or saved), when `CI` is set, or in `apksim serve` and `beam`.

## The report

`apksim report` does the same for the last crash at any time. `apksim report --print` only prints the report.

**Nothing is sent by apksim.** A yes opens GitHub's new-issue form in your browser with the report filled in. You can change it
there, and it is public only once you submit it with your own GitHub account.

The report has the apksim version, your macOS version and chip, the engine, the exit status and the stack trace. Before you see
it, `apksim` leaves out:

- the app's frames, which become `(3 frames of the app)`;
- every word of a message that is not on a short list of the runtime's own words, or the name of something in Android, Java,
  Kotlin or a widely used library. Each becomes `?`: names of the app's classes, fields, functions and libraries, text, addresses, file paths and keys.

Read the report before you submit it: a rule can miss something that you know is private.

The crash itself, with everything in it, stays on your computer in `cache/crashes/` of apksim's state folder. The next crash on the same engine replaces it.

## Limits

- A native library that ends the app with `abort()` leaves no report, only the lines on stderr.
- An app opened from Finder has no terminal, so nobody is asked: run `apksim report` afterwards.
- After a crash in native code, or a library that does not load, ART is not offered: it loads libraries the same way.

`scripts/crash-offer-check.py` checks all of this in CI with stand-ins for the apps and the browser.
