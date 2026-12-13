# Research notes: fan control on the Dell Vostro 1550

Machine: Dell Vostro 1550 (P18F), BIOS A06 (Phoenix SecureCore Tiano),
Intel Core i3-2350M, Windows 10 Enterprise LTSC 21H2.

## 1. Platform identification

- No ACPI Embedded Controller device exists: there is no `PNP0C09` device in
  the DSDT or in PnP, and no `OperationRegion (..., EmbeddedControl, ...)`.
  Windows therefore never touches the EC; BIOS accesses it from SMM.
- The EC chip itself sits on LPC I/O ports `0x62`/`0x66` and answers the
  standard ACPI EC handshake (our `ecaccess.sys` driver proves this). EC RAM
  is 256 bytes; bytes `0xF0`-`0xFF` hold the firmware ID `0W.DVHR.00.17`.
- `MS_SystemInformation` WMI reports EC firmware 0.6, BIOS A06.
- Firmware-to-OS thermal access is via SMM: DSDT methods `GINT`/`GINF` use a
  byte-upload/download SMM mailbox (commands `0x7B`/`0x7C`/`0x79`/`0x7D` to
  port `0xB2`, data byte in the `SMIB` field of the EXBU SystemMemory region
  at `0xDAFE7F98`). Direct byte commands seen in the DSDT: `0x84` (lid),
  `0x89`, `0x98` (power/AC status), `0x46`, `0xEE`, `0x7A`, `0x8A`, `0x9A`.
- A second SMM path is the `ESWI`/`QSET` mailbox in the same EXBU region
  (`WCMD`/`WDID`/`WBUF`, trigger `SMII = 0xEC` or `0x0D`).

## 2. EC register map (empirical, this machine)

Method: `ec-discovery.ps1` (full dumps under load) + `ec-watch.ps1`
(250-500 ms sampling of the `0x90`-`0xAF` bank through idle/load/cool phases),
317 combined samples.

| Offset | Meaning | Evidence |
|---|---|---|
| `0xA8` | CPU temperature °C | 62-65 idle, 84 under load, decays after; matches ACPI thermal zone |
| `0x94` / `0x95` | Fan tach period (inverse speed) | 121-128 idle → 102 under load; corr(temp) ≈ -0.68 |
| `0xAE` | Thermal controller output (firmware fan effort) | 13-31, corr(temp) = +0.60; **writes are overwritten by firmware within ~1 s** (proven with `ec-write-probe.ps1`: write 29 → read back 28/27, restore readback differs) |
| `0xA9` | Slow thermal quantity | 49-57, corr(temp) = +0.39 |
| `0xA0` | Slow thermal/status quantity | 131-134, corr(temp) = +0.55 |
| `0xF0`-`0xFF` | EC firmware ID string | `0W.DVHR.00.17` |

Registers `0xA1`-`0xA7` read `0x80` constantly (likely battery/SMBus mirror
block, not fan control). No register in EC RAM behaves like a writable fan
duty setpoint or a manual/auto mode flag.

### Failed experiments

- **Hot/cold diff capture (12 min idle, Balanced + passive cooling):**
  inconclusive. The CPU never cooled (76 °C → 80 °C) because the machine was
  kept busy during the window; tach (`0x94/0x95` = 102) and `0xAE` (26) were
  identical in both dumps, so no fan-state contrast was captured. The watch
  CSVs (idle vs load) remain the reliable contrast dataset.
