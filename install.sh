#!/bin/bash
# Skydive: sets up a Mac mini for the dashboard from ONE line pasted into Terminal on that Mac:
#
#     /bin/bash -c "$(curl -fsSL <where this file is published>/install.sh)" skydive <key>
#
# It says each step as it does it:
#
#   1. fetches the current Mac mini kit (the same signed file that kit updates use) and puts it
#      in the folder "Skydive Mac mini kit" on this Mac's Desktop. A kit that is already there
#      is brought up to date, never removed, and a newer one is kept as it is.
#   2. writes the key from the end of the line into the kit. The key is what lets only your
#      dashboard reach this Mac. It is in the line and nowhere on the internet.
#   3. if BlackHole 2ch is not on this Mac: fetches its installer from its developer, checks
#      that it is the developer's untouched file, and installs it. macOS asks for this Mac's
#      password, and the Mac has to restart once before BlackHole shows. So that nobody has
#      to remember what comes next, the kit is set to open by itself at the next login (the
#      same login item the start file makes; the start file then asks whether to keep it).
#   4. starts the kit ("2 - Start.command" in that folder). From then on the kit keeps itself
#      up to date: it looks for a newer signed kit every ten minutes.
#
# Pasting the same line again is always safe: it carries on from where things are. Without a
# key at the end it keeps the key the kit on this Mac already has.
# Anything after the key goes to the start file as it is, for someone setting up many Mac
# minis:   ... skydive <key> --name "Optimizer 3" --login yes
#
# It changes nothing else on this Mac, and sends nothing anywhere.

set -u

KITS_AT="https://raw.githubusercontent.com/Kalai-Aspire/agent-startup-kit/main/kit"   # where the kit is fetched from: filled in when this file is published
PKG_URL="https://existential.audio/downloads/BlackHole2ch-0.7.1.pkg"   # the developer's own installer
PKG_SHA256="57b540f27a3e29c37e310e01bee0fdfab76733087e47f997ef9dccf851400dcf"   # that file, unchanged
FOLDER="Skydive Mac mini kit"
PKG="1 - Install BlackHole.pkg"
START="2 - Start.command"
DRIVER="/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver"   # where BlackHole's installer puts it
AGENT_LABEL="com.skydive-click-to-talk.receiver"            # the start file's own login item
SETTLE=20             # seconds to wait for BlackHole to show after it is installed
ONLY="=https"         # nothing is ever fetched any other way
# For the tests on the dashboard computer: a folder served on 127.0.0.1 stands in for the
# internet, and nothing is installed.
TESTING="${SKYDIVE_KIT_TESTING:-0}"
if [ "$TESTING" = 1 ]; then
  KITS_AT="${SKYDIVE_KIT_FROM:-$KITS_AT}"
  PKG_URL="${SKYDIVE_KIT_PKG_FROM:-$PKG_URL}"
  DRIVER="${SKYDIVE_KIT_TEST_DRIVER:-/nowhere/BlackHole2ch.driver}"
  SETTLE=2
  ONLY="=http,https"
fi

say() { printf '%s\n' "$*"; }
step() { printf '\n%s\n' "$*"; }
stop() { say "$*"; exit 1; }
number_in() { local n; n="$(head -n 1 "$1" 2>/dev/null)"; case "$n" in ''|*[!0-9]*) n=0 ;; esac; printf '%s' "$n"; }
sum_of() { shasum -a 256 "$1" 2>/dev/null | awk '{print $1}'; }
fetch() {   # fetch <seconds allowed> <address> <file>
  curl -fsSL --proto "$ONLY" --max-time "$1" "$2" -o "$3"
}
as_admin() {   # the one step that needs this Mac's password
  if [ "$TESTING" = 1 ]; then "${SKYDIVE_KIT_TEST_SUDO:-false}" "$@"; else sudo "$@"; fi
}
show() {       # open a file as a double-click would
  if [ "$TESTING" = 1 ]; then say "    (test) would open: $(basename "$1")"; else open "$1"; fi
}

work=""   # the temporary folder: not inside main, so that it is still known when this ends

