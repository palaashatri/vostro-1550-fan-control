# Vostro 1550 Fan Control

## Build / Run / Install

Requires Windows 10/11 x64 and administrator rights; Secure Boot must be off (test signing). Building the driver needs Visual Studio 2022 Build Tools with MSVC and a matching Windows SDK and WDK.

Install the release package (elevated PowerShell, after extracting the zip from the Releases page):

```powershell
powershell -ExecutionPolicy Bypass -File installer\install.ps1
```

Reboot once (enables test signing; the driver starts automatically afterwards), then launch the tray app:

```
app\start-tray.cmd
```

Build and install the driver from source:

```powershell
# 1. build the driver (needs WDK + MSVC Build Tools)
powershell -ExecutionPolicy Bypass -File driver\build.ps1

# 2. install it (test-signs, enables test signing, registers the service)
powershell -ExecutionPolicy Bypass -File driver\install-driver.ps1

# 3. reboot, then start the driver
sc.exe start ecaccess
```

## License

MIT. See [LICENSE](LICENSE).
