# EC Discovery — Dell Vostro 1550 (BIOS A06)

Complete record of the Embedded Controller investigation for this machine:
hardware identification, every OS-facing interface, live-verified behavior,
and the working fan-control mechanism used by the tray app.

Primary evidence lives in `research/` (carved binaries, disassembly outputs,
subagent reports, raw experiment logs). This document consolidates it.

## 1. Platform identification

| Item | Value | Evidence |
|---|---|---|
| Machine | Dell Vostro 1550 (P18F), Core i3-2350M, HM67 | DMI |
| BIOS | AMI Aptio, version A06 (14 Jul 2014), capsule `1550A06.EXE` | Dell driver MC1CM, SHA-256 verified |
| EC chip | **Nuvoton NPCE795** (CR16CPlus core) — *not* 8051/ITE | EC firmware RE (`report-ec-mailbox.txt`) |
| EC firmware | Insyde KBC CORE 4.00.06 / OEM 0.02.01, version `0W.DVHR.00.17` | Header `$ML0W.DV.HR$`, checksum verified |
| EC location in ROM | BIOS-region gap `0x180000–0x1B0000`; payload `+0x100..0x16805`, padded to 128 KiB flash image, separate `$TAG` sector | `report-ec-locate.txt` |
| EC carve | `research/ec-candidate.bin` (196,608 B) | SHA-256 `5ed70516…69077` |
| EC RAM ID string | `0W.DVHR.00.17` at EC RAM `0xF0` | Live port reads |

Code layout (from subagent RE): single linear flash stream, PC = file − 0x100
favored; no reset vector in the image (NPCE795 boot ROM jumps to a fixed
address); per-event ~30-byte dispatch-template fragments rather than linear
functions. Entry-point/banking details: `research/report-ec-entry.txt`.

## 2. OS-facing interfaces (all mapped)

### 2.1 EC RAM via LPC ports 0x62/0x66

Our `ecaccess.sys` driver implements the standard EC handshake
(IBF/OBF with spin-waits). No ACPI EC device (`PNP0C09`) exists in the DSDT —
BIOS talks to the EC via SMM, so the bus is ours alone.

Live-verified registers (256-byte RAM):

| Offset | Meaning | Notes |
|---|---|---|
| `0xA8` | CPU temperature °C | 60–84 observed; tracks ACPI zone |
| `0x94` / `0x95` | Fan tach period counters | ~102 max speed, ~122 idle, ~140 slowest, 255 = stopped |
| `0xAE` | Duty mirror (firmware output) | 13–31 observed; writes overwritten immediately |
| `0xA9`, `0xAA`, `0xAC`, `0xA0` | Secondary thermal quantities | slow-moving, temp-correlated |
| `0xC0`, `0xC3`, `0xCC`, `0xE5` | Temp snapshot/event registers | each mirrors current temp in one dump only |
| `0x8B` | Free-running counter | changes constantly |
| `0xF0–0xFF` | Firmware ID string | `0W.DVHR.00.17` |

Exhaustive negative: a ~200-offset guarded write sweep (auto **and** manual
mode) found **no writable setpoint/mode register** in EC RAM.

### 2.2 EC MMIO mailbox window @ phys 0xFE801001

The BIOS SMM handler transacts with the EC through a memory-mapped window
(`research/OememSmiCore_PE32.bin`, transactor VA `0x180011014`):

- `+0x00` command byte (`0xFA` sync / `0x2E` fan service)
- `+0x02` mode byte (FA: 3=auto, 4=manual; 2E: 1=set-fan)
- `+0x03` fan index (2E), `+0x04` state/level code (2E), `+0x05/+0x06` extra (code 131)
- `+0x4E` status: `0x55` busy → `0x00` done (poll)

Live area is `0x00–0x1F`; beyond reads `0x00`/`0xFF`. Our driver maps the
window (`MmMapIoSpace`) behind `IOCTL_EC_MMIO_READ/WRITE`.

### 2.3 SMI 0x0D — Dell QSET mailbox (tokens)

ACPI `AMW0` (`PNP0C14`) WMI bridge: `WMBA → PHWM("QSET") → SMI 0x0D`, 4096-byte
buffer (32768 rejected). Dispatcher table (12-byte entries) at SMM RVA
`0x12AB0`. Token service (class 0/1, selector 0): `Input1` is a small
**index 0–15** into a 32-byte bank table of Setup-variable bitfields
(storage offsets `0x272/0x273/0x276`, `0x30–0x38`, `0xB5`, `0x5A`, `0x2A`,
`0x01`), plus specials `0x8000–0x8003`. **No fan token exists.** Libsmbios
IDs (`0x02FD` etc.) return −1.

⚠️ **Freeze root cause (proven statically):** the token *write* handlers
index that table by raw `Input1` with **no bounds check**. Passing
`0x02FD` reads entry #765 out of bounds inside SMM and hard-froze the
machine. `DellSmi.ps1` now refuses out-of-range writes at the choke point.

### 2.4 Legacy i8k SW-SMI (0xA2/0xA3)

Dispatch table (15-byte entries `{u8 prefix, u32 cmd, u16 sub, u64 handler}`)
at SMM RVA `0x130AD`, handler registered for SW SMI `0xA2`/`0xA3`. Live
via driver `IOCTL_SMM_CALL` (preset EAX/EBX/ECX/EDX, imm8 `OUT 0xB2, AL`;
the DX form clobbers EDX and must not be used):

