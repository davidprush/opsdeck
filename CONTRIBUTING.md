# Contributing to OpsDeck

Thank you for your interest in contributing to OpsDeck. This guide covers development setup, module boundaries, testing requirements, and public-privacy rules.

## Development Setup

- **Platform:** Apple Silicon Mac (`arm64`) running **macOS 15.0+**.
- **Toolchain:** Xcode / Swift **6.2+** (`swift-tools-version: 6.2`).
- **Build & Test:**
  ```zsh
  swift build
  swift test
  ```
- **Release DMG Packaging:**
  ```zsh
  ./scripts/build_dmg.sh
  ```

## Architecture & Coding Standards

1. **System-Agnostic & Userland Only:** OpsDeck must never require `sudo`, root daemons, Python, or hardcoded fleet names/IPs. A fresh install shows only the local Mac.
2. **Plan-Only Role Changes:** Role moves, shares, and merges update the shared plan only — never execute unapproved remote mutations, always confirm changes, and preserve undo.
3. **Visual & Theme Lock:** Preserve established blurred-transparency chrome and theme palettes (`System`, `Dark`, `Light`, `HUDdy`, `HUDdy Slate`). Do not alter theme colors or backgrounds unless fixing a verified visual bug.
4. **Bundle `mlx.metallib`:** Ensure `scripts/build_dmg.sh` continues bundling the native MLX Metal shader library inside `OpsDeck.app`.

## Testing Requirements

- Add or update unit tests in `Tests/` for sampler, pairing, role-plan, or CLI changes.
- Run `swift test` and confirm zero timing flakes or warnings.
- Verify UI changes in both System Light and System Dark at 2x Retina with synthetic fixture Macs only.

## Privacy & Public-Sanitization Rules

Never commit private or environment-specific data:
- No API keys, pairing codes from real machines, private SSH/identity keys, or tokens.
- No real private IPv4/IPv6 addresses (use loopback `127.0.0.1`/`::1` or RFC 5737 ranges such as `192.0.2.0/24`).
- No personal usernames, home paths (`/Users/<name>`), real hostnames, or personal email addresses.
- Committed screenshots must use synthetic fixtures (`Mac Studio`, `MacBook Pro`, `MacBook Air`, `operator`) and contain zero EXIF metadata.

## Licensing

By contributing to OpsDeck, you agree that your contributions will be licensed under the **MIT License** (see [LICENSE](LICENSE)). Inherited attributions belong in [NOTICE](NOTICE) and [LICENSES/](LICENSES/).
