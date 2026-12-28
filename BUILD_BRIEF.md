# OpsDeck v1 — Build Brief

## Goal
Build **OpsDeck v1**, a new native macOS Apple Silicon Swift + SwiftUI + MLX desktop app that is the independent successor to Ops Centre, modeled on the HiveDeck template (standard drag-to-Applications DMG, pure userland, zero admin prompts, 6-digit pairing code with a signed identity key check, Slate / HUDdy visual language).

## Approved Done Criterion
Install OpsDeck.dmg on any 2+ Apple Silicon Macs with zero system password prompts, link them in the app over Thunderbolt, Ethernet or Wi-Fi with a 6-digit code checked against each Mac's signed identity key, define, assign, move and merge Ops Centre style fleet roles and add or remove systems from one interface that also shows the Ops Centre tools natively, and keep the app fully usable after relaunch and while any linked Mac is unavailable.

## Locked Decisions (Dec 22, 2026, 6:28 AM ET)
- **Name**: OpsDeck (`com.opsdeck.app`, Bonjour `_opsdeck._tcp`, default port `47921`, distinct from HiveDeck `47821` / `_hivedeck._tcp`).
- **Independence**: Fully independent of the current Ops Centre. Own userland health sampler, own 6-digit pairing code with a signed identity key check, does not read Ops collector data.
- **Role model**: User-defined Ops Centre style fleet roles across 5 classes (`service`, `pinned`, `client`, `capability`, `label`). Ships with no built-in fleet and no predefined roles required. Fresh install shows only this Mac's local node.
- **v1 Actions**: Monitor and plan roles only. Never makes changes on remote Macs. Role moves/shares/merges update the shared role plan only, ask for `[y/n]` confirmation, and can be undone.
- **v1 Tools**: Native Health and Alerts only. Models, Relocation, Deploy drift, and Keys are out of scope for v1.
- **MLX Assistant (v1)**: On-device role-placement hints and health summaries, advisory only, never acts. Hints can be added to the role plan only after confirmation. Uses native `mlx-swift` / `mlx-swift-lm` with bundled `mlx.metallib`; falls back honestly to a deterministic on-device advisor when no local MLX model is cached.
- **Optional HiveDeck tile**: Read-only swarm-status tile that links to HiveDeck; stays hidden or unavailable when HiveDeck is absent without affecting OpsDeck.
- **System-agnostic**: Zero real hostnames, IPs, usernames, or personal fleet data in repo, defaults, or UI. Generic Mac names in fixtures only.
- **Packaging**: Standard drag-to-Applications `dist/OpsDeck.dmg`, pure userland, zero admin prompts, zero sudo, zero LaunchDaemons, zero powermetrics.

## Environment & Hard Rules
- Build host: Apple Silicon macOS build host (Apple Silicon, macOS 27.2.1, Swift 6.4.2, Xcode 27.2).
- Swap cap: keep swap under 2048 MB; build with `-j 2`; record swap before, peak, and after.
- No GitHub remote, no push until verified live.
- Do not modify `hivedeck`, `modular-baselines`, or any `ops-*` repo.
- Scrub secrets and real IPv4/IPv6 addresses; run `gitleaks`.

## Modules
`OpsDeckCore`, `OpsDeckLink`, `OpsDeckTelemetry`, `OpsDeckRoles`, `OpsDeckHealth`, `OpsDeckAssistant`, `OpsDeckUI`, `OpsDeckApp`.

## Testing Contract
1. `swift test` unit tests covering identity/crypto, role classes/planning/merge/undo, held roles on offline peers, hysteresis & flat epoch, atomic persistence, unenroll & local node invariant, inherited membership, health/alerts, assistant fallback, and two-instance live local pairing + sync.
2. Real Aqua GUI renders at `1440x900`, `1280x800`, and `860x640` in both Slate and HUDdy themes (plus key sub-tabs).
3. Persistence across relaunch and offline peer verification.
4. Clean DMG install simulation: mount `dist/OpsDeck.dmg`, copy to temp Applications directory, verify standalone launch with zero password prompts.
5. `codesign --verify --deep --strict` and `gitleaks` security audit.
