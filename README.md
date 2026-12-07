# PurrCore

[![CI](https://github.com/alexandryasukaitisss-cmd/purrcore/actions/workflows/ci.yml/badge.svg)](https://github.com/alexandryasukaitisss-cmd/purrcore/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/alexandryasukaitisss-cmd/purrcore)](https://github.com/alexandryasukaitisss-cmd/purrcore/releases/latest)
[![License: GPLv3](https://img.shields.io/badge/license-GPLv3-blue.svg)](LICENSE)

[Русский](README.ru.md) · English

**Keep your own pet right on your screen all day — running in your macOS menu bar at the pace of your Mac.**

PurrCore turns a single photo, GIF, or AI sprite sheet of **your actual cat, dog, or any pet** into a smooth, proportion-adapted menu-bar companion that speeds up when the CPU is busy and rests calmly when idle (`0.0–0.1% CPU`, `~25 MB RAM`, Apple Silicon & macOS 14+).

Underneath sits a calm, native **RunCat alternative** and zero-root hardware monitor: per-core `P`/`E` CPU load, plain-English explanations of ~65 macOS processes, Activity Monitor-aligned RAM/Swap metrics, awake-time tracking, read-only SSD SMART health, a built-in **Pet Studio** (no Photoshop or CLI needed), and a **Hardware & Ports** inspector with live Mac + monitor + USB-C/Thunderbolt topology, EDID refresh diagnostics, Dock A→B check, peripheral batteries, and honest wattage.

![PurrCore menu bar popover](docs/screenshots/menu-panel.png)

![PurrCore Hardware & Ports connection map](docs/screenshots/hardware.png)

![PurrCore USB-C port inspector and pinout diagram](docs/screenshots/hardware-usbc.png)

![PurrCore built-in Pet Studio](docs/screenshots/pet-studio.png)

## What it does

- **Menu-bar pet & CPU/GPU/RAM monitor:** Animates your pet at the pace of CPU load (resting calmly below 3%), shows Apple Silicon `P`/`E` core clusters, hardware GPU utilization (`IOAccelerator`), kernel memory pressure, and lets you display `CPU`, `GPU`, `Memory`, `Network`, `Disk`, or `Thermal` next to the pet.
- **Readable process groups:** Explains ~65 common macOS, WebKit, developer, and AI processes in plain language, groups helpers under their parent app, measures physical footprint (`ri_phys_footprint`), auto-sorts by `Memory` when `RAM` is shown in the menu bar, and offers 1-click Reveal / Quit / Force Quit for user apps.
- **Zero-root Hardware & Ports inspector:**
  - **Connection map:** Visual topology of your Mac (`Mac mini`, `MacBook`, `Mac Studio`, `iMac`) wired to each logical USB-C / Thunderbolt / HDMI port and connected device (`ADATA SC750`, `iPad`, displays, hubs).
  - **Display & EDID diagnostics («Where did my 16 Hz go?»):** Compares checksum-verified **EDID declared Hz** vs **macOS offered Hz** vs **active Hz** + video link (`HBR3 × 4`, `HDR`, `VRR`), plus a 1-replug **Dock Check (A → B)** to verify whether a dock or hub is bottlenecking your monitor.
  - **USB-C / Thunderbolt & E-Marker:** Reads active transports (`CC`, `USB2`, `USB3`, `DisplayPort`, `USB4`), distinguishes DP Alt Mode vs USB4 tunneling, decodes real USB-PD 3.0 `SOP'` E-Marker cable ratings (`3A/5A`, `60/100/240 W EPR`), and shows a specification-accurate oval USB-C pinout diagram (only highlighting signal pairs when orientation and active transports are known).
  - **Peripheral batteries with honest freshness:** Tracks wireless HID/Bluetooth batteries without resetting measurement age on repeated reads, preserving last known values on disconnect and never turning unknown into `0%`.
  - **Honest watts:** Single-snapshot battery flow (`V × I`) on MacBooks; honest unavailability on desktop Macs (never summing CPU+GPU as whole-Mac power), plus optional Home Assistant smart-plug power readout (token stored in macOS Keychain).
- **Services & Tunnels inspector (zero-root, zero background polling):** Lists listening TCP sockets (and optional UDP endpoints) with honest interface bindings (`Loopback`, `LAN / All`, `Tailscale`), read-only **Tailscale** `status` / `serve` / `funnel` detection, passive discovery of `ssh -R/-L/-D`, `cloudflared` (local `ingress:` or remote-managed), and common proxy/tunnel agents without exposing raw command lines or secrets. Filter by exposure (`All`, `Exposed`, `Tunnels`, `This Mac`), rank by cumulative process traffic, current memory, or port, inspect uptime, cumulative CPU time, active connections, and per-refresh traffic delta, and run an explicit on-demand **Check access** probe (ephemeral HTTPS `HEAD`, local TCP connect, or copyable `nc` command).
- **Calm diagnostic status line:** Surfaces at most one verifiable fact in the popover (sustained high memory pressure ≥ 2 min, sustained high CPU, verified display Hz mismatch, or fresh low peripheral battery) and stays silent when nothing needs attention.
- **Built-in Pet Studio (your own pet on screen all day):** Drop or paste (`⌘V`) any sprite sheet (`4×2`, `1×8`, `2×4`, `3×3`, custom), animated GIF/APNG, or single pet photo (PNG, JPEG, WebP, HEIC, TIFF). Auto-detects grids or single photos, adapts menu bar width to any animal's proportions, cuts chromatic backgrounds + enclosed leg pockets without damaging white fur, runs 2-pass torso-core stabilization + scale equalization, provides an interactive frame filmstrip & 1-click **Smooth frame order**, and includes an upgraded 8-phase gait prompt for **any AI chat** (ChatGPT, Gemini, Claude, Grok).
- **Local history, awake time & SSD health:** 7-day SQLite history (`1h`, `24h`, `7d`), awake-time and battery discharge tracking, on-demand read-only internal & external SSD SMART indicators.
- **Instant language switch & in-app updates:** Switch between `System`, `English`, and `Русский` instantly without restarting, and update in 1 click directly from GitHub commits.

SwiftUI + AppKit, native system APIs, and SQLite. Zero telemetry, zero background daemons, zero third-party runtime packages.

## Install or build

### Option 1: Homebrew Cask (macOS 14+, Apple Silicon)

```bash
brew install --cask alexandryasukaitisss-cmd/tap/purrcore
```

### Option 2: Download prebuilt archive

Download `PurrCore-0.7.5-macos-arm64.zip` from [GitHub Releases](https://github.com/alexandryasukaitisss-cmd/purrcore/releases/latest), unzip, and move `PurrCore.app` to `/Applications`.

> [!NOTE]
> **First launch on macOS (not Apple-notarized):** Prebuilt releases are ad-hoc signed, so macOS Gatekeeper will show *"Apple could not verify 'PurrCore' is free of malware"* on first launch. To open it once:
> - **Without Terminal:** click **Done** (not *Move to Trash*), open **System Settings → Privacy & Security**, scroll down to **Security**, and click **Open Anyway**.
> - **Or via Terminal:** `xattr -dr com.apple.quarantine /Applications/PurrCore.app`

### Option 3: Build from source

Requires macOS 14+ and a Swift 6 toolchain. Tested on Apple Silicon and Intel CI runners (`macos-15`, `macos-15-intel`, `macos-26`).

```bash
swift test
bash script/build_and_run.sh build
open dist/PurrCore.app
```

## Make your own running pet (Pet Studio)

1. Open **Settings → Open Pet Studio**.
2. Drop or paste (`⌘V`) a single photo of your pet (instant gentle bounce or sticker — no AI required), an animated GIF, or a sprite sheet from **any AI chat** (ChatGPT, Gemini, Claude, Grok — copy the built-in universal prompt in 1 click).
3. Verify the grid lines, background mask («What was removed?»), and real-size Light/Dark menu bar preview, then click **Apply Pet**.

PurrCore processes everything 100% locally on your Mac and never uploads your photos.

## Local data

Data lives in `~/Library/Application Support/PurrCore/`. Each Mac has its own SQLite database and pet assets. There is no telemetry or cloud sync. Home Assistant smart-plug tokens (if configured) are stored in macOS Keychain.

## Optional command-line tool

```bash
./dist/purrcorectl live
./dist/purrcorectl history --range 24h --points 120
./dist/purrcorectl top --by cpu --range 1h --limit 10
./dist/purrcorectl usage
./dist/purrcorectl ssd
./dist/purrcorectl run --source example --task-id demo --label "Example task" -- your-command
```

## Inspiration and license

[RunCat](https://github.com/Kyome22/menubar_runcat) and [RunCatNeo](https://github.com/runcat-dev/RunCatNeo) inspired CPU-driven running and layer-based animation. [StillCore](https://stillcore.app/) inspired the compact resource-monitor concept.

Code and bundled artwork: [GNU GPLv3](LICENSE). See [NOTICE](NOTICE) for upstream attribution.
