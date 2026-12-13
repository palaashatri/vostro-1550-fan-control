# Vostro 1550 Fan Control

Low-level fan control for the Dell Vostro 1550 (and similar laptops with an ACPI Embedded
Controller), built around a minimal Windows kernel driver, a read-only EC discovery tool
and a tray application.

> **Warning**
> This project writes to the laptop's Embedded Controller. Wrong writes can hang the
> machine or stop the fan. Use it only on a machine you can afford to experiment with,
> keep the 85 C safety guard enabled, and only write registers you identified with the
> read-only discovery tool first.

## Why a kernel driver?

Windows does not expose the ACPI Embedded Controller to user mode. `ecaccess.sys` is a
minimal WDM driver that implements the standard EC handshake (IBF/OBF with timeouts) on
I/O ports `0x62`/`0x66` and exposes exactly two IOCTLs on `\\.\EcAccess`:

| IOCTL | Input | Output |
|---|---|---|
| `IOCTL_EC_READ` | 1 byte EC offset | 1 byte value |
| `IOCTL_EC_WRITE` | 2 bytes `{ offset, value }` | - |

All fan logic, safety limits and discovery live in user mode - a bug there shows an
error dialog instead of a blue screen.

## Features

- **Read-only discovery** (`app/ec-discovery.ps1`): dumps all 256 EC registers under CPU
  load and reports which offsets change - the candidates for CPU temperature and fan tach.
- **Tray app** (`app/EcFanControl.ps1`):
  - single click on the tray icon: quick fan slider popup (0-100 %)
  - double click or "More...": full dashboard with sensors, fan duty and a live EC RAM grid
  - watchdog: restores automatic EC fan control when the app exits or the CPU reaches 85 C
- **Test-signing install**: no purchased driver certificate required.

## Requirements

- Windows 10/11 x64, administrator rights
- Secure Boot **off** (test signing cannot be enabled with Secure Boot on)
- To build: Visual Studio 2022 Build Tools with MSVC + a matching Windows SDK and WDK
- One reboot after the first driver install (test signing)

## Quick start (release package)

1. Download `vostro-fan-control-v*.zip` from the Releases page and extract it.
2. Open an **elevated** PowerShell in the extracted folder:
   ```powershell
   powershell -ExecutionPolicy Bypass -File installer\install.ps1
   ```
3. **Reboot** (enables test signing). The driver starts automatically afterwards.
4. Run the read-only discovery (elevated):
   ```powershell
   powershell -ExecutionPolicy Bypass -File app\ec-discovery.ps1 -Seconds 60
   ```
5. Put the identified offsets into `app\fan-config.json` (see below).
6. Launch the tray app:
   ```
   app\start-tray.cmd
   ```

`install.ps1` copies the app to `C:\Program Files\ECFanControl`, registers the driver
service, creates a Start Menu shortcut and - unless `-NoAutostart` is given - an elevated
scheduled task that starts the tray app at logon.

### Installer options

| Option | Meaning |
|---|---|
| `-InstallDir <path>` | Target directory (default `C:\Program Files\ECFanControl`) |
| `-NoAutostart` | Do not create the logon scheduled task |
| `-NoLaunch` | Do not start the tray app after installing |

## Build from source

```powershell
# 1. build the driver (needs WDK + MSVC Build Tools)
powershell -ExecutionPolicy Bypass -File driver\build.ps1

# 2. install it (test-signs, enables test signing, registers the service)
powershell -ExecutionPolicy Bypass -File driver\install-driver.ps1

# 3. reboot, then start the driver
sc.exe start ecaccess
```

Or install everything (driver + app + autostart) with the release installer:

```powershell
powershell -ExecutionPolicy Bypass -File installer\install.ps1
```

### Register map discovered on the Vostro 1550

Identified with `ec-acpi.ps1`, `ec-discovery.ps1` and `ec-watch.ps1`:

| Offset | Meaning | Evidence |
|---|---|---|
| `0xA8` | CPU temperature (deg C) | 62-65 idle, 80-84 under load, decays after |
| `0x94` / `0x95` | Fan tach indicator (inverse of speed) | drops when the fan spins up |
| `0xAE` | Thermal controller output | firmware-managed; writes are overwritten immediately |
| `0xF0`-`0xFF` | EC firmware ID string | `0W.DVHR.00.17` |

The DSDT has no `EmbeddedControl` OperationRegion - all firmware EC access goes
through a BIOS SMM mailbox (port `0xB2` + memory buffer), and the fan curve runs
inside the EC/SMM firmware. Direct EC-register fan override would need the EC
"manual mode" register, which has not been identified on this model yet (a
12-minute idle/cooldown capture never actually cooled the machine - CPU stayed
at 76-80 °C - so that experiment is still open; see `docs/research.md`).

### Dell SMBIOS tokens (preferred backend)