main() {
  local key="" kit new token pkg theirs mine verifier trusted first name sum waited

  # The key is the first thing after the line's own name, unless options come straight away.
  case "${1:-}" in ""|--*) ;; *) key="$1"; shift ;; esac

  say "Skydive: setting up this Mac mini."
  [ "$(uname -s)" = "Darwin" ] || stop "This is for a Mac. Nothing was done."
  [ "$(id -u)" != 0 ] || stop "Paste the line as the user who is logged in on this Mac, without sudo. Nothing was done."
  case "$KITS_AT" in
    https://*) ;;
    http://127.0.0.1:*) [ "$TESTING" = 1 ] || stop "This file does not know where the kit is. Nothing was done." ;;
    *) stop "This file does not know where the kit is. Nothing was done." ;;
  esac
  KITS_AT="${KITS_AT%/}"

  # ---------- 1. the kit, on the Desktop ----------

  kit="$HOME/Desktop/$FOLDER"
  step "1. The kit goes in \"$FOLDER\" on the Desktop."
  say "   (If macOS asks whether Terminal may use the Desktop folder: Allow.)"
  if ! mkdir -p "$kit/parts" 2>/dev/null || ! touch "$kit/parts/.setting-up" 2>/dev/null; then
    say "macOS did not let Terminal put a folder on the Desktop."
    say "Allow it in System Settings > Privacy & Security > Files and Folders > Terminal > Desktop Folder,"
    say "then paste the same line again."
    exit 1
  fi
  rm -f "$kit/parts/.setting-up"

  work="$(mktemp -d "${TMPDIR:-/tmp}/skydive-setup.XXXXXX")" || stop "This Mac has no room for a temporary folder. Nothing was done."
  trap '[ -n "$work" ] && rm -rf "$work"' EXIT
  trap 'exit 130' INT TERM HUP
  new="$work/new"

  if ! fetch 30 "$KITS_AT/serial.txt" "$work/serial.txt" || ! fetch 300 "$KITS_AT/bundle.tgz" "$work/bundle.tgz" \
     || ! fetch 30 "$KITS_AT/bundle.sig" "$work/bundle.sig"; then
    say "The kit could not be fetched (see above). Check that this Mac is on the internet, then paste the same line again."
    exit 1
  fi
  if ! mkdir -p "$new" || ! tar -xzf "$work/bundle.tgz" -C "$new" 2>/dev/null; then
    stop "The kit that was fetched could not be opened. Paste the same line again."
  fi
  for name in "$START" parts/skydive-receiver parts/skydive-watcher parts/kit-public-key.txt parts/kit-serial.txt; do
    [ -s "$new/$name" ] || stop "The kit that was fetched is not whole (\"$name\" is missing). Nothing was changed."
  done
  chmod 755 "$new/$START" "$new/parts/skydive-receiver" "$new/parts/skydive-watcher" 2>/dev/null
  if ! /bin/bash -n "$new/$START" 2>/dev/null || ! "$new/parts/skydive-receiver" --help >/dev/null 2>&1 \
     || ! "$new/parts/skydive-watcher" --help >/dev/null 2>&1; then
    say "The kit's programs do not run on this Mac (macOS $(sw_vers -productVersion 2>/dev/null))."
    say "They need an Apple silicon Mac with macOS 26 or later. Nothing was changed."
    exit 1
  fi
  # Signed by the dashboard computer? A Mac that already has a kit checks against the key THAT
  # kit trusts, with that kit's own program, so nothing from elsewhere can replace it. A Mac
  # with no kit yet has no key to check against: it takes the kit this address gives it, and
  # checks only that it arrived whole. From then on it, too, takes nothing but signed kits.
  verifier="$new/parts/skydive-watcher"; trusted="$new/parts/kit-public-key.txt"; first=1
  if [ -s "$kit/parts/kit-public-key.txt" ] && "$kit/parts/skydive-watcher" --help >/dev/null 2>&1; then
    verifier="$kit/parts/skydive-watcher"; trusted="$kit/parts/kit-public-key.txt"; first=0
  fi
  if ! "$verifier" --kit-verify "$trusted" "$work/bundle.tgz" "$work/bundle.sig" >/dev/null 2>&1; then
    if [ "$first" = 1 ]; then stop "The kit did not arrive whole (its signature does not fit it). Paste the same line again."; fi
    say "The kit that was fetched is NOT signed with the key the kit on this Mac trusts, so nothing was changed."
    say "(If the dashboard computer's key was replaced on purpose: move the \"$FOLDER\" folder on the"
    say "Desktop to the Trash and paste the line again.)"
    exit 1
  fi

  theirs="$(number_in "$new/parts/kit-serial.txt")"
  mine="$(number_in "$kit/parts/kit-serial.txt")"
  if [ "$mine" -ge "$theirs" ] && [ -s "$kit/$START" ] && [ -s "$kit/parts/skydive-receiver" ] && [ -s "$kit/parts/skydive-watcher" ]; then
    say "   This Mac already has this kit, or a newer one (made $(head -n 1 "$kit/parts/version.txt" 2>/dev/null)). It is kept."
  else
    # Each file by a rename, so a kit that is running here never sees half a file.
    while IFS= read -r name; do
      name="${name#./}"
      [ -n "$name" ] || continue
      mkdir -p "$(dirname "$kit/$name")" && cp -p "$new/$name" "$kit/$name.new" && mv -f "$kit/$name.new" "$kit/$name" \
        || stop "\"$name\" could not be put in the folder on the Desktop (see above). Paste the same line again."
    done <<EOF
