# Changelog

All notable changes to OpsDeck are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

OpsDeck is at version 1.0.0, build 1. The app does not store the source commit, so builds are told apart by the commit they were built from and by the SHA-256 of the app executable.

## [1.0.0 86bf964] - 2026-12-24

Prerelease, built from commit `86bf964` of the development repository.

### Added

- System is the default look and follows macOS light or dark, with new Dark and Light looks. Dark, Light, HUDdy and HUDdy Slate can be chosen in Settings, Appearance. The theme switch in the top bar is gone.

### Changed

- A saved HUDdy or HUDdy Slate look moves to System once on update. A later choice stays.

### Fixed

- The saved look is loaded on every launch, whichever tab opens first.
- A saved file that cannot be read is never written over.

## [1.0.0 1028b76] - 2026-12-23

Prerelease, built from commit `1028b76`. It includes the pairing and roster-trust fixes made after the version published on GitHub (`e8f46ce`).

### Added

- Native Swift and SwiftUI app for Apple Silicon that monitors a fleet of Macs and plans fleet roles, with six tabs: Fleet, Roles, Health, Alerts, Assistant and Settings, in the Slate and HUDdy themes.
- In-app pairing with a 6-digit code checked against each Mac's signed identity key, over Bonjour discovery (`_opsdeck._tcp`) or by entering the other Mac's hostname or IP address. Pairing inherits the rest of the other Mac's fleet.
- Fleet roles in five classes (Service, Pinned, Client, Capability and Label), with define, assign, move, share, merge, rename and undo. Changes update the shared role plan only, ask for `[y/n]` confirmation, and never change anything on a remote Mac.
- Fleet cards with link type, uptime, CPU, RAM, swap, GPU and assigned roles, a role assignment board, and a changes and events feed.
- Userland health sampler and alerts for reachability, swap, memory, thermal state and storage, with acknowledge.
- MLX Assistant that gives advisory role-placement hints and health summaries on device, and falls back to built-in rules when no usable local MLX model is cached.
- Optional read-only HiveDeck swarm-status tile.
- Headless node: `opsdeckctl` inside `OpsDeck.app`, sharing the fleet node and saved state with the window, with an optional per-user login agent, and fleet cards that label a Mac running headless.
- Standalone `OpsDeck.dmg` with the bundled MLX Metal library and the app icon.

### Changed

- Pairing requires proof of the identity key, bound to the challenge nonce of that exchange, and keeps a linked Mac's identity.
- Connections use mutual TLS, and a peer's TLS certificate is accepted only when it is bound to the Ed25519 identity that was paired. The Add Mac sheet, the fingerprint error and the local-network usage description no longer describe the link as TLS-pinned.
- Unenroll notices and relink requests need a dedicated signed statement bound to a fresh nonce, and are accepted only from linked Macs.
- A fleet card's kind (windowed or headless) is trusted only from a separate signed node-kind statement bound to the stored identity of the linked Mac. Otherwise the card shows `KIND UNKNOWN`.
- A roster received during pairing is treated as additions only. The Macs linked when a peer joined by pairing are remembered and protected from that peer's later rosters, and later rosters from Macs learned through fleet sync are restricted in the same way.
- Nearby Macs in the Add Mac form are filled with their resolved host and port.

### Security

- Closed the empty public-key exception in pairing.
- Signed the timestamp text that the wire carries, so signed statements cannot be replayed with a changed timestamp.

[1.0.0 86bf964]: https://github.com/davidprush/opsdeck/releases/tag/v1.0.0-86bf964
[1.0.0 1028b76]: https://github.com/davidprush/opsdeck/releases/tag/v1.0.0-1028b76