The same DSDT implements the official Dell SMBIOS WMI token interface:
ACPI device `AMW0` (`PNP0C14`) with `_WDG` GUIDs `8D9DDCBC-...` (BDat data
block) and `A80593CE-...` (BFn method `DoBFn`), routed
`WMBA -> PHWM ("QSET") -> SMI 0x0D`. This is the interface used by
[libsmbios](https://github.com/dell/libsmbios) and DellFanManagement, and it
exposes fan tokens (`0x02FD` override enable, `0x0332`-`0x0335`/`0x0405`
speed levels, `0xF600` fan RPM).

Verify it on this machine (elevated, read-only):

```powershell
powershell -ExecutionPolicy Bypass -File app\dell-token-probe.ps1
```

If the tokens read back, the tray app (`Backend: auto`, the default) uses
them automatically: the 0-100 slider snaps to the nearest BIOS fan level,
"Auto" restores BIOS control, and the 85 °C guard still applies. The EC
register backend remains as a fallback. Full analysis: `docs/research.md`
and the consolidated `docs/EC-DISCOVERY.md` (EC identification, MMIO/mailbox
protocol, SMM dispatch, thermal tables, artifact index).

> **Result for BIOS A06 (verified by static RE of the SMM module):** token
> reads work with selector 0, but this BIOS implements **no libsmbios fan
> tokens** — its token service exposes 16 Setup-variable bitfields and 4
> special tokens, none of which controls the fan (all write-tested), and
> EC RAM contains no writable fan setpoint either. The tray app therefore
> runs as a monitor on this machine (slider disabled by design, via the
> safety guard in `DellSmi.ps1`).

## Usage

### Discovery

`app\ec-discovery.ps1` never writes to the EC. It:

1. dumps the full 256-byte EC RAM,
2. starts CPU load,
3. samples every second,
4. reports every offset that changed, with min/max values,
5. saves all samples to `app\discovery\ec-samples-*.csv`.

Temperature registers usually track the ACPI temperature shown at the top; fan tach
registers change slower and only when the fan spins up.

### Tray app

- **Single click** - popup with the fan slider (0-100 %), Auto and More...
- **Double click** - full dashboard: ACPI/EC temperatures, fan RPM, current duty and a
  live EC RAM grid (changed bytes highlighted).
- **Right click** - menu: dashboard, automatic fan, exit.
- Closing the app (or the 85 C guard triggering) returns the fan to EC automatic control.

### Configuration - `app\fan-config.json`

Created with empty values on first run. Fill it with the offsets found during discovery:

| Key | Meaning |
|---|---|
| `FanDutyOffset` | EC offset holding the fan duty value |
| `FanModeOffset` | EC offset switching between manual and automatic fan control |
| `ModeManualValue` | Value written to `FanModeOffset` for manual mode |
| `ModeAutoValue` | Value written to `FanModeOffset` for automatic mode |
| `DutyMax` | Duty value that corresponds to 100 % (default 255) |
| `MinPercent` | Safety floor for the slider (default 20) |
| `TempOffset` | EC CPU temperature register (degrees C) |
| `FanRpmLowOffset` / `FanRpmHighOffset` | Fan tach registers (low/high byte, optional) |

Until `FanDutyOffset` is set the slider stays disabled - the app is read-only.

### Uninstall

```powershell
powershell -ExecutionPolicy Bypass -File installer\uninstall.ps1
```

Stops and deletes the driver service, removes the app, the scheduled task and the test
certificate, and turns test signing off again (use `-KeepTestSigning` to keep it).

## Repository layout

```
driver/ecaccess.c            kernel driver (WDM, EC port I/O)
driver/build.ps1             builds ecaccess.sys with WDK + MSVC
driver/install-driver.ps1     test-sign + register the driver service (dev)
app/EcAccess.ps1             P/Invoke helpers for \\.\EcAccess
app/ec-discovery.ps1         read-only EC register discovery
app/ec-watch.ps1             read-only high-resolution watch of selected registers
app/ec-acpi.ps1              dumps ACPI tables + EC field map from the DSDT/SSDT
app/ec-write-probe.ps1        guarded single-register write experiment (auto-restore)
app/EcFanControl.ps1         tray app (popup + dashboard)
app/start-tray.cmd           elevated launcher
installer/install.ps1        full installer
installer/uninstall.ps1      uninstaller
installer/package.ps1        builds dist/vostro-fan-control-<version>.zip
ci/lint.ps1                  PowerShell syntax check used by the pipelines
.gitlab-ci.yml               GitLab pipeline: lint -> package -> release
.github/workflows/release.yml GitHub Actions release on tag push
```

## CI / Releases

Releases are produced from tags (`v*`):

- **GitLab** (`.gitlab-ci.yml`): lint, package and a `release` job that attaches the
  installer zip. Requires a Windows runner with PowerShell (and WDK/MSVC for driver builds).
- **GitHub** (`.github/workflows/release.yml`): runs on `windows-latest`, packages the
  installer zip and creates the GitHub release on tag push.

Locally:

```powershell
powershell -ExecutionPolicy Bypass -File installer\package.ps1 -Version v0.1.0
```

The zip is written to `dist\`.

## Troubleshooting

| Problem | Fix |
|---|---|
| `Cannot open \\.\EcAccess` | Driver not running (`sc.exe start ecaccess`) or PowerShell not elevated |
| Driver fails to start with code 577 / signature error | Test signing not active - reboot after install; check `bcdedit` shows `testsigning Yes` |
| `bcdedit` refuses to enable test signing | Secure Boot is on - disable it in the BIOS |
| Slider disabled | `FanDutyOffset` not set in `app\fan-config.json` - run discovery first |
| Fan stays at one speed after a wrong write | Reboot; the EC resets to automatic control |

## Disclaimer

This project is for experimentation and education. It is not affiliated with Dell.
Writing to the Embedded Controller can damage hardware or firmware - use at your own risk.
