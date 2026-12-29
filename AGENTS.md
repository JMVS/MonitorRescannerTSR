# MonitorRescanner

Resident Windows utility in AutoHotkey v2. Recovers a poorly detected monitor by running
`pnputil /scan-devices` through the elevated scheduled task `ScanPnP`.

## How to work
- Reply to the user in Spanish (voseo), brief and precise.
- Before large changes, show the plan and wait for approval.
- Do not touch what was not requested. If something about AutoHotkey or Windows is uncertain, say so.
- Do not run the script, `pnputil`, `schtasks`, or modify the registry: the user runs the tests and shares the log.
- Versioning MAJOR.MINOR.PATCH: update the header history, `static version`, and `;@Ahk2Exe-SetVersion`.
- Keep `MonitorRescanner.ahk` as UTF-8 with BOM and CRLF line endings.
- New strings: built-in `EN` Map and Spanish `.lang` file (`MonitorRescanner.es.lang`) using `T()` with fallback.

## Do not break (tested on real hardware)
- Success = expected monitor count AND one (non-excluded) monitor at the target resolution with at least `MinResolutions` modes.
  Current resolution alone is not enough. The ID (`Default_Monitor`) is not a success criterion.
- DPI: use `SetThreadDpiAwarenessContext(-4)` only while reading monitors and restore in `try`/`finally`.
- Wrap `MonitorGet` with a `try` per monitor.
- Do not test detection by changing resolution.
- `ScanPnP` task: `ONEVENT` with a nonexistent `EventID`, `/rl HIGHEST`, `conhost.exe --headless pnputil.exe /scan-devices`.
  User confirmation first and a single UAC prompt; removed with `--uninstall`.
- Single instance via mutex, not `#SingleInstance Force`.
- With all monitors present, wait `GraceMs` before rescanning; if the count drops, rescan right away.
- Never rescan a healthy state. Cap attempts per episode and avoid loops from `WM_DISPLAYCHANGE`.
- INI in plain ANSI without accents (`IniRead` does not support UTF-8).
