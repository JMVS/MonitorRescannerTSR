# MonitorRescannerTSR

A small Windows tray utility that recovers a monitor Windows fails to detect properly, by running a device scan (`pnputil /scan-devices`). Written in AutoHotkey v2.

## The problem
Sometimes a monitor comes up as a generic device: Windows reports the right resolution but offers only a few display modes. Rescanning devices usually fixes it. MonitorRescannerTSR detects that state and rescans for you.

## Features
- Tray icon: scan now, pause/resume, settings, log, about.
- Checks periodically, after resume from sleep and on display changes.
- Limited retries, so your screens don't keep flickering.
- English (default) and Spanish interface.

## Requirements
- Windows 10 or 11
- [AutoHotkey v2](https://www.autohotkey.com/)
- Administrator permission, once

## Getting started
1. Download `MonitorRescanner.ahk` (and `MonitorRescanner.es.lang` if you want Spanish) into the same folder.
2. Run the script. On first run it asks to create the `ScanPnP` scheduled task.
3. Open the tray settings and set your **expected monitors** and **target resolution**. The defaults (3 monitors, 1366x768) match the author's setup.
4. For Spanish, set the language to `es` in the settings.

## Why administrator permission?
`pnputil /scan-devices` needs elevation. To avoid a UAC prompt on every scan, the script creates an on-demand scheduled task named `ScanPnP` that runs with highest privileges and only executes that command.

## Command line

| Parameter | Action |
|---|---|
| (none) | Stay in the tray |
| `--once` | Check once, recover if needed |
| `--force` | Scan even if everything looks fine |
| `--list` | List monitors, IDs and number of modes |
| `--uninstall` | Remove the scheduled task and the startup entry |
| `--version`, `--help` | Version and help |

## Upgrading from 1.x
Version `2.0.0` is not compatible with 1.x command-line flags or INI files. Delete your old `MonitorRescanner.ini` so a new one is generated, and use `--once`, `--list`, and `--uninstall`.

## Files
- Settings: `MonitorRescanner.ini`, next to the script.
- Log: `%TEMP%\MonitorRescanner.log`

## Uninstall
Run `MonitorRescanner.ahk --uninstall`, then delete the folder.

## Disclaimer
Tested only on the author's hardware. Use at your own risk.

## License
[MIT](LICENSE)
