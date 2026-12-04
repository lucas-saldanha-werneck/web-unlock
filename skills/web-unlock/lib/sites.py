#!/usr/bin/env python3
"""web-unlock: the site registry as the skill, fetch.sh and web-unlock-guard read it.

The view is an OVERLAY: the bundled sites.json first, then your registry on top (WEB_UNLOCK_SITES, else
sites.json in your folder). A host in both = your entry, whole (fields are not mixed). So a new plugin version's
bundled hosts reach you, and a full copy of an older bundled file still works: it simply overrides every host it
lists.

Usage: sites.py <bundled> <yours or ""> merged          the merged registry as JSON ({"hosts": {...}})
       sites.py <bundled> <yours or ""> lookup <host>   the entries for a host, its parent domains and *.domain
                                                        (alias_of followed), one JSON line each, with "key"
       sites.py <bundled> <yours or ""> route <host>    "route: how" of the first match with a route (fetch.sh)
       sites.py <bundled> <yours or ""> via <host>      the "via" of the first match that has one, e.g. "proxy"
                                                        (fetch.sh, server mode: go straight to the proxy pass)
       sites.py <bundled> <yours or ""> count           "<yours> <merged>" host counts
A file that is missing or unreadable counts as empty; a file without "hosts" is read as a flat host map (as
web-unlock-guard does). Keys starting with "_" are notes, not hosts.
"""
import json
import sys


def hosts_of(path):
    if not path:
        return {}
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
    except Exception:
        return {}
    if not isinstance(d, dict):
        return {}
    h = d["hosts"] if isinstance(d.get("hosts"), dict) else d  # same rule as web-unlock-guard's hostsOf()
    return {k: v for k, v in h.items() if not k.startswith("_")}


def merged(bundled, yours):
    out = hosts_of(bundled)
    out.update(hosts_of(yours))  # same host: your whole entry wins
    return out


def candidates(host):
    parts = host.lower().split(".")
    keys = []
    for i in range(len(parts) - 1):
        k = ".".join(parts[i:])
        keys.append(k)
        if i > 0:
            keys.append("*." + k)
    return keys


def lookup(hosts, host):
    for k in candidates(host):
        e = hosts.get(k)
        if isinstance(e, dict) and e.get("alias_of"):
            e = hosts.get(e["alias_of"]) or e
        if isinstance(e, dict):
            yield k, e


def main(argv):
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    bundled, yours, cmd = argv[0], argv[1], argv[2]
    hosts = merged(bundled, yours)
    if cmd == "merged":
        print(json.dumps({"hosts": hosts}, ensure_ascii=False, indent=1))
    elif cmd == "count":
        print(len(hosts_of(yours)), len(hosts))
    elif cmd in ("lookup", "route", "via") and len(argv) > 3:
        for k, e in lookup(hosts, argv[3]):
            if cmd == "lookup":
                print(json.dumps(dict(e, key=k), ensure_ascii=False))
            elif cmd == "route" and e.get("route"):
                print("%s: %s" % (e["route"], e.get("how", "")))
                break
            elif cmd == "via" and isinstance(e.get("via"), str) and e["via"]:
                print(e["via"])
                break
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
