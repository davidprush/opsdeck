# OpsDeck without a window

OpsDeck.app contains opsdeckctl. It runs the same fleet node as the window, with the same saved state in
~/Library/Application Support/OpsDeck/ and the same port, 47921. Only one of the two can run at a time.

## Install over SSH

Paste this on a desk Mac. It installs OpsDeck on the headless Mac, for the local account there.
There is nothing to edit for the key: it reads this Mac's own name and uses the one private key in ~/.ssh whose
file name contains that name, compared without regard to case. If no key or more than one key matches, it stops and
changes nothing; set OPSDECK_SSH_KEY to choose the key yourself. It takes OpsDeck.dmg from the OpsDeck repo's dist
folder, ~/Downloads or ~/Desktop, in that order. The headless Mac to install on must be given in OPSDECK_TARGET, as
account@host. Without it, the block stops before it copies anything.

If OpsDeck is already installed there, the headless Mac asks [y/n] before it is replaced. Anything but y changes nothing. It
asks for no password and no admin rights. If the key is missing or not accepted, or the headless Mac's host key is not known
yet, it stops.

~~~zsh
( set -e -o pipefail
  cd ~
  stop() { print -r -- "STOP: $*"; exit 1; }
  here="${OPSDECK_TEST_HOST:-${(L)$(/usr/sbin/scutil --get LocalHostName 2>/dev/null || /bin/hostname -s)}}"
  here="${(L)here}"
  here="${here%.local}"
  if [[ -n "${OPSDECK_SSH_KEY:-}" ]]; then
    key=$OPSDECK_SSH_KEY
  else
    [[ -n "$here" ]] || stop "could not read this Mac's name. Set OPSDECK_SSH_KEY to the key for this Mac. Nothing changed."
    matches=()
    for f in ~/.ssh/*(N-.); do
      name="${(L)${f:t}}"
      [[ "$name" == *.pub ]] && continue
      [[ "$name" == *id_ed25519 || "$name" == *id_ecdsa || "$name" == *id_rsa ]] || continue
      [[ "$name" == *"$here"* ]] && matches+=("$f")
    done
    (( ${#matches} == 1 )) || stop "${#matches} SSH keys in ~/.ssh have this Mac's name ('$here') in the file name. Set OPSDECK_SSH_KEY to the key for this Mac. Nothing changed."
    key=$matches[1]
  fi
  [[ -r "$key" ]] || stop "$key is missing. Nothing changed."
  dmg=""
  for file in /Users/Shared/GrokProjects/opsdeck/dist/OpsDeck.dmg ~/Downloads/OpsDeck.dmg ~/Desktop/OpsDeck.dmg; do
    if [[ -r "$file" ]]; then dmg="$file"; break; fi
  done
  [[ -n "$dmg" ]] || stop "no OpsDeck.dmg on this Mac. Put it in ~/Downloads and paste this again. Nothing changed."
  target="${OPSDECK_TARGET:-}"
  [[ -n "$target" ]] || stop "set OPSDECK_TARGET to the headless Mac, as account@host, and paste this again. Nothing changed."
  copy="OpsDeck-install-$$.dmg"
  opts=(-i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10)
  script="$(/bin/cat <<'INSTALL'
set -e
app=~/Applications/OpsDeck.app
dmg=~/"$1"
volume=""
cleanup() {
  if [[ -n "$volume" ]]; then
    hdiutil detach -quiet "$volume" || true
    rmdir "$volume" || true
  fi
  rm -f "$dmg"
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM
if [[ -e "$app" || -L "$app" ]]; then
  answer=n
  if (: </dev/tty) 2>/dev/null; then
    print -n -- "Replace ~/Applications/OpsDeck.app on this Mac ($(hostname -s))? [y/n] " >/dev/tty
    read -r answer </dev/tty || answer=n
  fi
  case "$answer" in
    y|Y) ;;
    *) print -r -- "No change made."; exit 0 ;;
  esac
fi
volume="$(mktemp -d)"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$volume" "$dmg" </dev/null
mkdir -p ~/Applications
rm -rf "$app"
ditto "$volume/OpsDeck.app" "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/opsdeckctl" --version
print -r -- "Installed: ~/Applications/OpsDeck.app"
INSTALL
)"
  print -r -- "Copying $dmg to $target"
  /usr/bin/scp -o LogLevel=ERROR "${opts[@]}" "$dmg" "$target:$copy" >/dev/null || stop "could not copy to $target with $key. The installed app was not changed."
  /usr/bin/ssh -t -o LogLevel=ERROR "${opts[@]}" "$target" "/bin/zsh -c ${(qq)script} opsdeck-install ${(qq)copy}" || stop "the install on $target did not finish."
)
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