$(cd "$new" && find . -type f)
EOF
    say "   Done: the kit made $(head -n 1 "$kit/parts/version.txt" 2>/dev/null)."
  fi

  # ---------- 2. the key ----------

  token="$kit/parts/skydive-token.txt"
  step "2. The key that lets only your dashboard reach this Mac."
  if [ -n "$key" ]; then
    ( umask 077; printf '%s\n' "$key" > "$token.new" ) && mv -f "$token.new" "$token" \
      || stop "The key could not be written into the folder on the Desktop (see above)."
    chmod 600 "$token" 2>/dev/null
    say "   Done: it is in the kit now."
  elif [ -s "$token" ]; then
    say "   The line had no key at its end. The key the kit on this Mac already has is kept."
  else
    say "   The line was pasted without the key at its end, and this Mac has none yet."
    say "   Copy the WHOLE line again, to its very last character, and paste it."
    exit 1
  fi

  # ---------- 3. BlackHole ----------

  has_blackhole() { "$kit/parts/skydive-receiver" --list-devices 2>/dev/null | grep -q '"BlackHole 2ch"'; }
  # The kit opens by itself at the next login, in a Terminal window, exactly as a double-click
  # would: the login item the start file itself writes, word for word. Once it is running, the
  # start file asks whether to keep starting that way, and removes this if the answer is no.
  open_at_login() {
    local agent="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist" escaped
    escaped="$(printf '%s' "$kit/$START" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
    mkdir -p "$(dirname "$agent")" 2>/dev/null || return 1
    cat > "$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$AGENT_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>-c</string>
    <string>sleep 10; exec /usr/bin/open -a Terminal "\$1"</string>
    <string>skydive-kit</string>
    <string>$escaped</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
PLIST
    plutil -lint "$agent" >/dev/null 2>&1 || { rm -f "$agent"; return 1; }
  }
  restart_then() {
    say "RESTART THIS MAC NOW (Apple menu > Restart)."
    if open_at_login; then
      say "After the restart, once this Mac is logged in, the kit opens by itself in a window like"
      say "this one and carries on. (If no window has opened after a minute: double-click"
      say "\"$START\" in the \"$FOLDER\" folder on the Desktop.)"
    else
      say "After the restart: double-click \"$START\" in the \"$FOLDER\" folder on the Desktop,"
      say "or paste the same line again."
    fi
  }
  step "3. BlackHole 2ch, which is how Skydive hears the dashboard."
  if has_blackhole; then
    say "   It is already on this Mac."
  elif [ -d "$DRIVER" ]; then
    say "   It is installed, but does not show as a sound device until this Mac has restarted."
    restart_then
    exit 0
  else
    pkg="$kit/$PKG"
    if [ "$(sum_of "$pkg")" != "$PKG_SHA256" ]; then
      say "   Fetching its installer from its developer (existential.audio) ..."
      if ! fetch 120 "$PKG_URL" "$work/blackhole.pkg"; then
        say "Its installer could not be fetched (see above). Paste the same line again in a while."
        say "If it still cannot be fetched, copy \"$PKG\" from the kit folder on the"
        say "dashboard computer into the \"$FOLDER\" folder on this Mac's Desktop, then paste the line again."
        exit 1
      fi
      sum="$(sum_of "$work/blackhole.pkg")"
      if [ "$sum" != "$PKG_SHA256" ]; then
        say "What came is not the developer's file this kit was made with, so it was thrown away and"
        say "nothing was installed. Copy \"$PKG\" from the kit folder on the dashboard"
        say "computer into the \"$FOLDER\" folder on this Mac's Desktop, then paste the line again."
        exit 1
      fi
      cp "$work/blackhole.pkg" "$pkg.new" && mv -f "$pkg.new" "$pkg" || stop "The installer could not be kept in the folder on the Desktop (see above)."
      chmod 644 "$pkg" 2>/dev/null
    fi
    say "   Installing it. macOS asks for this Mac's password: type it and press Return."
    say "   (Nothing shows while you type. That is how Terminal takes a password.)"
    if as_admin /usr/sbin/installer -pkg "$pkg" -target /; then
      waited=0
      while ! has_blackhole && [ "$waited" -lt "$SETTLE" ]; do sleep 1; waited=$((waited + 1)); done
      if ! has_blackhole; then
        say "   BlackHole is installed. It shows as a sound device once this Mac has restarted."
        restart_then
        exit 0
      fi
      say "   Done: it is installed and showing."
    else
      say "   It could not be installed from here (see above), so its installer is opened instead."
      show "$pkg"
      say "Follow the installer (it asks for an administrator's name and password). When it has finished:"
      restart_then
      exit 0
    fi
  fi

  # ---------- 4. start ----------

  step "4. Starting the kit. From here on this window is the kit's own: leave it open."
  say
  rm -rf "$work"
  trap - EXIT INT TERM HUP
  exec /bin/bash "$kit/$START" "$@"
}

main "$@"
