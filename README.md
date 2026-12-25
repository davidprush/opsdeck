# OpsDeck

**OpsDeck** is a native macOS desktop app for Apple Silicon that monitors a small fleet of Macs, plans fleet roles, and shows health and alerts. It is written in Swift and SwiftUI, runs its advisory Assistant on device through Apple's native `mlx-swift`, and ships as a standalone `OpsDeck.dmg`. It needs no Python, no virtual environment, no administrator password, and no `sudo`. Everything runs in userland.

![OpsDeck FLEET tab in the Dark look: cards for three fixture Macs with link types, fleet roles, live CPU, RAM, swap and GPU readings, the role assignment board, health and alerts, the MLX Assistant hint and the changes and events feed](docs/screenshots/fleet-dark.png)

OpsDeck is **system-agnostic**. It ships with no built-in fleet and no predefined roles, and it contains no hardcoded hostnames, IP addresses, usernames, or fleet data. A fresh install shows only this Mac. Any user can install it on any number of Apple Silicon Macs and pair them from inside the app.

OpsDeck is the independent successor to Ops Centre. It has its own userland health sampler and its own pairing, and it does not read Ops Centre collector data.

The interface follows macOS light or dark by default (System). Dark, Light, HUDdy and HUDdy Slate, the last two in the Ops Centre visual style, can be chosen in Settings, Appearance. It uses a single-viewport layout with six tabs: `FLEET`, `ROLES`, `HEALTH`, `ALERTS`, `ASSISTANT`, and `SETTINGS`.

Current version: 1.0.0, build 1, commit `86bf964` (prerelease).

In v1, OpsDeck **monitors and plans roles only**. Role moves, shares and merges update the shared role plan. They never change anything on a remote Mac, each one asks for `[y/n]` confirmation, and each one can be undone.

## Highlights

- **Native and standalone.** Swift and SwiftUI with Apple's `mlx-swift`; no Python, no virtual environment and no administrator password.
- **Pairing inside the app.** A 6-digit code checked against each Mac's signed identity key, over Bonjour discovery or a manual host/IP entry.
- **Any local link.** Thunderbolt, Ethernet and Wi-Fi are detected and labeled for each linked Mac.
- **Fleet roles you define.** Five role classes, with move, share, merge, rename and undo, all plan-only.
- **Health and alerts.** CPU, RAM, swap, GPU, storage and thermal readings from a userland sampler, with alerts for unreachable Macs and resource pressure.
- **Headless node.** `opsdeckctl` inside `OpsDeck.app` runs the same fleet node without a window.

## Contents

