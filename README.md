# CpuBenchPrep

Prepare any Windows 10/11 PC for a clean CPU benchmark run — closes background apps in the current desktop session, optionally stops noisy services and switches to the High performance power plan, and lets you undo everything with one command.

## Quick start

1. Download or clone this repo.
2. Double-click **`CpuBenchPrep.cmd`** (it asks for UAC so it can close elevated apps).
3. Review the list, type `Y`, wait ~30 s for CPU usage to settle, then start your benchmark.
4. Afterwards, double-click **`Restore.cmd`** if you used `-StopServices` or `-HighPerformance`.

## Usage

```powershell
.\CpuBenchPrep.ps1 -DryRun                      # list what would be closed, change nothing
.\CpuBenchPrep.ps1                              # close apps (asks for confirmation)
.\CpuBenchPrep.ps1 -StopServices -HighPerformance -Keep "obs64,spotify"
.\CpuBenchPrep.ps1 -Restore                     # restart services + previous power plan
```

| Switch | Effect |
|---|---|
| `-DryRun` | Show the plan only |
| `-Force` | Skip the confirmation prompt |
| `-Keep a,b` | Extra process names to keep (no `.exe`, wildcards OK) |
| `-StopServices` | Stop WSearch, SysMain, DiagTrack, wuauserv, UsoSvc, BITS, DoSvc, MapsBroker (if running) |
| `-HighPerformance` | Switch to the High performance power plan |
| `-Restore` | Undo `-StopServices` / `-HighPerformance` from the last run |
| `-CloseMonitors` | Also close HWiNFO, CPU-Z, Afterburner… (kept by default) |
| `-CloseRemoteTools` | Also close RustDesk, AnyDesk, TeamViewer, Parsec… (kept by default) |
| `-NoElevate` | Run without admin (elevated apps are skipped) |
| `-NoPause` | Don't wait for Enter at the end |

## What is never touched

- Windows core, shell, input and driver helpers (anything under `%WINDIR%` except a short "safe to close" list that respawns on demand)
- Benchmark tools (Cinebench, Geekbench, 3DMark, Prime95, y-cruncher, OCCT, AIDA64…)
- Processes of other users / SYSTEM, and services unless you pass `-StopServices`
- The script's own console, and an OpenClaw Gateway plus its child processes if one is running

Nothing is changed permanently: closed apps come back when reopened or after a reboot. Logs and restore state live in `%LOCALAPPDATA%\CpuBenchPrep`.

> ⚠️ Unsaved work in closed apps (browser tabs, documents) will be lost — save first.

## License

MIT