| EAX | Meaning | Live result |
|---|---|---|
| `0x00A3` | GET_FAN (cached level) | returns handler cache byte |
| `0x01A3` | **SET_FAN** | latches manual duty from EC window (see §2.5) |
| `0x02A3` | GET_SPEED | returns live RPM (~4750 max) |
| `0x03A3` | fan state | EBX=0 OK, EBX=1 → −1 |
| `0x10A3` | temperature | exact (matches EC `0xA8`) |
| `0x34A3` | disable EC auto | engages manual (flag + EC FA mode 4) |
| `0x35A3` | enable EC auto | restores auto |

Handler-level proof (`report-i8k-handler.txt`): SET_FAN snapshots the
registers, runs an FA transaction, then a cmd-`0x2E` transaction writing
`window[3]=EDX.b0`, `window[4]=EDX.b1` — but the level it forwards is
effectively always 0 (snapshot byte sourcing), so SMI set-fan only ever
latches **off**. The working path is §2.5.

### 2.5 Working fan control — direct MMIO cmd 0x2E (implemented in tray)

Sequence (verified live, tach plateaus stable ≥20 s, restore reliable):

1. SMI `0x34A3` — disable EC auto (manual bit set in EC).
2. FA sync transaction: `[+2]=4, [+0]=0xFA`, poll `[+0x4E]` 0x55→0.
3. Write `[+3]=fan# (0)`, `[+4]=state`.
4. Cmd `0x2E` transaction: `[+2]=1, [+0]=0x2E`, poll as above.
5. Restore anytime: SMI `0x35A3`.

State → tach94 plateau (lower = faster):

| window[4] | tach94 | Meaning |
|---|---|---|
| 0 | 255 | Off |
| 3 (and ≥4) | 197 | Slow / quiet |
| 1 | 163 | Mid |
| 2 | 102 idle, 69–82 under load | High / boost |

Level codes 128/130/131 (direct-duty/RPM forms in the EC wrapper,
`report-ec-mailbox.txt` §5.1) latch max fan regardless of value byte —
no continuous duty path was found despite exhaustive probing. EC auto
duty comes from internal ROM thermal tables (`report-ec-tables.txt`:
subsystems A–D at `cand+0x15200+`, no host-writable field).

### 2.6 SX11 mailbox subcommands

DSDT-enumerated subcommands (all info/status): `0x04`/`0x12` temp reads,
`0x06` sleep state, `0x08` display state, `0x0A` OS info, `0x19` backlight,
`0x1C` power status word. No fan/EC-write service.

## 3. Tray integration (`ecmmio` backend)

- `app/EcFanControl.ps1`: slider 0–100 snaps to states
  (0→off, 1–40→slow[3], 41–75→mid[1], 76–100→high[2]); Auto = SMI enable.
- Safety: 85 °C guard on EC temp register (works non-elevated) forces auto.
- Driver service must be running (`ecaccess`, Automatic); tray works
  non-elevated for EC/MMIO/SMI-via-driver paths.

## 4. Performance notes (lag fix)

Profiled root causes: EC byte read 42 ms (driver `KeDelayExecutionThread`
oversleep) × 256 grid reads = 11.5 s UI block per tick; WMI temp query
422 ms/tick. Fixes: spin-wait EC waits (9.5 ms/read), bulk-read IOCTL
(256 B in 207 ms), WMI removed from tick (EC temp authoritative).

## 5. Artifact index

| Path | Contents |
|---|---|
| `research/BIOS_00.bin` | Full 4 MiB SPI ROM from official capsule |
| `research/ec-candidate.bin` | EC firmware carve (196,608 B) |
| `research/OememSmiCore_PE32.bin` | Decompressed SMM token/i8k handler module |
| `research/BIOS_00.bin.report.txt` | UEFIExtract volume report |
| `research/report-*.txt` | Subagent reports: EC locate, entry/banking, mailbox, thermal tables, i8k handler, missed surfaces, Insyde arch |
| `research/*.py`, `*.out` | Disassembly/scanner scripts + outputs |
| `research/logs/` | Raw logs of every live experiment |
| `app/ec-*.ps1`, `app/smm-*.ps1`, `app/dell-*.ps1` | Discovery/probe/test scripts (reproduction) |
| `docs/research.md` | Narrative research log incl. freeze incident |

## 6. Reproduction (short form)

```powershell
# driver (WDK + MSVC Build Tools), then elevated install (signs, registers)
powershell -ExecutionPolicy Bypass -File driver\build.ps1
powershell -ExecutionPolicy Bypass -File driver\install-driver.ps1   # elevated; reboot once
sc.exe start ecaccess

# live probes (see scripts in app/ and logs in research/logs/)
powershell -ExecutionPolicy Bypass -File app\ec-mmio-2e-test.ps1      # state machine demo
powershell -ExecutionPolicy Bypass -File app\smm-i8k-setfan.ps1       # SMI latch-off demo
app\start-tray.cmd                                                    # tray with working slider
```

## 7. Open threads (only remaining unknowns)

- EC entry/banking exact reconstruction (fragment-level disassembly method
  in `report-ec-entry.txt`); NPCE795 boot-ROM entry not in image.
- Wrapper `r0` source for EC level codes 128/130/131 (A7.1 in
  `report-ec-mailbox.txt`) — continuous duty may hide there.
- Auto-loop manual gating upstream of the applier (packed flags `0x10359`).
