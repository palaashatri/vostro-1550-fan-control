# Vostro 1550 Fan Control

Low-level fan control for the Dell Vostro 1550 (and similar laptops with an ACPI Embedded Controller), built around a minimal Windows kernel driver, a read-only EC discovery tool and a tray application.

> **Warning:** This project writes to the laptop's Embedded Controller. Wrong writes can hang the machine or stop the fan. Use it only on a machine you can afford to experiment with, keep the 85 °C safety guard enabled, and only write registers you identified with the read-only discovery tool first.

## Features

- **Read-only discovery** (`app/ec-discovery.ps1`): dumps all 256 EC registers under CPU load and reports which offsets change - the candidates for CPU temperature and fan tach.
- **Tray app** (`app/EcFanControl.ps1`): single click opens a fan slider popup (0-100 %), double click a full dashboard with sensors, fan duty and a live EC RAM grid, plus a watchdog that restores automatic EC fan control when the app exits or the CPU reaches 85 °C.
- **Minimal kernel driver** (`ecaccess.sys`): a WDM driver implementing the standard EC handshake with exactly two IOCTLs (read/write one byte); all fan logic, safety limits and discovery stay in user mode.
- **Test-signing install**: no purchased driver certificate required.

## Requirements

- Windows 10/11 x64, administrator rights
- Secure Boot **off** (test signing cannot be enabled with Secure Boot on)
- To build: Visual Studio 2022 Build Tools with MSVC plus a matching Windows SDK and WDK
- One reboot after the first driver install

## Install

Download `vostro-fan-control-v*.zip` from the Releases page, extract it, and open an **elevated** PowerShell in the extracted folder:

```powershell
powershell -ExecutionPolicy Bypass -File installer\install.ps1
```

**Reboot** (enables test signing; the driver starts automatically afterwards), then launch the tray app:

```
app\start-tray.cmd
```

The installer accepts `-InstallDir <path>`, `-NoAutostart` and `-NoLaunch`.

## Build from source

```powershell
# 1. build the driver (needs WDK + MSVC Build Tools)
powershell -ExecutionPolicy Bypass -File driver\build.ps1

# 2. install it (test-signs, enables test signing, registers the service)
powershell -ExecutionPolicy Bypass -File driver\install-driver.ps1

# 3. reboot, then start the driver
sc.exe start ecaccess
```

## Usage

1. Run the read-only discovery (elevated) to find the temperature and fan registers:
   ```powershell
   powershell -ExecutionPolicy Bypass -File app\ec-discovery.ps1 -Seconds 60
   ```
2. Put the identified offsets into `app\fan-config.json` (`FanDutyOffset`, `FanModeOffset`, `TempOffset`, ...). Until `FanDutyOffset` is set the slider stays disabled and the app is read-only.
3. Launch `app\start-tray.cmd`: single click for the slider, double click for the dashboard, right click for the menu.

Uninstall with `installer\uninstall.ps1` (stops and deletes the driver service, removes the app, scheduled task and test certificate, and turns test signing off again).

## License

MIT. See [LICENSE](LICENSE).
