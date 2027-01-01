# OpsDeck Headless Node Setup

OpsDeck includes a native CLI, `opsdeckctl`, inside `OpsDeck.app/Contents/MacOS/opsdeckctl`.
It runs the same encrypted fleet node without opening a window, making it ideal for headless Mac minis, build hosts, or always-on servers.

## 1. Install OpsDeck.app on a Headless Mac

Download `OpsDeck-2.0.6.dmg` and copy it to the headless Mac (for example `example-mac.local`) over SSH:

```zsh
# Replace with your headless Mac's user and hostname:
TARGET="admin@example-mac.local"
KEY="$HOME/.ssh/<key-name>"  # use the SSH key filename for this Mac, which may be a custom name
DMG="$HOME/Downloads/OpsDeck-2.0.6.dmg"

scp -i "$KEY" "$DMG" "$TARGET:/tmp/OpsDeck-2.0.6.dmg"
ssh -t -i "$KEY" "$TARGET" '
  set -euo pipefail
  VOL="$(mktemp -d)"
  trap "hdiutil detach -quiet \"$VOL\" 2>/dev/null || true; rm -rf \"$VOL\" /tmp/OpsDeck-2.0.6.dmg" EXIT
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$VOL" /tmp/OpsDeck-2.0.6.dmg
  mkdir -p ~/Applications
  rm -rf ~/Applications/OpsDeck.app
  ditto "$VOL/OpsDeck.app" ~/Applications/OpsDeck.app
  codesign --verify --deep --strict ~/Applications/OpsDeck.app
  ~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl --version
'
```

## 2. Choose Auto-Start Mode

### Option A: Zero-Admin LaunchAgent (Starts at Login)

Needs no password or admin rights. Runs whenever the user is logged in:

```zsh
alias opsdeckctl=~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl
opsdeckctl agent install
opsdeckctl pair
```

### Option B: Reboot-Safe LaunchDaemon (Starts at Boot, Before Login)

Recommended for headless Macs that reboot unattended. Installs `/Library/LaunchDaemons/com.opsdeck.node.plist` running under your user account:

```zsh
sudo ~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl daemon install --user "$USER"
~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl daemon status
~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl pair
```

To uninstall later:

```zsh
sudo ~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl daemon uninstall
```

## 3. macOS Application Firewall & Diagnostics

If pairing times out, the macOS Application Firewall may be blocking incoming connections on port `47921`.
Run the built-in diagnostic tool on the headless Mac:

```zsh
~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl doctor
```

To allow OpsDeck through the macOS Application Firewall:

```zsh
sudo /usr/libexec/ApplicationFirewall/socketfilterfw \
  --add ~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl \
  --unblockapp ~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl
```

## 4. Pair & Plan Roles

In OpsDeck on your desktop Mac, open **Settings → Pairing** (or **Add Mac**) and enter the headless Mac's hostname (e.g. `example-mac.local`), port (`47921`), and the 6-digit code printed by `opsdeckctl pair`.

Run `opsdeckctl help` for all CLI commands. Every role change, removal, and undo asks `[y/n]`.
