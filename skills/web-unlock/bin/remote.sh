#!/usr/bin/env bash
# web-unlock: optional server mode. Runs the fetch ladder on a server of yours (VPS, home PC, Raspberry) over SSH,
# so the browsers use the server's memory and IP instead of this computer's. Off unless WEB_UNLOCK_REMOTE is set.
#
# Usage:
#   remote.sh setup <server> [--docker] [--chrome]   without --docker: print what to install on the server.
#        --docker: build the tools image and start the container "web-unlock-runner" on the server (isolated
#        network web-unlock-net); --chrome also builds the logged-in Chrome container "web-unlock-chrome" (for
#        chrome-real.sh with CHROME_REAL_REMOTE=1). The containers resolve names through WEB_UNLOCK_REMOTE_DNS
#        (default 1.1.1.1 8.8.8.8), so the firewall rules below cannot cut DNS. The firewall rules and the proxy's
#        Allow line are PRINTED for you to apply; this script never changes the server's firewall.
#   remote.sh status [server]      tools found, memory, and the exit IP of each tool, direct and through the proxy
#   remote.sh test <url> [--proxy] [-o file]   one pass on the server; prints OK / BLOCKED / FAILED ... (infra)
# <server> is the name you give to ssh (a Host in ~/.ssh/config, or user@host). Default: WEB_UNLOCK_REMOTE.
set -uo pipefail
_self="$0"; _n=0
while [ -L "$_self" ] && [ $_n -lt 40 ]; do _n=$((_n+1)); _l="$(readlink "$_self")"; case "$_l" in /*) _self="$_l";; *) _self="$(dirname "$_self")/$_l";; esac; done
HERE="$(cd "$(dirname "$_self")" && pwd)"; SKILL="$(dirname "$HERE")"
# shellcheck source=../lib/config.sh
. "$SKILL/lib/config.sh"
# Only the server settings, kept in this script: no API key is loaded here.
wu_load_env local WEB_UNLOCK_REMOTE WEB_UNLOCK_REMOTE_RUN WEB_UNLOCK_REMOTE_PROXY WEB_UNLOCK_PASS_BUDGET \
  WEB_UNLOCK_IP_ECHO_URL WEB_UNLOCK_REMOTE_DOCKER WEB_UNLOCK_REMOTE_DNS WEB_UNLOCK_REMOTE_TZ WEB_UNLOCK_REMOTE_BUILD WEB_UNLOCK_TMP
# shellcheck source=../lib/remote.sh
. "$SKILL/lib/remote.sh"

usage() { sed -n '5,14p' "$_self" | sed 's/^# \{0,1\}//'; }
need_server() {
  [ -n "${WEB_UNLOCK_REMOTE:-}" ] || { echo "FAILED: no server: pass one, or set WEB_UNLOCK_REMOTE in $ENV_FILE"; exit 1; }
  wu_remote_ok || { echo "REFUSED: the server must be an ssh host name (no spaces, not starting with -)"; exit 1; }
}
TMP="${WEB_UNLOCK_TMP:-${TMPDIR:-/tmp}/web-unlock}"; mkdir -p "$TMP" 2>/dev/null
if [ -L "$TMP" ] || [ ! -d "$TMP" ] || [ ! -O "$TMP" ]; then echo "REFUSED: temp folder $TMP is a symlink, missing or owned by another user. Set WEB_UNLOCK_TMP."; exit 1; fi
chmod 700 "$TMP" 2>/dev/null
WORK="$(mktemp -d "$TMP/remote.XXXXXX")" || { echo "FAILED: cannot create a work folder in $TMP"; exit 1; }
trap 'rm -rf "$WORK"' EXIT
BUDGET="${WEB_UNLOCK_PASS_BUDGET:-30}"; case "$BUDGET" in ''|*[!0-9]*) BUDGET=30;; esac; [ "$BUDGET" -lt 5 ] && BUDGET=5
DOCKER="${WEB_UNLOCK_REMOTE_DOCKER:-docker}"

# files <prefix> <file...>: print "cat > $d/<prefix>/<name>" heredocs for the given skill files
files() {
  local p="$1" tag f; shift
  tag="WU_EOF_$(date +%s)_$$"
  for f in "$@"; do
    printf "cat > \"\$d/%s/%s\" <<'%s'\n" "$p" "$(basename "$f")" "$tag"
    cat "$SKILL/$f"; [ -n "$(tail -c 1 "$SKILL/$f")" ] && printf '\n'
    printf '%s\n' "$tag"
  done
}

cmd="${1:-}"; shift || true
case "$cmd" in
setup)
  DOCK=0; CHROME=0; SRVARG=""
  for a in "$@"; do case "$a" in --docker) DOCK=1;; --chrome) CHROME=1;; -*) echo "unknown option $a"; usage; exit 1;; *) SRVARG="$a";; esac; done
  [ -n "$SRVARG" ] && WEB_UNLOCK_REMOTE="$SRVARG"
  need_server
  if [ "$CHROME" = 1 ] && [ "$DOCK" = 0 ]; then echo "REFUSED: --chrome needs --docker"; exit 1; fi
  if [ "$DOCK" = 0 ]; then
    cat <<EOF
Without Docker: install the tools on $WEB_UNLOCK_REMOTE yourself, as the user you ssh in with. Nothing was changed.
  bash, curl, node, python3, flock (util-linux) and timeout (coreutils)
  python3 -m pip install --user curl_cffi "scrapling[fetchers]" && scrapling install
  optional, on PATH: lightpanda, moli, obscura (fetch.sh skips each one that is missing)
Then add to your env file ($ENV_FILE):
  WEB_UNLOCK_REMOTE=$WEB_UNLOCK_REMOTE
and check with: remote.sh status
WARNING: without Docker there is no network isolation. A page can make the server's browsers call services on
the server's own private network (SSRF). Use "remote.sh setup $WEB_UNLOCK_REMOTE --docker" for that protection.
EOF
    exit 0
  fi
  PX="${WEB_UNLOCK_REMOTE_PROXY:-}"
  # host:port of the proxy (no scheme, user, password or path), and the proxy as it may be printed (no password)
  hp="$(printf '%s' "$PX" | sed -E 's#^[a-zA-Z0-9+.-]+://##; s#/.*##')"
  PXCRED=0; case "$hp" in *@*) PXCRED=1;; esac
  hp="${hp##*@}"; PXSHOW="$PX"
  [ "$PXCRED" = 1 ] && PXSHOW="$(printf '%s' "$PX" | sed -E 's#^(([a-zA-Z0-9+.-]+://)?)[^@/]*@#\1<user>:<password>@#')"
  if [ "$CHROME" = 1 ] && [ "$PXCRED" = 1 ]; then
    echo "REFUSED: --chrome with a proxy that has a user and password. Chrome ignores them in --proxy-server, and"
    echo "the container's settings (docker inspect) would keep the password. Use a proxy that allows the server by IP,"
    echo "or make the Chrome container without a proxy: WEB_UNLOCK_REMOTE_PROXY= remote.sh setup <server> --docker --chrome"
    exit 1
  fi
  DNS="${WEB_UNLOCK_REMOTE_DNS:-1.1.1.1 8.8.8.8}"; DNSOPT=""
  for a in $DNS; do
    case "$a" in *[!0-9a-fA-F.:]*) echo "REFUSED: WEB_UNLOCK_REMOTE_DNS must be IP addresses separated by spaces"; exit 1;; esac
    DNSOPT="$DNSOPT --dns $a"
  done
  [ -n "$DNSOPT" ] || { echo "REFUSED: WEB_UNLOCK_REMOTE_DNS must name at least one DNS server"; exit 1; }
  # Time zone of the Chrome container (empty = leave it alone, which is UTC). A zone name such as Europe/Berlin.
  TZV="${WEB_UNLOCK_REMOTE_TZ:-}"; TZOPT=""
  case "$TZV" in
    "") ;;
    *[!A-Za-z0-9_/+-]*|/*|*..*) echo "REFUSED: WEB_UNLOCK_REMOTE_TZ must be a time zone name such as Europe/Berlin"; exit 1;;
    *) TZOPT="-e TZ=$TZV";;
  esac
  # Command on the server that builds an image, called as: <command> <image:tag> <folder>. Empty = "docker build -t".
  # Lets a busy server hand the build to another machine (for example a script that builds elsewhere and loads it).
  BLD="${WEB_UNLOCK_REMOTE_BUILD:-}"
  case "$BLD" in
    *[!A-Za-z0-9\ ._/=-]*|-*) echo "REFUSED: WEB_UNLOCK_REMOTE_BUILD must be a plain command with options (letters, digits, space . _ / = -)"; exit 1;;
  esac
  {
    printf '{\nset -u\numask 022\n'
    printf 'D=%s\n' "$(wu_squote "$DOCKER")"
    printf 'DNSOPT=%s\n' "$(wu_squote "$DNSOPT")"
    printf 'TZOPT=%s\n' "$(wu_squote "$TZOPT")"
    printf 'BLD=%s\n' "$(wu_squote "$BLD")"
    printf 'd=$(mktemp -d) || exit 1\n'
    printf "trap 'rm -rf \"\$d\"' EXIT\n"
    printf 'mkdir -p "$d/runner" "$d/chrome"\n'
    files runner remote/Dockerfile
    [ "$CHROME" = 1 ] && files chrome remote/chrome/Dockerfile remote/chrome/entrypoint.sh
    cat <<'EOF'
command -v ${D%% *} >/dev/null 2>&1 || { echo "FAILED: docker not found on the server"; exit 1; }
wu_build() { if [ -n "$BLD" ]; then $BLD "$1" "$2"; else $D build -t "$1" "$2"; fi; }
$D network inspect web-unlock-net >/dev/null 2>&1 || $D network create --driver bridge \
  --opt com.docker.network.bridge.name=wu-br0 --opt com.docker.network.bridge.enable_icc=false web-unlock-net >/dev/null || exit 1
$D volume create web-unlock-lock >/dev/null || exit 1
wu_build web-unlock-runner:latest "$d/runner" || exit 1
$D rm -f web-unlock-runner >/dev/null 2>&1
$D run -d --name web-unlock-runner --network web-unlock-net --restart unless-stopped $DNSOPT \
  --memory=1g --memory-swap=1g --pids-limit 256 --shm-size=256m --tmpfs /tmp:size=256m \
  --cap-drop ALL --security-opt no-new-privileges --oom-score-adj 1000 -v web-unlock-lock:/run/web-unlock \
  web-unlock-runner:latest >/dev/null || exit 1
echo "WU-SETUP runner started"
EOF
    if [ "$CHROME" = 1 ]; then
      printf 'PX=%s\n' "$(wu_squote "$PX")"
      cat <<'EOF'
wu_build web-unlock-chrome:latest "$d/chrome" || exit 1
$D volume create web-unlock-chrome-profile >/dev/null || exit 1
$D rm -f web-unlock-chrome >/dev/null 2>&1
$D create --name web-unlock-chrome --network web-unlock-net --restart no $DNSOPT \
  --memory=1500m --memory-swap=1500m --pids-limit 512 --shm-size=512m --cap-drop ALL --security-opt no-new-privileges \
  --oom-score-adj 1000 \
  -p 127.0.0.1:9223:9223 -p 127.0.0.1:5901:5900 \
  -v web-unlock-chrome-profile:/data -v web-unlock-lock:/run/web-unlock \
  $TZOPT -e CHROME_PROXY="$PX" web-unlock-chrome:latest >/dev/null || exit 1
echo "WU-SETUP chrome created (stopped; chrome-real.sh start runs it)"
EOF
    fi
    cat <<'EOF'
echo "WU-NET $($D network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{end}}' web-unlock-net)"
exit 0
}
EOF
  } > "$WORK/setup.sh"
  echo "setting up $WEB_UNLOCK_REMOTE (docker build can take several minutes)..."
  wu_ssh_argv
  "${SSH_ARGV[@]}" -- "$WEB_UNLOCK_REMOTE" "sh -s" < "$WORK/setup.sh" | tee "$WORK/setup.out" | grep -v '^WU-NET '; rc=${PIPESTATUS[0]}
  if [ "$rc" != 0 ]; then echo "FAILED: setup on $WEB_UNLOCK_REMOTE stopped (exit $rc)"; exit 1; fi
  NET="$(sed -n 's/^WU-NET //p' "$WORK/setup.out" | tail -n 1)"; SUBNET="${NET%% *}"; [ -n "$SUBNET" ] || SUBNET="<subnet of web-unlock-net>"
  PIP="${hp%:*}"; PPORT="${hp##*:}"; [ -n "$hp" ] && [ "$PIP" != "$hp" ] || { PIP="<proxy ip>"; PPORT="<proxy port>"; }
  cat <<EOF

Done. Add to your env file ($ENV_FILE):
  WEB_UNLOCK_REMOTE=$WEB_UNLOCK_REMOTE
  WEB_UNLOCK_REMOTE_RUN="docker exec -i web-unlock-runner"
EOF
  [ -n "$PX" ] && echo "  WEB_UNLOCK_REMOTE_PROXY=$PXSHOW"
  [ "$CHROME" = 1 ] && echo "  CHROME_REAL_REMOTE=1        # chrome-real.sh then starts the Chrome on the server"
  cat <<EOF

NOT APPLIED: the firewall is yours to change. Run these on $WEB_UNLOCK_REMOTE as root, then save them
(netfilter-persistent save, or your distribution's way) so they survive a reboot. They keep pages from making
the containers reach private networks, other containers, cloud metadata (169.254.169.254) or the server itself${PX:+
(the only exception is the proxy)}. DNS keeps working: the containers ask $DNS directly.
Each -I goes to the top, so run them in this order.
  # traffic forwarded out of the web-unlock network (other containers, LAN, metadata)
  iptables -I DOCKER-USER -i wu-br0 -d 10.0.0.0/8 -j DROP
  iptables -I DOCKER-USER -i wu-br0 -d 172.16.0.0/12 -j DROP
  iptables -I DOCKER-USER -i wu-br0 -d 192.168.0.0/16 -j DROP
  iptables -I DOCKER-USER -i wu-br0 -d 169.254.0.0/16 -j DROP
  iptables -I DOCKER-USER -i wu-br0 -d 100.64.0.0/10 -j DROP
  iptables -I DOCKER-USER -i wu-br0 -d 127.0.0.0/8 -j DROP
EOF
  [ -n "$PX" ] && echo "  iptables -I DOCKER-USER -i wu-br0 -d $PIP -p tcp --dport $PPORT -j ACCEPT"
  cat <<EOF
  iptables -I DOCKER-USER -i wu-br0 -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
  # traffic to the server itself (its addresses, including other bridges' gateways)${PX:+: only the proxy port}
  iptables -I INPUT -i wu-br0 -j DROP
EOF
  [ -n "$PX" ] && echo "  iptables -I INPUT -i wu-br0 -d $PIP -p tcp --dport $PPORT -j ACCEPT"
  echo "  iptables -I INPUT -i wu-br0 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT"
  [ -n "$PX" ] && echo "Proxy: if it limits clients (tinyproxy \"Allow\" lines), add \"Allow $SUBNET\" and reload it."
  cat <<EOF
Check from inside the container. Each of these three must fail:
  docker exec web-unlock-runner curl -s -m 5 http://169.254.169.254/ ; echo "exit \$?"
  docker exec web-unlock-runner curl -s -m 5 http://<the server's own IP>:22/ ; echo "exit \$?"
  docker exec web-unlock-runner curl -s -m 5 http://<another container's IP>/ ; echo "exit \$?"
And this must print an HTTP status such as 200 (DNS and the internet work):
  docker exec web-unlock-runner curl -s -m 10 -o /dev/null -w '%{http_code}\\n' https://example.com/
EOF
  [ -n "$PX" ] && echo "  docker exec web-unlock-runner curl -s -m 10 -x '$PXSHOW' https://api.ipify.org ; echo    # prints the proxy's exit IP"
  echo "Then: remote.sh status"
  exit 0 ;;

status)
  [ -n "${1:-}" ] && WEB_UNLOCK_REMOTE="$1"
  need_server
  wu_stream status "${WEB_UNLOCK_IP_ECHO_URL:-https://api.ipify.org}" "${WEB_UNLOCK_REMOTE_PROXY:-}" "$BUDGET" L0 L1 > "$WORK/status.sh" \
    || { echo "FAILED: cannot build the bundle"; exit 1; }
  wu_ssh_argv
  wu_timeout 180 "${SSH_ARGV[@]}" -- "$WEB_UNLOCK_REMOTE" "$(wu_remote_cmd)" < "$WORK/status.sh" 2> "$WORK/status.err"; rc=$?
  if [ "$rc" != 0 ]; then
    echo "FAILED: status on $WEB_UNLOCK_REMOTE (exit $rc): $(grep -v '^$' "$WORK/status.err" | tail -n 1 | cut -c1-160) (infra)"; exit 1
  fi
  exit 0 ;;

test)
  URL=""; PROXY=0; OUTF=""
  while [ $# -gt 0 ]; do case "$1" in --proxy) PROXY=1; shift;; -o) [ $# -ge 2 ] || { echo "-o needs a file name"; usage; exit 1; }; OUTF="$2"; shift 2;; -*) echo "unknown option $1"; usage; exit 1;; *) URL="$1"; shift;; esac; done
  need_server
  case "$URL" in [hH][tT][tT][pP]://?*|[hH][tT][tT][pP][sS]://?*) ;; *) echo "REFUSED: only http:// and https:// URLs"; exit 1;; esac
  if printf '%s' "$URL" | LC_ALL=C grep -q '[[:cntrl:]]'; then echo "REFUSED: the URL has control characters"; exit 1; fi
  PX=""; VIA=remote
  if [ "$PROXY" = 1 ]; then
    PX="${WEB_UNLOCK_REMOTE_PROXY:-}"; VIA=remote+proxy
    [ -n "$PX" ] || { echo "FAILED: --proxy needs WEB_UNLOCK_REMOTE_PROXY"; exit 1; }
  fi
  [ -n "$OUTF" ] || OUTF="$TMP/remote-test-$(printf '%s' "$URL" | sed -E 's#^[a-zA-Z]+://##; s#[^A-Za-z0-9]+#-#g' | cut -c1-80).out"
  wu_remote_pass "$URL" "$PX" "$BUDGET" L0 L1 "$WORK/body" "$WORK"
  case "$RP_STATE" in
    ok) cp "$WORK/body" "$OUTF" 2>/dev/null || { echo "FAILED cannot write $OUTF"; exit 1; }
        echo "OK $RP_LAYER $OUTF $RP_BYTES${RP_EXTRA:+ $RP_EXTRA} via=$VIA"; exit 0 ;;
    blocked) echo "$RP_STATUS"; exit 2 ;;
    *) echo "FAILED remote $RP_NOTE (infra)"; exit 1 ;;
  esac ;;

-h|--help|"") usage; [ -n "$cmd" ]; exit $? ;;
*) usage; exit 1 ;;
esac
