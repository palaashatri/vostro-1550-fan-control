# Changelog

## v0.1.0

- Initial release.
- `ecaccess.sys`: minimal WDM driver exposing ACPI Embedded Controller read/write IOCTLs.
- `ec-discovery.ps1`: read-only EC register discovery under CPU load.
- `EcFanControl.ps1`: tray app with fan slider popup and full dashboard (sensors, EC grid),
  85 C safety guard and automatic fan restore on exit.
- Installer, uninstaller and release packaging scripts.
- GitLab and GitHub release pipelines.
