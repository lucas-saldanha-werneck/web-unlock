#!/bin/bash
# web-unlock-chrome container: Xvfb + VNC + a headed Chrome with CDP, stopped after CHROME_IDLE_SECONDS (900) with
# no CDP or VNC connection. Chrome listens on the container's 127.0.0.1:9222; socat exposes it on 9223 for the
# port the server publishes on its own 127.0.0.1 only.
# Env: CHROME_PROXY (a --proxy-server value, e.g. http://10.0.0.1:8888; empty = direct), CHROME_IDLE_SECONDS,
#      CHROME_LOCK_WAIT (seconds to wait for the server's browser slot, default 60).
set -u
IDLE="${CHROME_IDLE_SECONDS:-900}"
mkdir -p /data/profile /data/vnc

# One browser at a time on the server: wait for the slot the fetch runner also takes, and hold it while running.
if [ -d /run/web-unlock ] && command -v flock >/dev/null 2>&1; then
  exec 9>>/run/web-unlock/browser.lock
  flock -w "${CHROME_LOCK_WAIT:-60}" 9 || { echo "web-unlock-chrome: the server's browser slot is busy" >&2; exit 75; }
fi

# VNC password: random, made once, kept in the volume (chrome-real.sh vnc-password copies it to your clipboard).
if [ ! -s /data/vnc/password ]; then
  umask 077
  head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' | cut -c1-8 > /data/vnc/password   # VNC uses only the first 8 characters
fi

rm -f /tmp/.X99-lock /data/profile/SingletonLock /data/profile/SingletonSocket /data/profile/SingletonCookie
Xvfb :99 -screen 0 1280x900x24 -nolisten tcp >/tmp/xvfb.log 2>&1 &
export DISPLAY=:99
for _ in $(seq 1 50); do [ -e /tmp/.X11-unix/X99 ] && break; sleep 0.1; done
# The published ports reach the container from the network's gateway (the server side of the bridge). CDP and VNC
# listen on the container's own address only, and CDP accepts connections from the gateway only.
IP="$(hostname -i 2>/dev/null | awk '{print $1}')"
case "$IP" in 127.*|*[!0-9.]*|"") IP="";; esac   # IPv4 of eth0 only; else listen as before
g="$(awk '$2 == "00000000" && $1 != "lo" { print $3; exit }' /proc/net/route 2>/dev/null)"; GW=""
case "$g" in [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f])
  GW="$((16#${g:6:2})).$((16#${g:4:2})).$((16#${g:2:2})).$((16#${g:0:2}))";; esac
x11vnc -display :99 -rfbport 5900 ${IP:+-listen "$IP"} -forever -shared -passwdfile /data/vnc/password -quiet -noxdamage >/tmp/x11vnc.log 2>&1 &
socat "TCP-LISTEN:9223,fork,reuseaddr${IP:+,bind=$IP}${GW:+,range=$GW/32}" TCP:127.0.0.1:9222 >/tmp/socat.log 2>&1 &

CHROME="$(command -v google-chrome-stable || command -v google-chrome || command -v chromium || true)"
[ -n "$CHROME" ] || { echo "web-unlock-chrome: no Chrome or Chromium in the image" >&2; exit 1; }
# --no-sandbox: Chrome's own sandbox needs privileges this container does not get; the container is the boundary.
"$CHROME" --user-data-dir=/data/profile --remote-debugging-port=9222 --no-first-run --no-default-browser-check \
  --disable-blink-features=AutomationControlled --disable-backgrounding-occluded-windows \
  --disable-renderer-backgrounding --disable-background-timer-throttling --window-size=1280,900 \
  --no-sandbox ${CHROME_PROXY:+--proxy-server="$CHROME_PROXY"} about:blank >/tmp/chrome.log 2>&1 &
CPID=$!
# Close Chrome the way a person would, so it writes its cookies (logins) to the profile first: a TERM right after a
# login loses it. Closing every tab makes Chrome on Linux quit by itself; TERM only if it is still there after 8 s.
stop_chrome() {
  for id in $(curl -s -m 3 http://127.0.0.1:9222/json/list 2>/dev/null | grep -o '"id": *"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/'); do
    curl -s -m 3 -o /dev/null "http://127.0.0.1:9222/json/close/$id" 2>/dev/null
  done
  for _ in $(seq 1 16); do kill -0 "$CPID" 2>/dev/null || break; sleep 0.5; done
  kill -TERM "$CPID" 2>/dev/null; wait "$CPID" 2>/dev/null
}
trap 'stop_chrome; exit 0' TERM INT

# Busy = an ESTABLISHED connection to 9223 (CDP) or 5900 (VNC) inside the container.
busy() { awk 'FNR > 1 && $4 == "01" { n = split($2, a, ":"); p = toupper(a[n]); if (p == "2407" || p == "170C") f = 1 } END { exit !f }' /proc/net/tcp /proc/net/tcp6 2>/dev/null; }
last="$(date +%s)"
while kill -0 "$CPID" 2>/dev/null; do
  sleep 30 & wait $!
  now="$(date +%s)"
  if busy; then last="$now"
  elif [ $(( now - last )) -ge "$IDLE" ]; then
    echo "web-unlock-chrome: idle for ${IDLE}s, stopping" >&2
    stop_chrome; exit 0
  fi
done
exit 0
