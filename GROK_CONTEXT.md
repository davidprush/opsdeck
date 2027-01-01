# GROK_CONTEXT — OpsDeck

> Concise, public-safe technical orientation for Grok Bot and other AI coding agents evaluating or extending OpsDeck.

## 1. Project Identity

- **Name:** OpsDeck (`com.opsdeck.app`)
- **Current Release:** `v2.0.6` (build `208`)
- **Platform:** Native macOS 15+ on Apple Silicon (`arm64`)
- **Language & Frameworks:** Swift 6.2, SwiftUI, AppKit, `mlx-swift`, `mlx-swift-lm`, Network.framework, CryptoKit.
- **Purpose:** Standalone, system-agnostic macOS fleet monitor, plan-only role manager, and on-device MLX health assistant with a bundled headless peer CLI (`opsdeckctl`).

## 2. Target & Module Architecture

Defined in `Package.swift`:

| Target | Kind | Role |
| :--- | :--- | :--- |
| `OpsDeckCore` | Library | Fleet data models, Ed25519 identity/signing, persistence store, and ordered peer addressing. |
| `OpsDeckTelemetry` | Library | Userland CPU, RAM, swap, GPU, disk, network, and process telemetry sampler. |
| `OpsDeckRoles` | Library | Plan-only role definitions, assignments, held-role evaluation, and undo history. |
| `OpsDeckLink` | Library | Implicit TLS bound to Ed25519 keys, Bonjour discovery, 6-digit pairing, mixed-network fallback, Tailscale advertisement, and signed roster sync. |
| `OpsDeckHealth` | Library | Node and fleet health scoring and alert generation. |
| `OpsDeckAssistant` | Library | On-device advisory MLX assistant with deterministic rule-based fallback. |
| `OpsDeckNode` | Library | Shared node controller for both windowed and headless modes, Unix control socket, CLI command runner, and diagnostics. |
| `OpsDeckUI` | Library | 6-tab SwiftUI interface (*Fleet*, *Roles*, *Health*, *Alerts*, *Assistant*, *Settings*), masked pairing code controls, deep Mac Inspector, and unreachable-reason popover. |
| `OpsDeckApp` | Executable | Thin macOS desktop entry point. |
| `opsdeckctl` | Executable | Headless node daemon and CLI helper bundled at `OpsDeck.app/Contents/MacOS/opsdeckctl`. |

## 3. Data Paths & Security Boundaries

- **Local State:** `~/Library/Application Support/OpsDeck/` (device identity keypair, paired peer registry, role plan history, optional untracked `fleet-addresses.json`).
- **Network Scope:** Local LAN (Thunderbolt, Ethernet, Wi-Fi via Bonjour or explicit host/IP) and optional Tailscale (`100.64.0.0/10` / `.ts.net`) peer links. Zero cloud telemetry or outbound internet requirements.
- **Safety Contract:** Role operations are strictly plan-only; OpsDeck never modifies remote system configuration or runs privileged commands. Remote process control is read-only by default.

## 4. Build, Test & Packaging Commands

```zsh
# Build & run isolated full test suite
swift build
OPSDECK_TEST_LOOPBACK=1 HF_HUB_OFFLINE=1 swift test -j 2

# Package arm64 release DMG (maps build paths, strips debug symbols, respects -j 2)
./scripts/build_dmg.sh

# Verify headless CLI
/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl --version
```

## 5. Visual & Design Lock

- Blurred-transparency native macOS chrome following System Light/Dark by default (plus `Dark`, `Light`, `HUDdy`, `HUDdy Slate`).
- Keep `docs/screenshots/` curated to `1` Retina hero + `3–5` Light/Dark views using synthetic fixture Macs only, with pairing codes and fingerprints never exposed.

## 6. Explicit Non-Goals

- No `sudo`, kernel extensions, or Python dependencies.
- No hardcoded hostnames, IPs, or pre-populated fleet entries.
- No autonomous remote system mutations.
