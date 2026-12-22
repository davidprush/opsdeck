# OpsDeck without a window

OpsDeck.app contains opsdeckctl. It runs the same fleet node as the window, with the same saved state in
~/Library/Application Support/OpsDeck/ and the same port, 47921. Only one of the two can run at a time.

## Install over SSH

Run this on a Mac that has OpsDeck.dmg. It installs OpsDeck on the other Mac over SSH. It needs an SSH key for the other Mac, and it
asks for no password and no admin rights there.

~~~zsh
MAC=user@other-mac.local
DMG=~/Downloads/OpsDeck.dmg
scp -q "$DMG" "$MAC":OpsDeck.dmg && ssh "$MAC" /bin/zsh -s <<'INSTALL'
set -e
volume=$(mktemp -d)
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$volume" ~/OpsDeck.dmg </dev/null
trap 'hdiutil detach -quiet "$volume"; rmdir "$volume"; rm -f ~/OpsDeck.dmg' EXIT
mkdir -p ~/Applications
rm -rf ~/Applications/OpsDeck.app
ditto "$volume/OpsDeck.app" ~/Applications/OpsDeck.app
codesign --verify --deep --strict ~/Applications/OpsDeck.app
~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl --version
echo "Installed: ~/Applications/OpsDeck.app"
INSTALL
~~~

## Run and link

On the other Mac, over SSH:

~~~zsh
alias opsdeckctl=~/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl
opsdeckctl agent install
opsdeckctl pair
~~~

agent install starts the node at login and restarts it if it quits. It is a per-user LaunchAgent. To run the node only
once, use opsdeckctl serve instead. In OpsDeck on your desk Mac, add a Mac with a name, the port and the code from
opsdeckctl pair.

macOS asks once, on the desktop of that Mac, whether OpsDeck may find devices on the local network. The answer needs no
password. Until someone allows it, linked Macs still reach that Mac, and it lists them as online while OpsDeck runs on
them. It cannot contact them itself, so they do not hear about a removal made there.

To open the OpsDeck window on that Mac later, first run opsdeckctl agent uninstall. After an update, run
opsdeckctl agent install again, because the running node is still the old version.

## Plan roles

Run opsdeckctl help for all commands. Each role change, removal and undo asks [y/n]. Nothing changes on a remote Mac,
except that a removed Mac also drops the link in its own OpsDeck. Undo restores that link.
