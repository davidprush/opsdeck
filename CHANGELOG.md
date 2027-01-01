# Changelog

All notable changes to OpsDeck are documented in this file.

## [2.0.6] (build 208) — 2027-01-01

### Added
- **Masked pairing code in Settings:** This Mac's 6-digit pairing code is masked by default in Settings until the user confirms Reveal, and a copied code clears automatically on a timer even after leaving Settings.
- **Full unreachable-reason popover & tooltip:** Hovering or clicking an unreachable peer's detail line on a Fleet card shows the full reason and every `host:port` tried, without truncating to one line.
- **Reproducible stripped release builds:** `scripts/build_dmg.sh` now applies Swift and C/C++ `-file-prefix-map` / `-debug-prefix-map` flags and runs `strip -S -x` before signing so private build paths are not embedded in shipped binaries.

### Changed
- **Offline card link pill:** Shows the real last link type on an offline Mac's card instead of a stale transport guess.
- **Fallback order for Tailscale peers:** Peers whose last working link was Tailscale, or that have no address on any of this Mac's current LAN subnets, now rank Tailscale alternates ahead of LAN addresses while still honoring any user-locked address order.
- **Off-main-actor Tailscale lookup:** `LocalNames` and `NodeReport` now share `LocalTailscaleAdvertisement`'s cached background lookup so `opsdeckctl pair` never blocks the main actor, and skip the Tailscale CLI under test runners.

## [2.0.5] (build 206) — 2026-12-31

### Added
- **Automatic peer rename refresh:** When a paired peer reports a new display name (via status response, its own roster entry, or Bonjour), OpsDeck updates its display name and initials monogram while keeping identity pinned to node ID and Ed25519 key, retaining old names in `nameAliases`, rewriting earlier event text, and logging `Renamed <old> → <new>`. User-set custom labels are preserved.
- **Launch name migration:** Persisted `reportedName` values are applied at launch without requiring re-pairing.
- **Automatic Tailscale address advertisement:** Each node advertises its own Tailscale IPv4 addresses and MagicDNS name in status responses and roster entries so peers learn and propagate them as fallback alternates.
- **Detailed unreachable reasons:** Unreachable peer cards explain when a peer is Tailscale-only on a Mac without Tailscale, or list every `host:port` tried.
- **Links strip Tailscale pill:** The Fleet header Links strip shows a blue Tailscale pill whenever a peer link uses Tailscale.

## [2.0.4] (build 205) — 2026-12-30

### Added
- **Ordered address fallback across mixed networks:** Users can configure and lock an ordered address list per peer, and automatic fallback preserves Tailscale endpoints within the candidate cap.
- **Tailscale link classification:** Connections over `100.64.0.0/10` or `.ts.net` classify as `Tailscale` instead of generic VPN, while keeping wire compatibility with older signed roster readers.
- **Loopback test listeners:** Test runs bind listeners to `127.0.0.1` and disable Bonjour so automated tests never trigger macOS firewall or privacy prompts.

## [2.0.3] — 2026-12-28

### Added
- **Network fallback & concurrent probing:** Timed-out `NWConnection` attempts cancel cleanly within bounds, `checkFleet()` probes peers concurrently, and working alternates become sticky without adopting loopback addresses.
- **Unified README Standard v2 & curated screenshots:** Added `GROK_CONTEXT.md`, `CONTRIBUTING.md`, and Retina Light/Dark screenshots.

## [2.0.2] — 2026-12-27

### Fixed
- **Pinned-peer detail telemetry authorization:** Authorized detail telemetry requests by pinned peer identity key rather than requiring matching fleet PSK alone.

## [2.0.1] — 2026-12-27

### Fixed
- **Large detail-telemetry TLS framing:** Fixed framed message reassembly for >80 KB detail telemetry payloads over TLS.

## [2.0.0] — 2026-12-27

### Added
- Native Apple Silicon macOS Swift + SwiftUI fleet monitor, plan-only role planner, on-device MLX advisory assistant, implicit TLS bound to Ed25519 keys, headless `opsdeckctl` CLI, and bundled third-party license attributions (`LICENSE`, `NOTICE`, `LICENSES/`).
