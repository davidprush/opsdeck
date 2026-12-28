# GROK_CONTEXT — OpsDeck

> Concise, public-safe technical orientation for Grok Bot and other AI coding agents evaluating or extending OpsDeck.

## 1. Project Identity

- **Name:** OpsDeck (`com.opsdeck.app`)
- **Current Release:** `v2.0.3` (build `203`)
- **Platform:** Native macOS 15+ on Apple Silicon (`arm64`)
- **Language & Frameworks:** Swift 6.2, SwiftUI, AppKit, `mlx-swift`, `mlx-swift-lm`, Network.framework, CryptoKit.
- **Purpose:** Standalone, system-agnostic macOS fleet monitor, plan-only role manager, and on-device MLX health assistant with a bundled headless peer CLI (`opsdeckctl`).

## 2. Target & Module Architecture

Defined in `Package.swift`:

| Target | Kind | Role |
| :--- | :--- | :--- |
| `OpsDeckCore` | Library | Fleet data models, userland CPU/RAM/swap/GPU/disk/network/process sampler, alert rules, and undoable role planner. |
| `OpsDeckNetwork` | Library | Local Bonjour discovery, 6-digit code + signed identity key pairing, and encrypted peer telemetry sync. |
| `OpsDeckMLX` | Library | On-device advisory MLX assistant with deterministic rule-based fallback. |
| `OpsDeckUI` | Library | 6-tab SwiftUI interface (*Fleet*, *Roles*, *Health*, *Alerts*, *Assistant*, *Settings*) plus deep Mac Inspector and pairing sheets. |
| `OpsDeckApp` | Executable | Thin macOS desktop entry point. |
| `opsdeckctl` | Executable | Headless node daemon and CLI helper bundled at `OpsDeck.app/Contents/MacOS/opsdeckctl`. |

## 3. Data Paths & Security Boundaries

- **Local State:** `~/Library/Application Support/OpsDeck/` (device identity keypair, paired peer registry, role plan history).
- **Network Scope:** Local LAN only (Thunderbolt, Ethernet, Wi-Fi via Bonjour or explicit host/IP). Zero cloud telemetry or outbound internet requirements.
- **Safety Contract:** Role operations are strictly plan-only; OpsDeck never modifies remote system configuration or runs privileged commands.

## 4. Build, Test & Packaging Commands

```zsh
# Build & run full test suite
swift build
swift test

# Package arm64 release DMG (respects -j 2 for constrained RAM/swap hosts)
./scripts/build_dmg.sh

# Verify headless CLI
/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl --version
```

## 5. Visual & Design Lock

- Blurred-transparency native macOS chrome following System Light/Dark by default (plus `Dark`, `Light`, `HUDdy`, `HUDdy Slate`).
- Keep `docs/screenshots/` curated to `1` Retina hero + `4–6` Light/Dark views using synthetic fixture Macs only.

## 6. Explicit Non-Goals

- No `sudo`, LaunchDaemons, kernel extensions, or Python dependencies.
- No hardcoded hostnames, IPs, or pre-populated fleet entries.
- No autonomous remote system mutations.
