#!/usr/bin/env bash
# Server mode against a real Docker on this machine (CI: ubuntu-latest). Not part of tests/run.sh: it builds the
# images (several minutes), needs Docker, sudo for iptables, and the network. ssh is a shim that runs the remote
# command here, so "the server" is this machine.
# Checks: setup --docker --chrome works; the containers resolve names (--dns) and reach the internet; a pass runs
# in the runner; the runner cannot reach the Chrome container; the Chrome container runs with --cap-drop ALL and
# its CDP answers on the server's 127.0.0.1 through socat (bound to the container's address, gateway only); and all
# of that still holds after the printed firewall rules are applied.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; SK="$ROOT/skills/web-unlock"
FAIL=0
ok() { printf 'PASS  %s\n' "$1"; }
no() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '      %s\n' "$2"; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/home"
cat > "$W/bin/ssh" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do case "$1" in --) shift; break;; -o|-S|-L|-p|-i|-l|-F|-E|-O) shift 2;; -*) shift;; *) break;; esac; done
shift
exec sh -c "$*"
EOF
chmod +x "$W/bin/ssh"
export PATH="$W/bin:$PATH" HOME="$W/home" WEB_UNLOCK_TMP="$W/tmp"
for v in $(compgen -e); do case "$v" in WEB_UNLOCK_*|CHROME_REAL_*) [ "$v" = WEB_UNLOCK_TMP ] || unset "$v";; esac; done

bash "$SK/bin/remote.sh" setup localhost --docker --chrome > "$W/setup.out" 2>&1; rc=$?
tail -n 40 "$W/setup.out"
[ $rc -eq 0 ] && grep -q 'WU-SETUP chrome created' "$W/setup.out" && ok "setup --docker --chrome on a real Docker" || { no "setup (rc=$rc)"; exit 1; }
for c in web-unlock-runner web-unlock-chrome; do
  dns="$(docker inspect -f '{{json .HostConfig.Dns}}' "$c")"; caps="$(docker inspect -f '{{json .HostConfig.CapDrop}}' "$c")"
  [ "$dns" = '["1.1.1.1","8.8.8.8"]' ] && [[ "$caps" == *ALL* ]] && ok "$c: --dns 1.1.1.1 8.8.8.8 and --cap-drop ALL" || no "$c settings" "dns=$dns caps=$caps"
  oom="$(docker inspect -f '{{.HostConfig.OomScoreAdj}}' "$c")"
  [ "$oom" = 1000 ] && ok "$c: --oom-score-adj 1000" || no "$c oom-score-adj" "$oom"
done

checks() { # $1 label
  local code out ip
  code="$(docker exec web-unlock-runner curl -s -m 15 -o /dev/null -w '%{http_code}' https://example.com/)"
  case "$code" in 2??|3??) ok "$1: DNS and the internet work in the runner (example.com -> $code)";; *) no "$1: runner DNS/internet" "code=$code";; esac
  out="$(env WEB_UNLOCK_REMOTE=localhost WEB_UNLOCK_REMOTE_RUN="docker exec -i web-unlock-runner" bash "$SK/bin/remote.sh" test https://example.com/ -o "$W/page" 2>&1)"
  [[ "$out" == "OK "*"via=remote" ]] && [ -s "$W/page" ] && ok "$1: a pass in the runner opens example.com" || no "$1: remote.sh test" "$out"
  ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' web-unlock-chrome)"
  if docker exec web-unlock-runner curl -s -m 5 -o /dev/null "http://$ip:9223/json/version"; then no "$1: the runner reached the Chrome container's CDP at $ip"
  else ok "$1: the runner cannot reach the Chrome container's CDP ($ip:9223)"; fi
  if curl -sf -m 10 -o "$W/ver" http://127.0.0.1:9223/json/version && grep -q webSocketDebuggerUrl "$W/ver"; then ok "$1: CDP answers on the server's 127.0.0.1:9223 (published port -> socat)"
  else no "$1: CDP on 127.0.0.1:9223" "$(docker exec web-unlock-chrome cat /tmp/socat.log 2>&1 | tail -n 3)"; fi
}

docker start web-unlock-chrome >/dev/null
for _ in $(seq 1 90); do curl -sf -m 2 -o /dev/null http://127.0.0.1:9223/json/version && break; sleep 1; done
docker exec web-unlock-chrome sh -c 'ps -o args= -C socat,x11vnc 2>/dev/null || ps aux | grep -E "socat|x11vnc" | grep -v grep'
checks "no firewall"

sed -n 's/^  \(iptables .*\)$/\1/p' "$W/setup.out" > "$W/fw"
[ -s "$W/fw" ] || no "no iptables lines printed"
while IFS= read -r line; do
  # shellcheck disable=SC2086
  sudo $line || no "firewall rule failed: $line"
done < "$W/fw"
if docker exec web-unlock-runner curl -s -m 5 -o /dev/null http://169.254.169.254/; then no "firewall: the runner reached 169.254.169.254"
else ok "firewall: the runner cannot reach 169.254.169.254"; fi
gw="$(docker network inspect -f '{{range .IPAM.Config}}{{.Gateway}}{{end}}' web-unlock-net)"
docker exec web-unlock-runner curl -s -m 5 -o /dev/null "http://$gw:22/"; r=$?
[ $r -eq 28 ] && ok "firewall: packets to the server itself ($gw:22) are dropped (curl timeout)" || no "firewall: server itself" "curl exit $r (28 = dropped)"
checks "with the printed firewall rules"

docker rm -f web-unlock-runner web-unlock-chrome >/dev/null 2>&1
echo
[ $FAIL -eq 0 ] && echo "all docker checks passed" || echo "$FAIL docker checks failed"
[ $FAIL -eq 0 ]