- **Direct write to `0xAE`:** works electrically but the EC firmware loop
  rewrites it immediately. `0xAE` is an output mirror, not a setpoint.
  Consistency-mode re-writing (our tray app's EC fallback) fights the
  firmware every 700 ms and is not a clean solution.

### Comparison with sibling models

Dolnor's Vostro 3450 / Inspiron N4110 work (Phoenix SCT + ITE IT8518E) uses
a completely different map: temps at `0x55`-`0x5B`, fan mode at `0x60`
(`0x40` = auto bit), level at `0x63`, RPM word at `0x68/0x69`. On the 1550
those offsets are zero/constant, so that map does **not** transfer. The
3450 also only has discrete fan levels (~3700/4700 RPM), not arbitrary duty.

## 3. Dell SMBIOS token interface (the promising path)

The DSDT implements the standard Dell SMBIOS-over-WMI protocol:

- ACPI device `AMW0`, `_HID = "PNP0C14"`, `_UID = 0`
  (PnP instance `ACPI\PNP0C14\0`).
- `_WDG` GUIDs: `8D9DDCBC-A997-11DA-B012-B622A1EF5492` (BDat, data block),
  `A80593CE-A997-11DA-B012-B622A1EF5492` (BFn, method `DoBFn`, flags=2),
  `9DBB5994-...` (query block), `A3776CE0-...`, plus the MOF GUID.
- Query `WQAA` returns the Dell header (`"DELL"`, `" WMI"`, version 1,
  buffer size `0x1000`).
- Method `WMBA` extracts a length from the buffer (`WBUF + 0x2C <= 0x1000`)
  and calls `PHWM`, which sets `WCMD = "QSET"`, `WDID`, `WBUF` in the EXBU
  SMM mailbox and triggers `SMII = 0x0D`; the (possibly modified) 4096-byte
  `WBUF` is returned. This is exactly the transport libsmbios /
  dell-smbios and DellFanManagement use.

### Token protocol (from libsmbios `token_list.csv` + DellFanManagement)

36-byte struct: `Class u16, Selector u16, Input1..4 u32, Output1..4 u32`.
Class 0 = token read (Input1 = token; Output1 = status, Output2 = current,
Output3 = value-to-set). Class 1 = token write (Input1 = token,
Input2 = value). Selector 0 = standard, 2 = AC-only.

Fan tokens:

| Token | Meaning |
|---|---|
| `0x02FD` | FanControlOverrideEnable (disable automatic control) |
| `0x02FE` | FanControlOverrideDisable (re-enable automatic control) |
| `0x0332` | FanSpeedAuto |
| `0x0333` | FanSpeedHigh (named) |
| `0x0334` | FanSpeedMedium (named) |
| `0x0335` | FanSpeedLow (named) |
| `0x0405` | FanSpeedMediumHigh (named) |
| `0x0406` | FanSpeedMediumLow (named) |
| `0xF600` / `0xF610` | Fan1 / Fan2 RPM read |

Caveat (documented in DellFanManagement): observed speeds do not match the
token names on all models. Their empirically tested mapping is
Off→`0x0405`, Low→`0x0334`, Medium→`0x0333`, High→`0x0335`, and auto-restore
is `FanSpeedAuto` + `FanControlOverrideDisable`. Our slider uses that
mapping (`app/DellSmi.ps1`, `$FanPercentToToken`) and snaps to the nearest
level; each level should be verified on this machine by watching EC tach
`0x94/0x95` after setting it.

### Status on this machine

- WMI classes `BDat`, `BFn` (method `DoBFn`), `QDat` all exist in
  `root/wmi`. Enumerating `BFn` instances requires elevation
  ("Access denied" non-elevated).
- **Transport works** (elevated probe, 2026-12-13): `DoBFn` executes and
  returns a full buffer, but only with a **4096-byte** buffer (this BIOS
  reports `0x1000` in `WQAA`; a 32768-byte buffer is rejected with
  `WBEM_E_INVALID_PARAMETER`). PowerShell's `System.Management` adapter
  mangles the embedded instance, so `DellSmi.ps1` now does the call through
  a small embedded C# helper (same pattern as DellFanManagement).
- **All ten fan/sensor tokens read back status −1** (`0xFFFFFFFF`):
  `0x02FD`, `0x02FE`, `0x0332`-`0x0335`, `0x0405`, `0x0406`, `0xF600`,
  `0xF610` (class 0, selector 0). Either this BIOS build (A06) does not
  implement token reads, or it expects different class/selector values.
  A discriminator probe (LCD token `0x007D` as control, selectors 0-3,
  class 2, Info class 17) is prepared and pending an elevated run.
- `app/DellSmi.ps1` implements the full client (read/write tokens, fan
  level set, auto restore, RPM read) and `EcFanControl.ps1` auto-detects it
  (`Backend: auto`): if a token read ever succeeds, the slider drives BIOS
  fan levels; otherwise it falls back to the EC register backend (currently
  unmapped on this model, slider stays disabled - by design, no blind writes).

### Static RE findings (OememSmiCore SMM module, BIOS A06 capsule)

Method (per the `reverse-engineer-anything` skill): downloaded the official
`1550A06.EXE` capsule (SHA-256 verified against Dell's published value),
extracted the AMI UCP payload with platomav BIOSUtilities (`BIOS_00.bin`,
4 MiB SPI image), parsed firmware volumes with UEFIExtract, carved the
`OememSmiCore` FFS file (ROM offset `0x3024A0`) that UEFIExtract had not
dumped, Tiano-decompressed its PE32 section, and disassembled with Capstone.

Findings:

- SMI `0x0D` dispatcher (in `OememSmiCore`): checks mailbox signature
  (`cmp dword [rax+1], 'QSET'`), copies the 36-byte SmiObject out of the
  EXBU mailbox, and dispatches via a 12-byte-entry table at RVA `0x12AB0`:
  `{u16 class, u16 selector, u64 handler}`; no match → Output1 = −2.
  Relevant entries: class0/sel0 → `0x1DA8` (read), class1/sel0 → `0x1EC8`
  (write), class0/sel1+sel2 → `0x51E0`, class1/sel1 → `0x5228`,
  class1/sel2 → `0x541C`, class0/sel3 → `0x2D58` (zeroes outputs).
- **Sel0 read handler (`0x1DA8`) bounds-checks**: Input1 is a small token
  *index*; `index < 16` reads bank-table entry `index` (table at RVA
  `0x128B0`, 32-byte entries `{ptr, ptr, storageOffset, mask, min, max}`
  pointing into the Setup variable), returns Output2=value, Output3=min,
  Output4=max. Index ≥ 16 falls to special handler `0x1B1C`.
- **Write handlers (`0x1EC8`, `0x5228`, `0x541C`) do NOT bounds-check**:
  `entry = table + (Input1 << 5)`. Passing a libsmbios token ID such as
  `0x02FD` reads entry #765 — out of bounds in SMM. **This is the freeze
  root cause** (see below).
- Sel1/sel2 read handler (`0x51E0`) is not a token read at all: for
  Input1 low byte `0x10`–`0x12` it returns 1/1, otherwise it returns a
  constant-ish byte from a helper with Output4 = 15. (Our sel1/sel2 reads
  returning `O1=0, O2=15, O4=15` for every token were this handler.)
- Special tokens `0x8000`–`0x8003` (Input1 low word, key `0x18000`+n):
  read handler `0x1B1C` / write handler `0x1C38`. `0x8000` reads/writes an
  NVRAM byte via accessor `0x5BE0/0x5E50` index `0x14` (max 3, write has a
  precondition bit check); `0x8003` same at index 6 (max 1);
  `0x8001`/`0x8002` go through subcall `0x4984` (struct `{0x11, 9, mode}`).
- Generic fallthrough handler (`0x9F7C` read / `0xA0B4` write) handles
  key `0x10000` (Input1=0: CMOS port 0x70/0x71 nibble games) and
  `0x18005` (Input1=0x8005: reads the module's own UEFI variable).
- **Libsmbios fan tokens (`0x02FD`, `0x0332`–`0x0335`, `0x0405`, `0xF600`)
  are not implemented by this BIOS** (reads return −1 via the fallthrough).
- Live token reads (class0 sel0) for indices 0–15 and specials
  `0x8000`–`0x8003` all succeed and match the static tables. 14/16 bank
  tokens match Setup-variable defaults at their storage offsets
  (indices 0 and 2 differ from defaults). Candidate multi-value tokens
  for empirical fan tests: index 13 (3-bit, cur 4/5), index 0 (cur 15/15),
  index 2 (cur 0/2), index 8 (cur 0/240), special `0x8000` (cur 1/3).
  Index 13 write test: applied and restored cleanly, tach unchanged —
  not (immediately) a fan token. Remaining candidates were tested with
  `app/dell-token-candidates.ps1` (2026-12-13): special `0x8000` write
  rejected by its handler precondition (readback unchanged); indices
  0 (15→0), 2 (0→2), 8 (0→128) all applied and restored cleanly with
  tach pinned at 122/122 throughout. **Conclusion: no token in this
  BIOS's token service controls the fan.** The 16 bank tokens are Setup
  bitfields; libsmbios fan tokens are unimplemented.
- **EC cold/hot hunt (unattended capture, machine untouched):** clean
  fan-state contrast achieved (tach 102 hot vs 140 cold). Registers
  differing beyond known temp/tach/AE: `0x7E` (0/0/64 across three dumps),
  `0x8B` (3/1/6), `0xC0`/`0xC3`/`0xCC`/`0xE5` (each mirrors the then-current
  CPU temp in exactly one dump — event snapshots), `0x4D`/`0x9F` one-offs,
  `0xA0` (slow thermal). Guarded write-probes: `0x7E` (write 0x40) and
  `0x8B` (write 0) are both immediately overwritten by firmware and do not
  affect tach — `0x8B` is a free-running counter. **Conclusion: EC RAM
  exposes no writable fan setpoint or mode register on this machine.**
  All candidates are firmware-owned mirrors/counters/snapshots.
  A second full sweep with EC-auto **disabled via SMI** (`0x34A3` engaged,
  `0x35A3` restored in `finally`) also found nothing: the single hit
  (`0x93`) retested as thermal-drift false positive (firmware clamps it
  to `0x14`; tach merely followed the cooling curve). Manual mode does
  not unmask any setpoint register.
- **SX11 buffer-mailbox service** (SMI byte commands `0x7B`/`0x7C`/`0x79`/`0x7D`):
  all subcommands used by this DSDT were enumerated from the disassembled
  AML — `0x04`/`0x12` (temperature reads, `GINT`/`GINF`), `0x06` (sleep-state
  notification, `PSW`), `0x08` (display state, `DSS`), `0x0A` (OS/driver
  info), `0x19`+arg (backlight level query), `0x1C` (power/AC status word,
  `ECG1`). None is a fan/EC-write service. A dump-wide search for the
  handler module (registration immediates, `cmp al,imm8` clusters, token
  tables) found no candidate beyond chance-level hits; the OememSmiCore
  dispatcher that handles the QSET mailbox is the only Dell SMM service
  this BIOS exposes to the OS.

- **Legacy i8k SMM interface (found in OememSmiCore dispatch table):**
  15-byte entries `{u8 prefix, u32 cmd (0x??A3), u16 sub, u64 handler}` at
  RVA `0x130AD`, dispatched by an SW-SMI handler registered for `0xA2`/`0xA3`.
  Live tests via a new driver IOCTL (preset EAX/EBX/ECX/EDX, imm8
  `OUT 0xB2, AL` — the DX form clobbers EDX and must not be used):
  temperature read `0x10A3` returns the exact EC temp in EAX; disable
  `0x34A3` / enable `0x35A3` engage/release manual mode; set-fan `0x02A3`
  returns live RPM (~4750) but **never changes fan speed for any argument
  encoding** (EBX/ECX/EDX bytes 0–2 all tested under load with EC-auto
  disabled). Static analysis shows why: the handler snapshots the
  registers, runs an EC MMIO transaction (cmd `0xFA`, mode byte) that
  copies the window in/out, but never writes the level into the
  transaction window — effectively a stub.
- **EC MMIO window (`0xFE801001`, mapped in driver):** direct pokes and
  full transaction replication (cmd `0xFA` + mode 4, status poll at
  `+0x4E` — EC accepts every transaction, `0x55` seen) at every offset
  `0x01`–`0x7E`, in both auto and manual modes: zero tach response.
  The window's live area is only `0x00`–`0x1F`; the rest reads `0x00`/`0xFF`.

- **i8k correction + EC firmware (subagent findings, `research/report-*.txt`):**
  `0x02A3` is GET_SPEED; **SET_FAN is `0x01A3`** (handler `0xD244`), level
  forwarded in EDX via EC cmd `0x2E`. Live: `0x34A3`+`0x01A3` reliably latches
  the fan **off** (tach 255) for every EBX/ECX/EDX encoding tested, and
  `0x35A3` restores auto — manual mode engages, but no non-zero duty is
  reachable: the handler never writes a level into the EC transaction
  window (proven instruction-level), direct MMIO preloads at every offset
  `0x01`–`0x7E` with replicated transactions are inert, and post-latch
  EC `0xAE` writes are ignored. EC firmware (`ec-candidate.bin`, Insyde
  KBC `0W.DVHR.00.17`, 8051, banked/table-driven) computes duty from
  internal ROM thermal tables; no host-writable duty/mode field exists
  in any searchable form. Full reports: `research/report-ec-fw.txt`,
  `report-ec-locate.txt`, `report-i8k-handler.txt`, `report-missed-surfaces.txt`.

### Final conclusion

Four independent control surfaces were investigated exhaustively:
(1) Dell SMBIOS tokens — implemented, but contain **no fan token** on
BIOS A06 (16 Setup bitfields + 4 specials, all tested); (2) raw EC
registers — **no writable setpoint/mode register exists** (every
candidate is a firmware-owned mirror/counter/snapshot, proven by
cold/hot capture + guarded write-probes + a ~200-offset sweep);
(3) SX11 mailbox subcommands — info/status only; (4) legacy i8k SMM —
interface works (temp reads exact, manual-mode engage/release succeed,
set-fan latches manual-off). **Breakthrough (direct MMIO):** issuing
the EC transaction ourselves — cmd `0xFA` sync (mode 4), then cmd
`0x2E` mode 1 with window[3]=fan#, window[4]=state — sets real fan
speeds (tach plateaus: state0=off/255, state3=slow/197, state1=mid/163,
state2=high/69–102; states ≥4 map to slow). The SMI handler fails only
because it writes the state bytes after its FA transaction latches
duty 0; the direct sequence latches correctly and persists. The tray
app's `ecmmio` backend uses exactly this, snapping the 0–100 slider to
the four states, with the 85 °C EC-temp guard restoring auto.
**Fan speed can be overridden from the OS on this machine** — at
fan-profile granularity (off/slow/mid/high), not continuous duty.
Level codes 128/130/131 (direct-duty/RPM forms in the EC wrapper) latch
max fan regardless of the value byte, and the EC firmware computes its
auto duty from internal ROM thermal tables (CR16/EC firmware RE in
`research/report-ec-fw.txt`, `report-ec-tables.txt`); no continuous
host duty path was found despite exhaustive probing. The tray app therefore remains a
monitor (EC temperature, tach, live EC grid) with the slider disabled
by design. `DellSmi.ps1` retains the libsmbios-token implementation
(with the bounds-check guard) for other BIOSes that do implement
fan tokens.

### Freeze incident (token write test, 2026-12-13)

A batched elevated script (18 token reads at selectors 1/2, then token
writes: override-enable `0x02FD`, level `0x0335`, restore auto) hard-froze
the machine (SMM-level hang: screen/mouse dead, forced power-off required).
The log was lost to filesystem cache on the forced reboot. Root cause was
later proven statically: the class-1 write handlers index the token bank
table by raw Input1 with **no bounds check**, so writing libsmbios token
`0x02FD` read entry #765 out of bounds inside SMM and hung it. Post-reboot
the EC/fan are healthy (auto control restored by power cycle) and no
persistent damage was observed.

**Revised protocol:** one SMI call per elevated run, "about to call …"
flushed to disk *before* the call, user present with finger on the power
button. No further token writes until the write semantics (notably what
Input2 must be - reads return Output3 = 0 for every fan token here) are
understood, ideally by static RE of the BIOS SMM module (the
`Speedrunlab/reverse-engineer-anything` skill workflow: binwalk/UEFI
extraction → Ghidra on the SMM handler → token dispatch table).

## 4. Conclusion / next experiments

All planned experiments are complete (see the numbered findings above):
token protocol decoded and bounds-checked, freeze root-caused statically,
EC cold/hot hunt done, SX11 subcommands enumerated, i8k SMM interface
tested live across every register encoding, and the EC MMIO window
probed directly and via replicated transactions. No OS-accessible fan
override exists on this BIOS. Future options, if ever revisited:
reverse-engineer the EC firmware binary itself (8051 code in the SPI
image) to learn how it computes duty and whether any unused command
exists — a multi-day effort with uncertain payoff.
