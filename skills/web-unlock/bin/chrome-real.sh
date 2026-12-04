#!/usr/bin/env bash
# web-unlock: a REAL, headed Chrome in its OWN automation profile, with CDP on a fixed port.
#
# Why this shape (passes Cloudflare Turnstile where default automation browsers loop):
#  - Chrome 136+ ignores --remote-debugging-port on the default profile, so a separate --user-data-dir is required
#    (this is also what the Chrome DevTools team recommends).
#  - A FIXED port does not turn on navigator.webdriver (port 0, --headless and --remote-debugging-pipe do).
#    --disable-blink-features=AutomationControlled keeps it off.
#  - Headed uses the real GPU; headless falls back to a software renderer that anti-bot scripts flag.
#  - The profile starts EMPTY and has its own logins. Never copy cookies or Local Storage from your main profile:
#    Google accounts use device-bound session credentials (DBSC) and treat a copied cookie as theft, which can sign
#    you out of your main browser too.
#  - Port 9223 by default, because 9222 is what your main Chrome uses when you enable chrome://inspect remote debugging.
#  - It starts with no window and opens tabs in the background, so it does not steal focus (macOS: open -g).
#  - On macOS it prefers Google Chrome Beta when installed: a separate app bundle, so links you click elsewhere keep
#    opening in your main Chrome. Any Chrome or Chromium works; set CHROME_REAL_APP.
#
# Usage:
#   chrome-real.sh start [url]        start (or reuse) the automation Chrome; url opens in a background tab
#   chrome-real.sh start --fresh      recreate the EMPTY profile (loses its logins; refused while running)
#   chrome-real.sh login [url]        open url (default accounts.google.com) in the FOREGROUND to sign in once by hand
#   chrome-real.sh status | stop
# Env: CHROME_REAL_PORT (default 9223), CHROME_REAL_PROFILE (default ~/.chrome-automation-profile),
#      CHROME_REAL_APP (macOS: path to a .app; Linux: path or name of the Chrome binary)
# Optional, on your server: CHROME_REAL_REMOTE=1 runs this Chrome in the container "web-unlock-chrome" on the
#      server in WEB_UNLOCK_REMOTE (made by bin/remote.sh setup <server> --docker --chrome) and opens an ssh tunnel,
#      so 127.0.0.1:$CHROME_REAL_PORT here is that Chrome's CDP. Nothing changes for cdp.mjs. Extra commands:
#      chrome-real.sh vnc-password (copies the server screen's VNC password to the clipboard).
#      CHROME_REAL_VNC_PORT (default 5901): local port of the server screen (vnc://localhost:5901).
# Then: node bin/cdp.mjs <url> --title  |  playwright connectOverCDP('http://127.0.0.1:9223')  |  agent-browser --cdp 9223 ...
# Platforms: macOS and Linux. Windows is not supported by this script.
set -uo pipefail
# Find this script's real folder, following symlinks (readlink without -f works on macOS bash 3.2 too).
_self="$0"; _n=0
while [ -L "$_self" ] && [ $_n -lt 40 ]; do _n=$((_n+1)); _l="$(readlink "$_self")"; case "$_l" in /*) _self="$_l";; *) _self="$(dirname "$_self")/$_l";; esac; done
HERE="$(cd "$(dirname "$_self")" && pwd)"; SKILL="$(dirname "$HERE")"
# shellcheck source=../lib/config.sh
. "$SKILL/lib/config.sh"
# Only the browser settings, not exported: Chrome must not inherit the API keys in the env file.
wu_load_env local CHROME_REAL_PORT CHROME_REAL_PROFILE CHROME_REAL_APP CHROME_REAL_REMOTE CHROME_REAL_VNC_PORT \
  WEB_UNLOCK_REMOTE WEB_UNLOCK_REMOTE_DOCKER
OS="$(uname -s 2>/dev/null || echo unknown)"
DST="${CHROME_REAL_PROFILE:-$HOME/.chrome-automation-profile}"
PORT="${CHROME_REAL_PORT:-9223}"
LOG="$DST/chrome-real.log"
MARKER=".created-by-chrome-real"

case "$OS" in
  Darwin)
    if [ -n "${CHROME_REAL_APP:-}" ]; then APP="$CHROME_REAL_APP"
    elif [ -d "/Applications/Google Chrome Beta.app" ]; then APP="/Applications/Google Chrome Beta.app"
    else APP="/Applications/Google Chrome.app"; fi
    BIN="$APP/Contents/MacOS/$(basename "$APP" .app)"
    REAL_PROFILES="$HOME/Library/Application Support/Google/Chrome:$HOME/Library/Application Support/Google/Chrome Beta:$HOME/Library/Application Support/Chromium" ;;
  Linux)
    BIN="${CHROME_REAL_APP:-}"
    if [ -z "$BIN" ]; then for c in google-chrome-beta google-chrome google-chrome-stable chromium chromium-browser; do
      command -v "$c" >/dev/null && { BIN="$(command -v "$c")"; break; }; done; fi
    [ -n "$BIN" ] && [ "${BIN#/}" = "$BIN" ] && command -v "$BIN" >/dev/null && BIN="$(command -v "$BIN")"
    REAL_PROFILES="$HOME/.config/google-chrome:$HOME/.config/google-chrome-beta:$HOME/.config/chromium" ;;
  *) BIN=""; REAL_PROFILES="" ;;
esac

# Never point the automation profile at a real browser profile.
IFS=: read -r -a _real <<< "$REAL_PROFILES"
for r in "${_real[@]:-}"; do
  [ -n "$r" ] || continue
  case "$DST" in "$r"|"$r"/*) echo "REFUSED: CHROME_REAL_PROFILE points at a real browser profile ($DST). Use a separate folder."; exit 2;; esac
done
[ "$PORT" = 9222 ] && echo "WARNING: port 9222 is usually your main Chrome's remote debugging port. Prefer 9223." >&2

port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; }
# pid of the MAIN process of this profile (not the helpers)
pid_of() {
  [ -n "$BIN" ] || return 0
  # One awk that gets the profile through the environment. A grep with the profile on its own command
  # line is in the ps list too, and it matched itself: every call "found" a Chrome that was not there.
  ps axo pid=,command= 2>/dev/null | WU_NEEDLE="--user-data-dir=$DST" awk '
    BEGIN { n = ENVIRON["WU_NEEDLE"]; l = length(n) }
    { i = index($0, n); if (!i) next
      c = substr($0, i + l, 1); if (c != "" && c != " ") next     # the same folder, not one that starts like it
      if (index(tolower($0), "helper") || index($0, "--type=")) next
      print $1; exit }' || true
}
# open a URL in a new tab; background unless $2 = false (CDP Target.createTarget). Needs Node 22+ (global WebSocket).
open_tab() {
  node -e '
    const [port,url,bg]=process.argv.slice(1);
    (async()=>{ const v=await (await fetch(`http://127.0.0.1:${port}/json/version`)).json();
      const ws=new WebSocket(v.webSocketDebuggerUrl);
      ws.onopen=()=>ws.send(JSON.stringify({id:1,method:"Target.createTarget",params:{url,background:bg!=="false"}}));
      ws.onmessage=e=>{const m=JSON.parse(e.data); if(m.id===1){console.log(m.error?("FAILED: "+m.error.message):("tab "+m.result.targetId+" -> "+url)); ws.close(); process.exit(m.error?1:0);}};
      ws.onerror=e=>{console.log("FAILED ws: "+(e.message||e)); process.exit(1)};
      setTimeout(()=>{console.log("FAILED: timeout"); process.exit(1)},10000);
    })().catch(e=>{console.log("FAILED: "+e.message); process.exit(1)});' "$PORT" "$1" "${2:-true}"
}
# login is the only case where the window SHOULD come to the front
activate() { [ "$OS" = Darwin ] && osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $1) to true" >/dev/null 2>&1 || true; }
launch() {
  local flags=(--user-data-dir="$DST" --remote-debugging-port="$PORT" --no-first-run --no-default-browser-check
    --disable-blink-features=AutomationControlled --disable-backgrounding-occluded-windows
    --disable-renderer-backgrounding --disable-background-timer-throttling --window-size=1280,900 --no-startup-window)
  if [ "$OS" = Darwin ]; then
    # -g: do not bring Chrome to the front; -n: a new instance (your main Chrome is untouched).
    open -g -n -a "$APP" --stdout "$LOG" --stderr "$LOG" --args "${flags[@]}"
  else
    nohup "$BIN" "${flags[@]}" >>"$LOG" 2>&1 &
  fi
}

# Optional: the same Chrome in a container on your server (CHROME_REAL_REMOTE=1). The container's CDP and VNC
# listen only on the server's 127.0.0.1; an ssh tunnel brings them here. Logins stay in the server's volume.
if [ "${CHROME_REAL_REMOTE:-}" = 1 ]; then
  # shellcheck source=../lib/remote.sh
  . "$SKILL/lib/remote.sh"
  wu_remote_ok || { echo "FAILED: CHROME_REAL_REMOTE=1 needs WEB_UNLOCK_REMOTE (the server's ssh name) in $ENV_FILE"; exit 1; }
  SRV="$WEB_UNLOCK_REMOTE"; VNC="${CHROME_REAL_VNC_PORT:-5901}"
  SOCK="${TMPDIR:-/tmp}"; SOCK="${SOCK%/}/wu-cr-$PORT.sock"
  DQ="$(wu_squote "${WEB_UNLOCK_REMOTE_DOCKER:-docker}")"
  wu_ssh_argv
  rsh() { "${SSH_ARGV[@]}" -- "$SRV" "sh -s"; }   # runs the script on stdin on the server
  tunnel_up() { "${SSH_ARGV[@]}" -S "$SOCK" -O check -- "$SRV" >/dev/null 2>&1 </dev/null; }
  cmd="${1:-status}"; shift || true
  LOGIN=0; if [ "$cmd" = login ]; then LOGIN=1; cmd=start; set -- "${1:-https://accounts.google.com/}"; fi
  case "$cmd" in
    start)
      URL=""; for a in "$@"; do case "$a" in
        --fresh) echo "REFUSED: --fresh on the server deletes its logins. To start over, remove the volume yourself: docker rm -f web-unlock-chrome && docker volume rm web-unlock-chrome-profile, then remote.sh setup $SRV --docker --chrome"; exit 2;;
        *) URL="$a";; esac; done
      MINMB="${WEB_UNLOCK_REMOTE_CHROME_MIN_MB:-1536}"; case "$MINMB" in ''|*[!0-9]*) MINMB=1536;; esac
      out="$(printf '%s\n' "D=$DQ" "MIN=$MINMB" '
s=$($D inspect -f "{{.State.Running}}" web-unlock-chrome 2>/dev/null) || { echo "WU-CHROME missing"; exit 3; }
if [ "$s" != true ] && [ -r /proc/meminfo ]; then   # do not start Chrome if the server lacks room for it: the other services come first
  av=$(awk "/^MemAvailable:/ {print int(\$2/1024)}" /proc/meminfo)
  if [ -n "$av" ] && [ "$av" -lt "$MIN" ]; then echo "WU-CHROME low-memory $av"; exit 7; fi
fi
if [ "$s" != true ]; then $D start web-unlock-chrome >/dev/null 2>&1 || { echo "WU-CHROME start-failed"; exit 4; }; fi
i=0
while [ $i -lt 80 ]; do   # the container first waits up to 60 s for the browser slot (CHROME_LOCK_WAIT), then starts Chrome
  if $D exec web-unlock-chrome curl -sf -o /dev/null http://127.0.0.1:9222/json/version 2>/dev/null; then echo "WU-CHROME ready"; exit 0; fi
  r=$($D inspect -f "{{.State.Running}} {{.State.ExitCode}}" web-unlock-chrome 2>/dev/null)
  case "$r" in false*) echo "WU-CHROME exited ${r#* }"; exit 5;; esac
  sleep 1; i=$((i+1))
done
echo "WU-CHROME timeout"; exit 6' | rsh 2>&1)"; rc=$?
      st="$(printf '%s\n' "$out" | sed -n 's/^WU-CHROME //p' | tail -n 1)"
      case "$st" in
        ready) ;;
        missing) echo "FAILED: no container web-unlock-chrome on $SRV. Make it with: bin/remote.sh setup $SRV --docker --chrome"; exit 1;;
        low-memory*) echo "REFUSED low-memory: $SRV has ${st#low-memory } MB free and Chrome needs ${MINMB} MB (WEB_UNLOCK_REMOTE_CHROME_MIN_MB). The server's other services come first; try later or free memory there."; exit 1;;
        "exited 75") echo "FAILED remote-busy: the server's browser slot is taken (a fetch pass is running). Try again in a minute."; exit 1;;
        "") echo "FAILED: cannot reach $SRV over ssh (exit $rc): $(printf '%s\n' "$out" | tail -n 1 | cut -c1-160)"; exit 1;;
        *) echo "FAILED: the Chrome container on $SRV did not come up ($st). Logs: docker logs web-unlock-chrome"; exit 1;;
      esac
      if ! tunnel_up; then
        if port_open; then echo "REFUSED: port $PORT is already used on this computer (the local automation Chrome?). Stop it or set CHROME_REAL_PORT."; exit 1; fi
        "${SSH_ARGV[@]}" -M -S "$SOCK" -f -N -o ExitOnForwardFailure=yes \
          -L "127.0.0.1:$PORT:127.0.0.1:9223" -L "127.0.0.1:$VNC:127.0.0.1:5901" -- "$SRV" </dev/null \
          || { echo "FAILED: the ssh tunnel to $SRV did not open (ports $PORT and $VNC here must be free)"; exit 1; }
      fi
      for _ in $(seq 1 20); do port_open && break; sleep 0.5; done
      port_open || { echo "FAILED: the tunnel is up but 127.0.0.1:$PORT does not answer"; exit 1; }
      echo "OK automation Chrome (headed, on $SRV) | cdp http://127.0.0.1:$PORT | screen vnc://localhost:$VNC | stops after 15 min unused"
      if [ "$LOGIN" = 1 ]; then
        open_tab "$URL" false
        if [ "$OS" = Darwin ]; then open "vnc://localhost:$VNC" 2>/dev/null || true; fi
        echo "sign in on the server's screen (vnc://localhost:$VNC); its password: bin/chrome-real.sh vnc-password copies it to the clipboard"
      elif [ -n "$URL" ]; then open_tab "$URL"; fi
      echo "next: node $HERE/cdp.mjs <url> --title   |   connectOverCDP('http://127.0.0.1:$PORT')" ;;
    status)
      t="down"; tunnel_up && t="up"
      s="$(printf '%s\n' "D=$DQ" '$D inspect -f "{{.State.Status}}" web-unlock-chrome 2>/dev/null || echo missing' | rsh 2>/dev/null | tail -n 1)"
      echo "server $SRV | container ${s:-unreachable} | tunnel $t | cdp 127.0.0.1:$PORT | screen vnc://localhost:$VNC" ;;
    stop)
      tunnel_up && "${SSH_ARGV[@]}" -S "$SOCK" -O exit -- "$SRV" >/dev/null 2>&1 </dev/null
      printf '%s\n' "D=$DQ" '$D stop -t 20 web-unlock-chrome >/dev/null 2>&1; echo "WU-CHROME stopped"' | rsh 2>/dev/null | grep -q 'WU-CHROME stopped' \
        && echo "closed (container web-unlock-chrome on $SRV stopped, tunnel closed)" || { echo "FAILED: could not stop the container on $SRV"; exit 1; } ;;
    vnc-password)
      pw="$(printf '%s\n' "D=$DQ" '$D exec web-unlock-chrome cat /data/vnc/password' | rsh 2>/dev/null)"
      [ -n "$pw" ] || { echo "FAILED: no VNC password yet (start the container first: chrome-real.sh start)"; exit 1; }
      for c in pbcopy wl-copy "xclip -selection clipboard" "xsel -b"; do
        if command -v "${c%% *}" >/dev/null 2>&1; then printf '%s' "$pw" | $c && { echo "copied the VNC password to the clipboard"; exit 0; }; fi
      done
      echo "FAILED: no clipboard tool (pbcopy, wl-copy, xclip, xsel). Read it on the server: docker exec web-unlock-chrome cat /data/vnc/password"; exit 1 ;;
    -h|--help) echo "usage: chrome-real.sh start [url] | login [url] | status | stop | vnc-password   (CHROME_REAL_REMOTE=1: on $SRV)" ;;
    *) echo "usage: chrome-real.sh start [url] | login [url] | status | stop | vnc-password   (CHROME_REAL_REMOTE=1: on $SRV)"; exit 2 ;;
  esac
  exit 0
fi

cmd="${1:-status}"; shift || true
LOGIN=0; if [ "$cmd" = login ]; then LOGIN=1; cmd=start; set -- "${1:-https://accounts.google.com/}"; fi
case "$cmd" in
  start)
    case "$OS" in Darwin|Linux) ;; *) echo "UNSUPPORTED: chrome-real.sh runs on macOS and Linux only (this is $OS). Start Chrome yourself with --user-data-dir=<own folder> --remote-debugging-port=$PORT."; exit 3;; esac
    if [ "$OS" = Darwin ] && [ ! -x "$BIN" ]; then echo "FAILED: Chrome not found at $APP. Set CHROME_REAL_APP to a Chrome or Chromium .app."; exit 1; fi
    if [ "$OS" = Linux ] && [ -z "$BIN" ]; then echo "FAILED: no Chrome or Chromium binary found. Set CHROME_REAL_APP."; exit 1; fi
    FRESH=0; URL=""
    for a in "$@"; do case "$a" in --fresh) FRESH=1;; *) URL="$a";; esac; done
    # --fresh deletes the folder: only one this script made (its marker, or the log every start writes there).
    if [ "$FRESH" = 1 ] && [ -e "$DST" ]; then
      if [ -L "$DST" ] || [ ! -d "$DST" ] || [ "$DST" = "$HOME" ] || [ "$DST" = / ] || \
         { [ ! -f "$DST/$MARKER" ] && [ ! -f "$DST/chrome-real.log" ]; }; then
        echo "REFUSED: --fresh deletes $DST, and chrome-real.sh did not create that folder. Point CHROME_REAL_PROFILE at its own folder."; exit 2
      fi
    fi
    if port_open; then
      P=$(pid_of)
      if [ -z "$P" ]; then echo "REFUSED: port $PORT is used by another process (not the automation Chrome in $DST). Pick another CHROME_REAL_PORT."; exit 1; fi
      [ "$FRESH" = 1 ] && { echo "REFUSED: --fresh while Chrome is running (pid $P). Run stop first."; exit 1; }
      echo "already running on port $PORT (pid $P)"
      if [ "$LOGIN" = 1 ]; then open_tab "$URL" false; activate "$P"; elif [ -n "$URL" ]; then open_tab "$URL"; fi; exit 0
    fi
    [ -n "$(pid_of)" ] && { echo "FAILED: Chrome for profile $DST is running (pid $(pid_of)) without port $PORT. Run stop and try again."; exit 1; }
    if [ "$FRESH" = 1 ]; then rm -rf "$DST"; echo "profile recreated EMPTY at $DST"; fi
    mkdir -p "$DST"; chmod 700 "$DST"; touch "$DST/$MARKER"
    launch
    for _ in $(seq 1 40); do port_open && break; sleep 0.5; done
    if port_open; then
      echo "OK automation Chrome (headed) | profile $DST | cdp http://127.0.0.1:$PORT | pid $(pid_of)"
      if [ "$LOGIN" = 1 ]; then open_tab "$URL" false; activate "$(pid_of)"; elif [ -n "$URL" ]; then open_tab "$URL"; fi
      echo "next: node $HERE/cdp.mjs <url> --title   |   connectOverCDP('http://127.0.0.1:$PORT')"
    else echo "FAILED: port $PORT did not open. Log: $LOG"; tail -5 "$LOG" 2>/dev/null || true; exit 1; fi ;;
  status)
    P=$(pid_of)
    if port_open && [ -n "$P" ]; then echo "running | port $PORT | pid $P | profile $DST"
    elif port_open; then echo "port $PORT is used by ANOTHER process (not profile $DST)"
    else echo "stopped | profile $([ -d "$DST" ] && echo "exists at $DST" || echo "does not exist yet")"; fi ;;
  stop)
    P=$(pid_of)
    if [ -z "$P" ]; then echo "was not running"; exit 0; fi
    kill -TERM "$P"   # SIGTERM lets Chrome close cleanly; only this profile's process, never your main Chrome
    for _ in $(seq 1 20); do kill -0 "$P" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$P" 2>/dev/null; then echo "STILL ALIVE after 10 s (pid $P)"; exit 1; else echo "closed (pid $P)"; fi ;;
  -h|--help) echo "usage: chrome-real.sh start [--fresh] [url] | login [url] | status | stop" ;;
  *) echo "usage: chrome-real.sh start [--fresh] [url] | login [url] | status | stop"; exit 2 ;;
esac