- [Highlights](#highlights)
- [Features](#features)
- [Tab-by-tab guide](#tab-by-tab-guide)
- [First run](#first-run)
- [Pairing Macs (6-digit code, signed key check)](#pairing-macs-6-digit-code-signed-key-check)
- [Fleet roles](#fleet-roles)
- [Health and alerts](#health-and-alerts)
- [MLX Assistant](#mlx-assistant)
- [Persistence, unavailable Macs, and Reset Local Fleet](#persistence-unavailable-macs-and-reset-local-fleet)
- [Headless node (opsdeckctl)](#headless-node-opsdeckctl)
- [Launch options](#launch-options)
- [Where data lives](#where-data-lives)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Install from the DMG](#install-from-the-dmg)
- [Build from source](#build-from-source)
- [Testing](#testing)
- [Troubleshooting](#troubleshooting)
- [Repository layout](#repository-layout)
- [Scripts](#scripts)
- [Privacy and security notes](#privacy-and-security-notes)
- [Changelog](#changelog)
- [License](#license)
- [Third-party software and assets](#third-party-software-and-assets)
- [Credits and background](#credits-and-background)

---

## Features

- **Native and standalone.** Swift 6, SwiftUI, and native `mlx-swift` / `mlx-swift-lm`. The Metal shader library (`mlx.metallib`) is bundled inside `OpsDeck.app`.
- **In-app pairing** with a 6-digit code and a signed identity key check, over Bonjour discovery (`_opsdeck._tcp`) or by entering the other Mac's hostname or IP address.
- **Shared fleet.** Pairing inherits the rest of the other Mac's fleet, and later roster updates, removals and relinks are accepted only from linked Macs and only with the required signed statements.
- **Any local link.** Thunderbolt, Ethernet, and Wi-Fi are detected and labeled per linked Mac.
- **Fleet cards** show each Mac's chip, link, uptime, CPU, RAM, swap and GPU, its assigned roles, and whether it runs windowed, headless, or with its kind not yet confirmed (`KIND UNKNOWN`).
- **Fleet roles** in five classes: `Service`, `Pinned`, `Client`, `Capability`, and `Label`. Define, assign, move, share and merge roles, with `[y/n]` confirmation and undo.
- **Role assignment board** on the Fleet tab, planned by drag.
- **Health and alerts.** A userland sampler with no `powermetrics` and no root, and alerts for reachability, swap, memory, thermal state and storage.
- **MLX Assistant.** On-device role-placement hints and health summaries, advisory only. It never acts.
- **Changes and events feed** on the Fleet tab.
- **Optional HiveDeck tile.** A read-only swarm-status tile that links to HiveDeck. It stays hidden when HiveDeck is absent, and can be turned off in Settings.
- **Headless node.** `opsdeckctl` runs the same fleet node as the window, with the same saved state, and can start at login as a per-user LaunchAgent.

---

## Tab-by-tab guide

The screenshots below were taken from OpsDeck 1.0.0 (`86bf964`), except the HUDdy and HUDdy Slate pictures, which are from `1028b76`, with the app's built-in fixture fleet (`--fixture`): three made-up Macs named Mac Studio, MacBook Pro and MacBook Air. They are scaled to 1440 pixels wide.

| Tab | What it holds |
| --- | --- |
| `FLEET` | One card per Mac with its link, status, readings and roles; the **Role Assignment Board**; **Health & Alerts**; the **MLX Assistant** hint; the optional **HiveDeck** tile; and **Changes & Events** |
| `ROLES` | **Define Fleet Role** with the five role classes, **Defined Fleet Roles** with the Macs each role is on, and **Merge Two Roles (plan only)** |
| `HEALTH` | **Live Fleet Health · userland sampler**: CPU, RAM, swap, GPU, storage and thermal state for each Mac |
| `ALERTS` | **Fleet Alerts** with severity filters and **Acknowledge**, and **What OpsDeck Checks** |
| `ASSISTANT` | **MLX Assistant · v1 advisory only**: fleet health summary, role-placement hints, what leads to a hint, and the facts behind the advice |
| `SETTINGS` | **Pairing**: this Mac's pairing code and identity key fingerprint, the pairing steps, and discovered nearby Macs; **Appearance & Integrations**; **Systems in This Fleet**; and **Fleet Data → Reset Local Fleet** |

The top bar shows the fleet size, how many Macs are online and **+ Add Mac (6-Digit Code)**. The strip below it summarizes the fleet status, the number of defined roles, the link types in use, and **v1 · Monitor & plan roles · no remote-Mac changes**.

### Fleet

`FLEET` shows one card per Mac. An unavailable Mac stays as a greyed-out card that says when it was last seen and which of its roles are also on an online Mac.

| Fleet, macOS in Dark | Fleet, macOS in Light |
| --- | --- |
| ![FLEET in the Dark look: three fixture Macs, one of them unavailable](docs/screenshots/fleet-dark.png) | ![FLEET in the Light look: the same fixture fleet](docs/screenshots/fleet-light.png) |

| Fleet (HUDdy Slate) | Fleet (HUDdy) |
| --- | --- |
| ![FLEET in the Slate theme: three fixture Macs, one of them unavailable](docs/screenshots/fleet-slate.png) | ![FLEET in the HUDdy theme: the same fixture fleet](docs/screenshots/fleet-huddy.png) |

### Roles and Health

`ROLES` defines fleet roles and shows which Macs hold each one. `HEALTH` shows the live userland readings for each Mac.

| Roles | Health |
| --- | --- |
| ![ROLES: defined fleet roles in five classes and the Macs they are on](docs/screenshots/roles-dark.png) | ![HEALTH: live fleet health from the userland sampler](docs/screenshots/health-dark.png) |

### Alerts and Assistant

`ALERTS` lists fleet alerts by severity. `ASSISTANT` shows the advisory health summary and role-placement hints, and the facts they are based on.

| Alerts | Assistant |
| --- | --- |
| ![ALERTS: two watch alerts and the checks OpsDeck runs](docs/screenshots/alerts-dark.png) | ![ASSISTANT: advisory fleet health summary and role-placement hints](docs/screenshots/assistant-dark.png) |

`SETTINGS` shows this Mac's pairing code and identity key fingerprint, so it is described here without a screenshot.

## First run

OpsDeck has no setup wizard. A new install opens on the `FLEET` tab with only this Mac, and it starts listening for peers.

1. Open **OpsDeck** on each Mac.
2. Pair the Macs with the 6-digit code, as described below.
3. Define fleet roles on the `ROLES` tab and plan where they go.

This Mac's identity is created on the first launch and kept afterwards, so paired Macs keep recognizing it.

---

## Pairing Macs (6-digit code, signed key check)

1. On the Mac you want to add, open **Settings → Pairing**. It shows that Mac's 6-digit pairing code and its identity key fingerprint. **Regenerate Code** issues a new code.
2. On the Mac you are pairing from, click **+ Add Mac (6-Digit Code)**.
3. Pick the Mac from the nearby Macs, or enter its hostname or IP address and port.
4. Enter the 6-digit code shown on the other Mac. You can optionally enter the start of its key fingerprint.

The default port is **47921**.

Pairing requires proof of the identity key, bound to the challenge of that exchange. After pairing, each connection uses mutual TLS, and the peer's TLS certificate is accepted only when it is bound to the Ed25519 identity that was paired. Each Mac has an Ed25519 identity, and its fingerprint is the SHA-256 of its public key. OpsDeck does not describe this as TLS pinning.

A roster received during pairing only adds Macs. Macs that were linked when a peer joined are remembered, and later rosters from Macs learned through fleet sync cannot remove them. Roster sync, unenroll notices and relink requests are accepted only from linked Macs, and unenroll and relink need a dedicated signed statement bound to a fresh nonce.

---

## Fleet roles

Open the `ROLES` tab.

- **Service.** A long-running host role, for example Library host, App host or Fleet collector.
- **Pinned.** An anchor role pinned to a specific Mac unless it is explicitly replanned.
- **Client.** An access or client endpoint role, for example Remote access.
- **Capability.** A hardware or workload capability, for example Media production or Local models.
- **Label.** An organizational tag or group label.

Role changes update the shared role plan only. Each change asks for `[y/n]` confirmation and can be undone. A role that an online Mac also holds is a copy, and the Assistant does not propose moving it.

On a fleet card, **Plan Role Move...** plans a move, **Rename Label...** changes this Mac's label, and **Remove from Fleet...** unenrolls that Mac.

---

## Health and alerts

`HEALTH` shows CPU, RAM, swap, GPU, free storage and thermal state for each Mac, sampled in userland.

`ALERTS` lists fleet alerts with the filters **All**, **Info**, **Watch**, **Warning** and **Critical**, and lets you acknowledge them. OpsDeck checks:

- **Reachability.** Watch when a Mac is unreachable, warning when only that Mac holds a role.
- **Swap.** Watch from 0.15 GB used, critical from 1.5 GB.
- **Memory.** Warning from 88% used, critical from 94%.
- **Thermal.** Warning at serious, critical at critical.
- **Storage.** Warning from 90% full, critical from 96%.

---

## MLX Assistant

The `ASSISTANT` tab gives a fleet health summary and role-placement hints. It is advisory only and never acts. A hint can be added to the role plan only after confirmation.

When a usable MLX model is already in the local Hugging Face cache, the Assistant writes its text with on-device MLX in a separate worker process. Models larger than a tenth of physical memory are skipped. When no cached model is usable, it uses built-in rules and says so. OpsDeck does not download models.

---

## Persistence, unavailable Macs, and Reset Local Fleet

- **Persistence.** Linked Macs, roles and the role plan are saved to `fleet-state.json` and restored on the next launch.
- **Unavailable Macs.** A linked Mac that cannot be reached stays in the fleet as a greyed-out card. It does not block the app, and the card returns to normal when the Mac is reachable again.
- **Remove from Fleet.** Removing a Mac unenrolls it and syncs the removal to the other linked Macs. This Mac's own node stays.
- **Reset Local Fleet.** **Settings → Fleet Data → Reset Local Fleet...** clears linked remote Macs, defined roles and the role plan on this Mac, after confirmation. This Mac's own local node and identity remain.

---

## Headless node (opsdeckctl)

`OpsDeck.app` contains `opsdeckctl`. It runs the same fleet node as the window, with the same saved state and the same port, 47921. Only one of the two can run at a time. Fleet cards label a Mac that runs headless.

| Command | What it does |
| --- | --- |
| `opsdeckctl serve` | Runs the node without a window |
| `opsdeckctl agent install` / `agent uninstall` | Starts the node at login as a per-user LaunchAgent, or removes that agent |
| `opsdeckctl pair` | Shows this Mac's pairing code |
| `opsdeckctl code [--rotate]` | Shows the pairing code, or issues a new one |
| `opsdeckctl status` | Prints the fleet status |
| `opsdeckctl role list\|define\|assign\|move\|merge` | Plans fleet roles |
| `opsdeckctl system remove MAC` | Removes a Mac from the fleet |
| `opsdeckctl undo` | Undoes the last plan change |

Each role change, removal and undo asks `[y/n]`. See [docs/HEADLESS.md](docs/HEADLESS.md) for installing and linking a headless Mac over SSH.

---

## Launch options

The app accepts launch options used for screenshots and checks:

| Option | Effect |
| --- | --- |
| `--tab NAME` | Opens on `FLEET`, `ROLES`, `HEALTH`, `ALERTS`, `ASSISTANT`, or `SETTINGS` |
| `--theme NAME` | Starts with that look, such as `dark`, `light` or `huddy` |
| `--width N`, `--height N` | Sets the window size |
| `--snapshot FILE` | Saves a picture of the window to `FILE` and quits |
| `--fixture` | Shows the made-up fixture fleet instead of the saved fleet, without starting a node |
| `--state-dir DIR` | Uses `DIR` for the saved state |
| `--port N` | Uses port `N` instead of 47921 |

---

## Where data lives

| What | Where |
| --- | --- |
| Fleet state and identity | `~/Library/Application Support/OpsDeck/fleet-state.json`: linked Macs, roles, the role plan, and this Mac's identity |
| Control socket | `~/Library/Application Support/OpsDeck/control.sock`, used by `opsdeckctl` |
| Headless login agent | `~/Library/LaunchAgents/com.opsdeck.node.plist`, only after `opsdeckctl agent install` |
| Headless log | `~/Library/Logs/OpsDeck/headless.log`, written by the headless node |
| Assistant model | An MLX model already in `~/.cache/huggingface/hub`, if there is one |

OpsDeck installs no login item unless you run `opsdeckctl agent install`, and it installs no LaunchDaemon.

---

## Architecture

OpsDeck is a native Swift package with SwiftUI views. Each module is its own Swift target.

| Module | Job | Depends on |
| --- | --- | --- |
| OpsDeckCore | Models, identity and signing, node claims, signed node-kind, unenroll and relink statements, fleet persistence, local host detection | none |
| OpsDeckTelemetry | Pure-userland telemetry collection | OpsDeckCore |
| OpsDeckRoles | Role classes, role planning, merge and undo | OpsDeckCore |
| OpsDeckLink | Pairing, mutual TLS bound to the paired identity, fleet roster sync, interface classification | OpsDeckCore, OpsDeckRoles |
| OpsDeckHealth | Health and alerts, and the read-only HiveDeck status bridge | OpsDeckCore, OpsDeckRoles, OpsDeckTelemetry |
| OpsDeckAssistant | Advisory coordinator, prompts, and on-device MLX text generation in a worker | OpsDeckCore, OpsDeckRoles, OpsDeckHealth, MLX, MLXLLM, MLXLMCommon, MLXHuggingFace, HuggingFace, Tokenizers |
| OpsDeckNode | Shared fleet node for the window and `opsdeckctl`, control socket, LaunchAgent, node reports | OpsDeckCore, OpsDeckLink, OpsDeckTelemetry, OpsDeckRoles, OpsDeckHealth |
| OpsDeckUI | SwiftUI views for the six tabs, System, Dark, Light, HUDdy and HUDdy Slate looks, sheets, view model | OpsDeckNode, OpsDeckCore, OpsDeckLink, OpsDeckTelemetry, OpsDeckRoles, OpsDeckHealth, OpsDeckAssistant |
| OpsDeckApp | App entry point and launch options | OpsDeckCore, OpsDeckAssistant, OpsDeckNode, OpsDeckUI |
| opsdeckctl | Command-line tool for the headless node | OpsDeckCore, OpsDeckNode |

---

## Requirements

| Item | Requirement |
| --- | --- |
| Hardware | Apple Silicon Mac (M1 or newer) |
| Operating system | macOS 15.0 or later (`LSMinimumSystemVersion` 15.0) |
| Network | Macs on the same Thunderbolt bridge, Ethernet LAN, or Wi-Fi network; TCP port **47921** by default; Bonjour/local network access |
| Privileges | Standard user account. No administrator password is needed to install or run. |
| To build from source | Xcode with a Swift 6.2 or later toolchain (`swift-tools-version: 6.2`), plus the macOS command-line tools (`actool`, `hdiutil`, `codesign`) |

---

## Install from the DMG

1. Open `OpsDeck-1.0.0-86bf964.dmg` (or `OpsDeck.dmg` from a local build).
2. Drag **OpsDeck.app** onto the **Applications** shortcut in the disk image.
3. Eject the disk image and launch **OpsDeck** from `/Applications`. For an install without administrator rights, drag **OpsDeck.app** into your own `~/Applications` folder instead.

Check the download with `shasum -a 256 -c SHA256SUMS`.

The app is ad-hoc signed (`codesign --sign -`) and is not notarized. If a DMG downloaded from the internet is quarantined and macOS blocks the first launch, remove the quarantine flag in userland:

```zsh
xattr -dr com.apple.quarantine "/Applications/OpsDeck.app"
```

macOS may ask whether OpsDeck may accept incoming network connections, and may ask for local network access so it can find nearby Macs. Both are needed for other Macs to pair with this one.

Repeat on every Mac that will join the fleet.

---

## Build from source

```zsh
git clone https://github.com/davidprush/opsdeck.git opsdeck
cd opsdeck

# Build and test (use -j 2 on machines with limited memory)
swift build -j 2
swift test -j 2

# Build the standalone app and dist/OpsDeck.dmg (release build, ad-hoc codesign, SHA-256 checksum)
./scripts/build_dmg.sh
```

`scripts/build_dmg.sh` builds `OpsDeckApp` and `opsdeckctl` in release mode with `-j 2`. It bundles `mlx.metallib` and the SwiftPM resource bundles, writes `Info.plist` (version 1.0.0, build 1), compiles the app icon (`Resources/Icons/AppIcon.icon`) into `Assets.car` with `actool` and falls back to the committed `Resources/Icons/Assets.car`, adds `Resources/Icons/OpsDeck.icns`, ad-hoc signs `opsdeckctl` and the bundle, and creates a drag-to-Applications DMG. It then writes `dist/OpsDeck.dmg.sha256`.

## Testing

```zsh
swift build -j 2
swift test -j 2
```

`Tests/OpsDeckTests/` holds 71 tests in 16 files, covering identity and pairing key proofs, replay protection for pairing, unenroll and relink, roster trust during pairing, after joining and on later syncs, TLS binding, the Add Mac form, the headless node, the Assistant, roles, persistence and health.

For screenshots, the app can open on a tab with the fixture fleet, for example `OpsDeck.app/Contents/MacOS/OpsDeck --fixture --tab ROLES --snapshot roles.png`.

## Troubleshooting

- **macOS blocks the first launch of a downloaded DMG.** The app is ad-hoc signed and not notarized. Remove the quarantine flag with `xattr -dr com.apple.quarantine "/Applications/OpsDeck.app"`, or approve the app in System Settings > Privacy & Security.
- **A Mac does not appear under discovered nearby Macs.** Allow local network access for OpsDeck when macOS asks, and check that both Macs are on the same network or joined by a Thunderbolt or Ethernet cable. Otherwise enter the other Mac's hostname or IP address in **+ Add Mac**.
- **Pairing is rejected.** Read the current code on the other Mac; **Regenerate Code** changes it. Pairing also fails if the optional fingerprint prefix does not match.
- **OpsDeck says it is already running.** Only one OpsDeck node can run on a Mac. If the headless node is running, run `opsdeckctl agent uninstall` before opening the window.
- **The Assistant shows "Built-in rules".** No usable MLX model is in the local cache. This is expected, and the advice still comes from the fleet facts.
- **The saved fleet state is stale.** **Settings → Fleet Data → Reset Local Fleet...** clears linked Macs and roles on this Mac; then pair again.

## Repository layout

```
.
├── README.md                 This file
├── CHANGELOG.md              Release history
├── LICENSE                   MIT license for OpsDeck's own code
├── NOTICE.md                 Third-party software, licenses, and attributions
├── LICENSES/                 License texts of the Swift packages and of MLX and its bundled components
│   ├── swift/
│   └── mlx/
├── BUILD_BRIEF.md            Original v1 build brief and done criterion
├── Package.swift             Swift package: modules, products, and dependencies
├── Package.resolved          Pinned dependency versions
├── docs/
│   ├── HEADLESS.md           Running OpsDeck without a window, and installing it over SSH
│   └── screenshots/          Screenshots used in this README
├── Resources/
│   └── Icons/                App icon sources: AppIcon.icon (Icon Composer SVG layers), Assets.car, OpsDeck.icns
├── Sources/
│   ├── OpsDeckCore/          Models, identity and signing, signed statements, fleet persistence, local host detection
│   ├── OpsDeckTelemetry/     Pure-userland telemetry collection
│   ├── OpsDeckRoles/         Role classes and role planning
│   ├── OpsDeckLink/          Pairing, TLS bound to the paired identity, roster sync, link classification
│   ├── OpsDeckHealth/        Health, alerts, and the read-only HiveDeck status bridge
│   ├── OpsDeckAssistant/     Advisory Assistant and on-device MLX text generation
│   ├── OpsDeckNode/          Shared fleet node, control socket, LaunchAgent, node commands
│   ├── OpsDeckUI/            SwiftUI views, themes, sheets, view model
│   ├── OpsDeckApp/           macOS app entry point
│   └── opsdeckctl/           Command-line tool, bundled in OpsDeck.app/Contents/MacOS
├── Tests/
│   └── OpsDeckTests/         Unit, pairing, roster trust, TLS, headless node, and Assistant tests
└── scripts/
    └── build_dmg.sh          Release build and DMG packaging
```

The dependencies are resolved by Swift Package Manager and are not vendored in this repository. `dist/` and `.build/` are build output and are not tracked.

---

## Scripts

| Script | Purpose |
| --- | --- |
| `scripts/build_dmg.sh` | Builds `dist/OpsDeck.app` and `dist/OpsDeck.dmg` and writes `dist/OpsDeck.dmg.sha256` |

---

## Privacy and security notes

- OpsDeck stores its identity and fleet state locally in `~/Library/Application Support/OpsDeck/`.
- Pairing requires the 6-digit code shown on the other Mac and proof of its identity key. Later connections use mutual TLS bound to the paired Ed25519 identity.
- The Assistant runs on device. OpsDeck does not download models.
- Role changes are plans only. Nothing changes on a remote Mac, except that a removed Mac also drops the link in its own OpsDeck.
- The repository contains no real IP addresses, credentials, or fleet-specific data.

---

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## License

OpsDeck's own code is under the MIT License, copyright 2026 David P. Rush. The full text is in [LICENSE](LICENSE). The third-party components keep their own licenses, listed in [NOTICE.md](NOTICE.md).

---

## Third-party software and assets

[NOTICE.md](NOTICE.md) lists every linked dependency with its license, and the license texts are in [`LICENSES/`](LICENSES/README.md).

OpsDeck resolves the same pinned dependency versions as HiveDeck and Nuzeva.

### Direct dependencies

| Project | Version | License | Copyright |
| --- | --- | --- | --- |
| [mlx-swift](https://github.com/ml-explore/mlx-swift) | 0.33.1 | MIT | Copyright (c) 2023 ml-explore |
| [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) | 3.33.0 | MIT | Copyright (c) 2024 ml-explore |
| [swift-huggingface](https://github.com/huggingface/swift-huggingface) | 0.13.0 | Apache License 2.0 | Hugging Face |
| [swift-transformers](https://github.com/huggingface/swift-transformers) | 1.4.0 | Apache License 2.0 | Hugging Face |

### MLX and components bundled through mlx-swift and mlx-swift-lm

| Component | License | Copyright |
| --- | --- | --- |
| [MLX](https://github.com/ml-explore/mlx) (Apple machine learning framework) | MIT | Copyright © 2023 Apple Inc. |
| [mlx-c](https://github.com/ml-explore/mlx-c) | MIT | Copyright (c) 2023 ml-explore |
| [metal-cpp](https://github.com/apple/metal-cpp) | Apache License 2.0 | Apple Inc. |
| [{fmt}](https://github.com/fmtlib/fmt) | MIT (with an exception noted in its license) | Copyright (c) 2012 - present, Victor Zverovich and {fmt} contributors |
| [JSON for Modern C++](https://github.com/nlohmann/json) | MIT | Copyright (c) 2013-2022 Niels Lohmann |
| PocketFFT | BSD 3-Clause | Copyright (C) 2010-2018 Max-Planck-Society |
| gguf-tools | MIT | Copyright (c) 2022 Georgi Gerganov |
| [XGrammar](https://github.com/mlc-ai/xgrammar) v0.1.30, vendored in mlx-swift-lm | Apache License 2.0 | Copyright (c) 2024 by XGrammar Contributors |
| picojson, vendored inside XGrammar | BSD 2-Clause | Copyright 2009-2010 Cybozu Labs, Inc., Copyright 2011-2014 Kazuho Oku |
| [DLPack](https://github.com/dmlc/dlpack) v1.0, header vendored inside XGrammar | Apache License 2.0 | Copyright (c) 2017 by Contributors |

### Transitive Swift package dependencies

| Package | Version | License |
| --- | --- | --- |
| [swift-crypto](https://github.com/apple/swift-crypto) | 4.5.2 | Apache License 2.0 |
| [swift-asn1](https://github.com/apple/swift-asn1) | 1.8.1 | Apache License 2.0 |
| [swift-collections](https://github.com/apple/swift-collections) | 1.7.8 | Apache License 2.0 |
| [swift-numerics](https://github.com/apple/swift-numerics) | 1.1.1 | Apache License 2.0 |
| [swift-syntax](https://github.com/swiftlang/swift-syntax) | 603.0.2 | Apache License 2.0 |
| [swift-jinja](https://github.com/huggingface/swift-jinja) | 3.4.0 | Apache License 2.0 |
| [EventSource](https://github.com/mattt/EventSource) | 1.6.1 | MIT, Copyright 2025 Mattt |
| [yyjson](https://github.com/ibireme/yyjson) | 0.13.0 | MIT, Copyright (c) 2020 YaoYuan |

OpsDeck also uses Apple system frameworks: SwiftUI, AppKit, Foundation, Network, CryptoKit, Security, Metal, and IOKit.

---

## Credits and background

- The interface is styled after **Ops Centre** (Slate / HUDdy theme) by David P. Rush, and OpsDeck is its independent successor.
- The OpsDeck app icon (`Resources/Icons/AppIcon.icon` with its SVG layers, `Assets.car`, and `OpsDeck.icns`) is original artwork made for OpsDeck. It contains no third-party icon assets.
- Created by **David P. Rush**.
