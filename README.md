# OpsDeck

> **A native macOS Apple Silicon fleet monitor, role planner, and on-device MLX health assistant for small Mac fleets — zero Python, zero sudo, 100% userland.**

![Version](https://img.shields.io/github/v/release/davidprush/opsdeck?label=version)
![Platform](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-000000)
![Swift](https://img.shields.io/badge/Swift-6.2%20%7C%20SwiftUI%20%7C%20MLX-F05138)
![License](https://img.shields.io/github/license/davidprush/opsdeck)

![OpsDeck 2.0.6 Fleet view in Dark mode](docs/screenshots/2.0.6-fleet-dark.png)

## At a Glance

| Field | Value |
| --- | --- |
| Current Release | `v2.0.6` (build `208`) |
| Platform | macOS 15+ (Apple Silicon / `arm64` only) |
| Stack | Swift 6.2, SwiftUI, AppKit, `mlx-swift`, `mlx-swift-lm`, Network.framework, CryptoKit (userland, no Python or sudo) |
| CLI Helper | `opsdeckctl` (bundled in `OpsDeck.app/Contents/MacOS/opsdeckctl`, headless node & fleet CLI) |
| Local Data | `~/Library/Application Support/OpsDeck/` |
| License | MIT (see [LICENSE](LICENSE), [NOTICE](NOTICE), and [LICENSES/](LICENSES/)) |

## Why OpsDeck

OpsDeck gives Apple Silicon multi-Mac setups a calm, native control surface to watch CPU, RAM, swap, GPU, storage, and thermal health, plan fleet roles, and pair Macs over Thunderbolt, Ethernet, Wi-Fi, or Tailscale without daemons, root privileges, or external scripts. It is completely **system-agnostic**: a fresh install ships with no built-in fleet, no predefined hostnames, and no hardcoded IP addresses, and every role move is plan-only with explicit confirmation and undo.

## Features

- **Real-Time Fleet & Deep Mac Inspector:** Live userland sampling of CPU per-core load, unified memory & swap pressure, GPU renderer/tiler utilization, disk I/O, network throughput, and local process inspection.
- **6-Digit Signed-Key Pairing & Masked Codes:** Pair Macs over Bonjour discovery, manual host/IP entry, or Tailscale using a 6-digit code verified against each Mac's cryptographic identity key. Settings masks this Mac's pairing code until explicitly revealed, and clears a copied code automatically.
- **Automatic Rename Refresh & Mixed-Network Fallback:** Peers refresh display names from what each Mac reports while keeping identity pinned to node ID and Ed25519 key. Ordered address fallback supports Thunderbolt, Ethernet, Wi-Fi, and Tailscale alternates, with clear unreachable reasons naming every `host:port` tried.
- **Plan-Only Fleet Roles:** Define, move, share, merge, pin, rename, and undo fleet roles across your Macs with explicit `[y/n]` confirmation and zero unapproved remote mutations.
- **On-Device MLX Advisory Assistant:** Built-in advisory health summaries and role-placement hints powered by native `mlx-swift` / `mlx-swift-lm` with deterministic rule fallback when no model is loaded.
- **Headless Fleet Node (`opsdeckctl`):** Run the exact same userland fleet sampler and pairing peer without a GUI window on headless or closet Macs (see [docs/HEADLESS.md](docs/HEADLESS.md)).
- **Adaptive System Appearance:** Follows macOS System Light/Dark by default with blurred-transparency native chrome, plus optional Dark, Light, HUDdy, and HUDdy Slate themes.

## Screenshots

| Fleet Overview (Light) | Mac Inspector — CPU, GPU, Memory & Processes (Dark) |
| --- | --- |
| ![OpsDeck 2.0.6 Fleet view in Light mode](docs/screenshots/2.0.6-fleet-light.png) | ![OpsDeck 2.0.6 Mac Inspector in Dark mode](docs/screenshots/2.0.6-inspector-dark.png) |

| Mac Inspector (Light) | Fleet Roles Board (Dark) |
| --- | --- |
| ![OpsDeck 2.0.6 Mac Inspector in Light mode](docs/screenshots/2.0.6-inspector-light.png) | ![OpsDeck 2.0.6 Roles tab in Dark mode](docs/screenshots/2.0.6-roles-dark.png) |

## Requirements & Installation

### Download the DMG (Recommended)

1. Download `OpsDeck-2.0.6.dmg` and `SHA256SUMS` from [Releases](https://github.com/davidprush/opsdeck/releases/latest).
2. Verify the checksum and drag `OpsDeck.app` into `/Applications`:
   ```zsh
   shasum -a 256 -c SHA256SUMS
   open OpsDeck-2.0.6.dmg
   ```
3. Launch **OpsDeck** from `/Applications`. On first launch, use Right-Click → **Open** if macOS prompts for an ad-hoc signed app.

### Build from Source

```zsh
swift build -c release
swift test
./scripts/build_dmg.sh
```

## Quick Start & Usage

1. Launch **OpsDeck** on your primary Mac — your local Mac appears immediately with live CPU, RAM, swap, GPU, and storage telemetry.
2. Click **+ Add Mac (6-Digit Code)** on one Mac and reveal or enter the displayed code on the second Mac to establish a signed-key peer link over Thunderbolt, Ethernet, Wi-Fi, or Tailscale.
3. For a headless Mac, run the bundled CLI helper:
   ```zsh
   /Applications/OpsDeck.app/Contents/MacOS/opsdeckctl --version
   /Applications/OpsDeck.app/Contents/MacOS/opsdeckctl serve
   ```
   Expected output: `opsdeckctl 2.0.6` followed by local node identity and Bonjour listener readiness.

## Architecture & Repository Layout

OpsDeck separates telemetry, pairing, role planning, health evaluation, MLX advisory, node control, and SwiftUI views into clean SwiftPM targets:

```text
opsdeck/
├── Package.swift              # Swift 6.2 manifest (macOS 15+, arm64, mlx-swift)
├── Sources/
│   ├── OpsDeckCore/           # Models, crypto identity, persistence & addressing
│   ├── OpsDeckTelemetry/      # Userland CPU, RAM, swap, GPU, disk, network & process sampler
│   ├── OpsDeckRoles/          # Plan-only role definitions, assignments & undo history
│   ├── OpsDeckLink/           # Implicit TLS, Bonjour, signed pairing, fallback & roster sync
│   ├── OpsDeckHealth/         # Fleet health evaluation & alert engine
│   ├── OpsDeckAssistant/      # On-device MLX advisory assistant & deterministic rules
│   ├── OpsDeckNode/           # Shared headless/windowed node controller, control socket & doctor
│   ├── OpsDeckUI/             # SwiftUI 6-tab workspace (Fleet, Roles, Health, Alerts, Assistant, Settings)
│   ├── OpsDeckApp/            # Thin macOS app entry point
│   └── opsdeckctl/            # Headless fleet node & CLI helper
├── Tests/                     # Unit, pairing, fallback, masking, rename & render tests
├── Resources/                 # App icon and bundle resources
├── scripts/build_dmg.sh       # Release arm64 build + path prefix mapping + strip + DMG packager
├── docs/
│   ├── HEADLESS.md            # Headless node setup guide
│   └── screenshots/           # Curated Retina Light/Dark release screenshots
├── CHANGELOG.md               # Release history
├── CONTRIBUTING.md            # Development, testing & privacy rules
├── GROK_CONTEXT.md            # Structured technical orientation for AI coding agents
├── LICENSE                    # MIT License
├── NOTICE                     # Third-party attribution summary
└── LICENSES/                  # Full third-party license texts
```

## Configuration

- **Appearance:** Defaults to macOS System Light/Dark; customizable in **Settings → Appearance** (`System`, `Dark`, `Light`, `HUDdy`, `HUDdy Slate`).
- **Sampling Interval:** Adjustable per-inspector (`500ms`, `1s`, `2s`, `5s`) with live pause/resume.
- **Local Data & Reset:** Fleet state, identity keys, and role plans live in `~/Library/Application Support/OpsDeck/`. Use **Settings → Reset Local Fleet** to clear paired peers, or remove that folder and `/Applications/OpsDeck.app` to uninstall.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for coding standards, test requirements, and public-privacy rules.

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for release notes covering `2.0.0` through `2.0.6`.

## Roadmap & Acknowledgments

- **Planned:** Expanded fleet telemetry history charts, optional read-only swarm status tiles, and refined role-plan export/import.
- **Acknowledgments:** Built with Apple's `mlx-swift`, `mlx-swift-lm`, and Swift Crypto/Collections/Numerics packages. See [NOTICE](NOTICE) and [LICENSES/](LICENSES/) for full license attributions.

## License

Licensed under the [MIT License](LICENSE). See [NOTICE](NOTICE) and [LICENSES/](LICENSES/) for inherited third-party licenses.
