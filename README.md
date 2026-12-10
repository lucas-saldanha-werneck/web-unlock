# web-unlock

[![CI](https://github.com/lucas-saldanha-werneck/web-unlock/actions/workflows/test.yml/badge.svg)](https://github.com/lucas-saldanha-werneck/web-unlock/actions/workflows/test.yml)
[![License](https://img.shields.io/github/license/lucas-saldanha-werneck/web-unlock)](LICENSE)
[![Version](https://img.shields.io/badge/version-0.5.0-blue)](CHANGELOG.md)
[![web-unlock score](https://img.shields.io/badge/skill%20score-98.8%20A-brightgreen)](https://github.com/NVIDIA/SkillEvaluator)
[![plugin score (proposal)](https://img.shields.io/badge/plugin%20score%20(proposal)-98.8%20A-brightgreen)](https://github.com/NVIDIA/SkillEvaluator/issues/508)

A Claude Code skill for the moment a normal web fetch fails: a Cloudflare challenge, a 403, a captcha, an
authwall, an empty JavaScript shell. It gives Claude a ladder per kind of target, scripts that climb it, a
per-site registry of what worked, and a short doctrine for searches that end in "it does not exist".

[![web-unlock demo: tap to open the video](https://github.com/user-attachments/assets/d02b3b1b-c1cd-4a85-999e-f1b372d39e4b)](https://lucas-saldanha-werneck.github.io/web-unlock/demo.mp4)

<table>
<tr>
<td align="center"><img src="https://github.com/user-attachments/assets/f1f82ac9-d8ce-41e1-b2f3-4dc7f054a062" alt="A blocked page names the next step" width="320"><br>A blocked page names the next step</td>
<td align="center"><img src="https://github.com/user-attachments/assets/6de39d57-1b70-42fe-a239-d677b6ccbf3a" alt="It opens a real Chrome behind your work" width="320"><br>It opens a real Chrome behind your work</td>
<td align="center"><img src="https://github.com/user-attachments/assets/fc02e66c-64c6-4342-ab83-eb56d32bf4eb" alt="The route that worked is saved" width="320"><br>The route that worked is saved</td>
</tr>
</table>

Without it, Claude tends to retry the same blocked request with small changes, or to give up and say the page
can't be read. Most blocks have a known next step: a rendering reader, a stealth fetcher, the site's own API, or
a real headed Chrome instead of a default automation browser.

## What's inside

| Path (in `skills/web-unlock/`) | What it does |
|---|---|
| `SKILL.md` | The ladders: search (P1), read a public page (P2), operate a logged-in site (P3), interact with a public anti-bot site |
| `bin/fetch.sh <url>` | Reads a page through a cascade: plain curl -> curl_cffi -> oc -> r.jina.ai -> Lightpanda -> Moli -> Obscura -> Firecrawl Local -> Scrapling (headless, then with a visible window only if `WEB_UNLOCK_HEADFUL=1`) -> Firecrawl -> a known route or Bright Data (every tool after curl is optional). Prints one line (`OK <layer> <file> <bytes>` or `BLOCKED ...`); the body goes to a file |
| `bin/search.sh "query"` | Search with failover: free Exa MCP -> Exa API -> Serper (Google) -> Tavily -> Firecrawl. One JSON object per result line |
| `bin/blocked <file>` | Block detector: `OK` or `BLOCKED:<reason>` (Cloudflare, DataDome, PerimeterX, Kasada, Imperva, Akamai, captcha widgets, authwalls, reader errors, shells) |
| `bin/chrome-real.sh` | Starts a real, headed Chrome in its own empty profile with CDP on port 9223, without stealing focus (optionally on your server: `CHROME_REAL_REMOTE=1`) |
| `bin/remote.sh` | Optional server mode: `setup <server> [--docker] [--chrome]`, `status`, `test <url>` (see [below](#optional-run-the-ladder-on-your-own-server)) |
| `remote/` | Server side of that mode: `runner.sh` (sent with every call), the tools image (`Dockerfile`) and the logged-in Chrome image (`chrome/`) |
| `bin/user-config.sh` | Shows your own settings folder (rules, references, registry, keys file), creating it first if it is missing |
| `bin/cdp.mjs <url>` | Drives that Chrome through Playwright's `connectOverCDP` in a background tab: `--title`, `--text`, `--html file`, `--eval js` |
| `bin/sites <host>` | Looks a host up in the registry: the bundled `sites.json` with yours laid on top (`--all` prints the merged registry) |
| `sites.json` | Bundled registry: host -> tags, route that worked, how. Yours is laid over it (`lib/sites.py`) |
| `sites.starter.json` | Starter for your own registry: `{"hosts": {}}` |
| `env.default` | Starter `env` file: every setting at its default, commented out |
| `lib/seed.mjs` | Creates your settings folder on first run (run by the plugin's `hooks/hooks.json` at session start) |
| `references/` | Search doctrine, why a real browser passes where automation fails, the list of block signals |

## Example

```
$ skills/web-unlock/bin/fetch.sh https://example.com
OK L0-curl /tmp/web-unlock/example-com.html 577 http=200

$ skills/web-unlock/bin/fetch.sh https://blocked.example.com/page
BLOCKED L1-jina BLOCKED:reader-target-error (reader) - Warning: Target URL returned error 403 | L2 unavailable: no route for blocked.example.com ... | skipped: lightpanda (not installed (PATH or WEB_UNLOCK_LIGHTPANDA)), ...
```

In a session, Claude loads the skill when a page comes back blocked, or when you say "the site blocked it",
"use the real Chrome", "log into my account on X".

## Install

As a plugin:

```
/plugin marketplace add lucas-saldanha-werneck/lucas-tools
/plugin install web-unlock@lucas-tools
```

Skill only (any agent): `npx skills add lucas-saldanha-werneck/web-unlock`

Or as a plain skill folder (copies to `~/.claude/skills/web-unlock` and seeds `~/.config/web-unlock/sites.json`):

```
git clone https://github.com/lucas-saldanha-werneck/web-unlock && cd web-unlock
./install.sh            # --dry-run to see the plan
```

Use one or the other, not both.

## Works well with web-unlock-guard

[web-unlock-guard](https://github.com/lucas-saldanha-werneck/web-unlock-guard) is the enforcement half: hooks
that deny the third identical try on a blocked host, headless and default automation browsers on Cloudflare
sites, and `--remote-debugging-port` without `--user-data-dir`. This skill is the "what to do instead" half.
They use the same layer names and the same `sites.json` format.

The guard finds this skill on its own, whether it sits at `~/.claude/skills/web-unlock` (the `./install.sh`
way) or is installed as this plugin (guard 0.4.0 or later), and it reads the same registry,
`~/.config/web-unlock/sites.json`, laid over the skill's bundled one the same way. The guard does not read this skill's `env` file: if you move the registry
with `WEB_UNLOCK_SITES` or the folder with `WEB_UNLOCK_HOME`, also set the guard's `sites_file` option to the
same file.

## Settings

The plugin folder is replaced on every update, so your settings and your own things live in a folder of
yours: `~/.config/web-unlock` (or the folder in `WEB_UNLOCK_HOME`). The plugin creates that folder by itself
the first time it runs (a `SessionStart` hook; with `./install.sh`, the install does it), and
`skills/web-unlock/bin/user-config.sh` creates it too if it is missing (`--init` says what it seeded or kept).
It starts with an empty `sites.json` (`{"hosts": {}}`), an `env` file with every setting commented out at its
default (see the variables below), and an empty `references/`. The files it writes behave exactly like having
no folder. Nothing in that folder is touched by `/plugin update`, by `./install.sh` or by an uninstall, and the
seeding never overwrites or changes a file that is already there.

| In your folder | What it is for |
|---|---|
| `*.md` (for example `rules.md`) | Your own rules: the sites you log into, the accounts to check, tools you have, extra rungs, the language to answer in. The skill tells Claude to run `bin/user-config.sh` first and read these files before the rest of `SKILL.md`; where they disagree, yours win |
| `references/` | Your own reference notes. A file with the same name as one in the skill's `references/` replaces it; other files add to them |
| `sites.json` | Your registry, laid over the bundled one: the bundled hosts first, then yours; a host in both is your entry, whole. New bundled hosts from plugin updates still reach you. A full copy of an older bundled file keeps working (it overrides every host it lists). Claude records new routes here; `bin/sites <host>` shows the merged entry |
| `env` | Shell file read by every script: API keys and any setting from the table below (for example `WEB_UNLOCK_SEARCH_ORDER=...` or `CHROME_REAL_APP=...`). A variable already set in the environment wins. `fetch.sh` and `search.sh` export the file's values for the CLIs they call; `chrome-real.sh` takes only `CHROME_REAL_*` and does not pass API keys to Chrome. `chmod 600`; `user-config.sh` only says whether it exists |

`bin/user-config.sh` prints one line per item:

```
home /Users/me/.config/web-unlock (exists)
rules /Users/me/.config/web-unlock/rules.md
reference /Users/me/.config/web-unlock/references/search-doctrine.md replaces .../references/search-doctrine.md
sites /Users/me/.config/web-unlock/sites.json (93 hosts, from your folder; 98 with the bundled ones)
env /Users/me/.config/web-unlock/env (present)
```

If you also keep a personal skill called `web-unlock` in `~/.claude/skills/`, Claude sees two skills with
almost the same description (`web-unlock` and the plugin's `web-unlock:web-unlock`) and may load either.
Move its content into your folder (its rules into `rules.md`, its registry into `sites.json`, its notes into
`references/`) and remove the personal copy, or keep only the personal one.

### Variables

All optional. Each can be set in the environment or in the `env` file of your folder; a value already set in
the environment wins over the file. These settings reach this skill's scripts only, not web-unlock-guard.

| Env var | Default | Meaning |
|---|---|---|
| `WEB_UNLOCK_HOME` | `~/.config/web-unlock` | Your own folder. Environment only: a `WEB_UNLOCK_HOME` line in the `env` file is ignored |
| `WEB_UNLOCK_SITES` | `sites.json` in your folder | Your site registry, laid over the bundled one |
| `WEB_UNLOCK_ENV` | `env` in your folder | Shell file with API keys and settings, read by every script (environment only) |
| `WEB_UNLOCK_SEARCH_ORDER` | `exa-mcp exa serper tavily firecrawl` | Providers `search.sh` tries, in order (space or comma separated; ones left out are skipped) |
| `WEB_UNLOCK_TMP` | `$TMPDIR/web-unlock` | Where fetched pages go when `-o` is not given (made private, `chmod 700`; refused if it is a symlink or another user's folder). With `-o`, the page goes to exactly that file |
| `WEB_UNLOCK_ACCEPT_LANGUAGE` | `en-US,en;q=0.9` | `Accept-Language` for plain curl |
| `WEB_UNLOCK_NO_SCRAPLING` | unset | `1` skips Scrapling in `fetch.sh` (headless and visible window) |
| `WEB_UNLOCK_NO_CURL_CFFI`, `_NO_OC`, `_NO_LIGHTPANDA`, `_NO_MOLI`, `_NO_OBSCURA`, `_NO_FIRECRAWL_LOCAL`, `_NO_FIRECRAWL` | unset | `1` skips that rung of `fetch.sh` |
| `WEB_UNLOCK_HEADFUL` | unset | `1` turns ON the Scrapling run with a visible browser window (needs a display; off by default so no window opens unasked) |
| `WEB_UNLOCK_LIGHTPANDA`, `WEB_UNLOCK_MOLI`, `WEB_UNLOCK_OBSCURA`, `WEB_UNLOCK_FIRECRAWL_LOCAL` | binary on `PATH` | Path to that binary when it is not on `PATH` |
| `WEB_UNLOCK_RUNG_TIMEOUT` | `60` | Seconds per optional rung, whole seconds from 10 to 3600, anything else means 60 (needs `timeout` or `gtimeout`) |
| `CHROME_REAL_PORT` | `9223` | CDP port of the automation Chrome (9222 is usually your main Chrome's) |
| `CHROME_REAL_PROFILE` | `~/.chrome-automation-profile` | Its profile folder. Refuses your real Chrome profile |
| `CHROME_REAL_APP` | macOS: Chrome Beta if installed, else Chrome. Linux: first of google-chrome-beta, google-chrome, chromium | Browser to launch |
| `PLAYWRIGHT_CORE_PATH` | local, then global npm | Where `cdp.mjs` finds `playwright-core` |
| `WEB_UNLOCK_REMOTE` | empty (off) | Server mode: the server's ssh name (as in `ssh <name>`). See below |
| `WEB_UNLOCK_REMOTE_RUN` | empty | Prefix to run there, e.g. `docker exec -i web-unlock-runner`. Empty = directly on the server |
| `WEB_UNLOCK_REMOTE_PROXY` | empty (no proxy pass) | Proxy for pass 2, as the server sees it. Never used on this computer |
| `WEB_UNLOCK_PROXY` | empty | Proxy for pass 2 when you have no server (a residential proxy, for example). Used on this computer only |
| `WEB_UNLOCK_PROXY_LIMIT` | `10` | Proxy passes per host per hour; past that pass 2 is skipped and the line says so |
| `WEB_UNLOCK_REMOTE_LOCAL` | `1` | `1` = after a real block on the server, try on this computer too; `0` = go to L2 |
| `WEB_UNLOCK_PASS_BUDGET` | `30` | Seconds per pass. Only with the server or a proxy set |
| `WEB_UNLOCK_REMOTE_DNS` | `1.1.1.1 8.8.8.8` | DNS servers of the containers `remote.sh setup --docker` makes (so the printed firewall rules cannot cut DNS) |
| `WEB_UNLOCK_REMOTE_TZ` | empty (UTC) | Time zone name (`Europe/Berlin`) for the Chrome container `remote.sh setup --docker --chrome` makes, so the page sees a zone that matches the server's IP. Applies when the container is made again |
| `WEB_UNLOCK_REMOTE_BUILD` | empty (`docker build -t`) | Command on the server that builds the images of `remote.sh setup --docker`, called as `<command> <image:tag> <folder>`. For a server short on memory: a script there that builds on another machine and loads the image back |
| `WEB_UNLOCK_REMOTE_CHROME_MIN_MB` | `1536` | `chrome-real.sh start` on the server refuses to start the Chrome container when the server has less free memory (MemAvailable) than this, so the server's other services keep theirs |
| `CHROME_REAL_REMOTE` | empty | `1` = `chrome-real.sh` runs the automation Chrome in a container on the server, through an ssh tunnel |
| `CHROME_REAL_VNC_PORT` | `5901` | Local port of that Chrome's screen (VNC, same tunnel) |

Keys read from the env file, each optional: `EXA_API_KEY`, `SERPER_API_KEY`, `JINA_API_KEY`,
`BRIGHTDATA_API_KEY` + `BRIGHTDATA_UNLOCKER_ZONE`. Keep the file out of any repo (`chmod 600`).


## Crawl a whole site

`fetch.sh` reads one URL. To save every page of a site (docs, a catalog, a blog) as markdown, use
[Firecrawl Local](https://github.com/firecrawl/firecrawl/tree/main/apps/local) directly; web-unlock does not wrap it:

```bash
FIRECRAWL_CLOUD=off firecrawl-local crawl https://docs.example.com --limit 50 --out ./pages --public-only
```

One `.md` file per page lands in `./pages`. `--max-depth`, `--include` / `--exclude` (path regexes) and
`--entire-domain` narrow or widen it; it reads `robots.txt`. Always set `FIRECRAWL_CLOUD=off`, or pages that fail
locally are sent to Firecrawl Cloud. Measured 2026-12-10 on a 4-core VPS: 50 pages in 2 to 5 s, 15 to 230 MB peak;
10 JavaScript pages with Chromium forced (`--browser always`) took 8 s and 540 MB.

On a server, run it as a throwaway container so nothing stays running: build `cargo install firecrawl-local`
without LTO (`CARGO_PROFILE_RELEASE_LTO=false`; the LTO build ran out of memory on an 8 GB machine) onto
`debian:bookworm-slim` with `chromium`, and run it as a non-root user (Chromium refuses root) with
`--security-opt seccomp=<Playwright's seccomp_profile.json>` (Chromium's sandbox needs `clone`, `setns` and
`unshare`; do not use `seccomp=unconfined`). A proxy in `HTTPS_PROXY` covers only the plain fetches: Chromium
inside Firecrawl Local goes out through its own guard and ignores it, so through a proxy use `--browser never`.

## Optional: run the ladder on your own server

If you set nothing, nothing changes: `fetch.sh` works on your computer exactly as described above, with no new
time limit and no new field in its output. If you have a server (a VPS, a home PC, a Raspberry Pi), one line in
your `env` file moves the page reads there, so the headless browsers use the server's memory, not yours.

```
WEB_UNLOCK_REMOTE=my-server                               # the name you give to ssh
WEB_UNLOCK_REMOTE_RUN="docker exec -i web-unlock-runner"  # if you used remote.sh setup --docker
WEB_UNLOCK_REMOTE_PROXY=http://10.0.0.1:8888              # optional: a proxy the server can use (pass 2)
```

Then `fetch.sh` runs passes, each only if the one before really got blocked:

| Pass | Where | What |
|---|---|---|
| 1 | server | the L0-L1 ladder, direct. Skipped for a host whose `sites.json` entry has `"via": "proxy"` |
| 2 | server (`WEB_UNLOCK_REMOTE_PROXY`) or here (`WEB_UNLOCK_PROXY`) | curl, curl_cffi and Scrapling through the proxy, at most `WEB_UNLOCK_PROXY_LIMIT` per host and hour. A proxy that is down stops the pass at once |
| 3 | this computer | the L0-L1 ladder. After a real block on the server only if `WEB_UNLOCK_REMOTE_LOCAL=1` (default); always when the server could not be reached or failed |
| 4 | this computer | L2 (a known route, or Bright Data). API keys never leave your computer |

Each pass gets `WEB_UNLOCK_PASS_BUDGET` seconds (30), enforced on the server too. Only `http://` and `https://`
URLs are fetched in this mode. The OK line gets one more field at the end: `via=remote`, `via=remote+proxy`,
`via=local` or `via=local+proxy`. Only an exit code 2 with a well-formed `BLOCKED` line from the server counts
as a block. ssh failing, a timeout, a busy server, a cut transfer or a proxy that is down are **infrastructure
failures**: they move on to the next pass, and if no pass reached the site the line is `FAILED ... (infra)`
(exit 1), which never goes into `sites.json`. Inside a pass the same rule holds: a pass where no step got an
HTTP status or a page to judge (DNS or network down on the server, `node` missing, a proxy answering `407`) ends
`FAILED ... (infra)`, not `BLOCKED`.

Worst case, a page that fails everywhere takes about 205 s: the server pass (budget + 10 s for ssh), the proxy
pass (the same), the pass on this computer (budget + 5 s) and Bright Data (up to 90 s). With
`WEB_UNLOCK_PASS_BUDGET=30` that is 40 + 40 + 35 + 90 s.

How it talks to the server: plain ssh with the key you already use (`BatchMode=yes`, `ConnectTimeout=5`), no new
port and no web service. Each call sends, on stdin, a ~35 KB bundle: `fetch.sh`, the detector, `config.sh`,
`remote/runner.sh`, the URL and the proxy. The server writes it to a temp folder, runs it and deletes it, so it
never runs an old version, and the URL never shows on a command line. ssh runs with a clean environment
(`env -i`), and on the server the runner reads no settings file (`WEB_UNLOCK_ENV=/dev/null`,
`WEB_UNLOCK_ROLE=runner`) and never calls another server. Browser rungs take one browser slot at a time
(`flock`), waiting at most 10 s for it. While the slot is taken (the logged-in Chrome holds it as long as it runs)
the pass skips only the browser rungs and says so (`skipped: lightpanda (browser slot busy on the server)`); curl,
curl_cffi and r.jina.ai still run.

**Setup.** `bin/remote.sh setup <server> --docker` builds an image with the tools only (curl_cffi, Scrapling and
its browser, Lightpanda, Moli, Obscura when their downloads work, node) and starts `web-unlock-runner` with
`--memory=1g --memory-swap=1g --pids-limit 256 --tmpfs /tmp:size=256m`, on its own network `web-unlock-net`
(bridge `wu-br0`, containers cannot talk to each other). The containers resolve names through public DNS servers
(`WEB_UNLOCK_REMOTE_DNS`, default `1.1.1.1 8.8.8.8`), not the server's own resolver, which on many clouds sits in a
private range the firewall rules below block. Without `--docker` it only prints what to install on
the server. `bin/remote.sh status` lists the tools, the memory, and each tool's exit IP, direct and through the
proxy. `bin/remote.sh test <url> [--proxy]` runs one pass and prints its line.

**Security.**
- Pages could ask the server's browsers for addresses inside your network (SSRF: `169.254.169.254`, other
  containers, services on the server). `remote.sh setup --docker` **prints** the firewall rules that block every
  private range from `wu-br0` except the proxy's IP and port (`DOCKER-USER` for forwarded traffic, `INPUT` for the
  server itself) and the proxy's `Allow` line; it never changes the firewall itself. **Without Docker there is no
  such protection.**
- Each page is capped at 20 MB on the server (curl `--max-filesize`, a chunked read in curl_cffi, and `/tmp`
  limited to 256 MB in the container).
- curl and curl_cffi get the proxy from the environment, never from a command line. Scrapling only takes `--proxy`
  on its command line, so a password in the proxy shows in the process list of the machine that runs it: the
  server for `WEB_UNLOCK_REMOTE_PROXY`, this computer for `WEB_UNLOCK_PROXY`. Prefer a proxy without a password,
  or one that allows the server by IP. `remote.sh setup` never prints a proxy password, and `--chrome` refuses a
  proxy with one (Chrome ignores it, and `docker inspect` would show it).

**Logged-in Chrome on the server.** `bin/remote.sh setup <server> --docker --chrome` also builds
`web-unlock-chrome`: Google Chrome stable (Chromium on non-x86_64 servers, where Google publishes no Linux
build), a virtual screen (Xvfb) and VNC, with the profile in a volume so logins survive restarts. With
`CHROME_REAL_REMOTE=1`, `chrome-real.sh start` starts that container and opens an ssh tunnel, so the agent keeps
talking to `127.0.0.1:9223` and `cdp.mjs` works unchanged. CDP and VNC listen only on the server's `127.0.0.1`.
It goes out through `WEB_UNLOCK_REMOTE_PROXY` when set, runs with `--memory=1500m`, and stops after 15 minutes
with no CDP or VNC connection. It shares the one-browser slot with the runner. `chrome-real.sh login <url>` opens
the page and the server's screen (`vnc://localhost:5901`); `chrome-real.sh vnc-password` copies the screen's
password to your clipboard. Cookies from your own browser are never copied into it. Chrome runs with
`--no-sandbox` there (its sandbox needs privileges the container does not get; the container is the boundary,
started with `--cap-drop ALL`). Inside it, CDP and VNC listen on the container's address only, and CDP accepts
connections only from the network's gateway, where the published ports come from.

## Requirements

- `bash`, `curl`, `node` 22+ (the detector, `cdp.mjs`, CDP tab creation), `python3` (registry lookup, search
  output).

## Optional requirements

Nothing below is needed. Each script checks and skips what is missing, and says so.

| Tool | Used by | Without it |
|---|---|---|
| [Scrapling](https://github.com/D4Vinci/Scrapling) (`scrapling` CLI) | `fetch.sh` L1, P2/P3 in the skill | skipped; the cascade goes on to Firecrawl or L2 |
| [curl_cffi](https://github.com/lexiforest/curl_cffi) (Python package, importable by the `python3` on `PATH`) | `fetch.sh` L0 | skipped |
| [Lightpanda](https://github.com/lightpanda-io/browser), Moli, Obscura, [Firecrawl Local](https://github.com/firecrawl/firecrawl/tree/main/apps/local) (binaries on `PATH`, or `WEB_UNLOCK_LIGHTPANDA` / `_MOLI` / `_OBSCURA` / `_FIRECRAWL_LOCAL`) | `fetch.sh` L1 | each skipped |
| [Firecrawl](https://firecrawl.dev) CLI (paid credits) | `fetch.sh` L1, `search.sh` | skipped |
| Bright Data Web Unlocker (key + zone) | `fetch.sh` L2 | `fetch.sh` prints `BLOCKED ... L2 unavailable` with next steps |
| `mcporter` (free Exa MCP endpoint) | `search.sh` first provider | next provider |
| Exa or Serper API key | `search.sh` | next provider; with none at all, Claude falls back to its built-in search |
| Tavily CLI (`tvly`) | `search.sh` | next provider |
| Google Chrome / Chrome Beta / Chromium | `chrome-real.sh` | it prints where it looked and how to set `CHROME_REAL_APP` |
| `playwright-core` (npm) | `cdp.mjs` | exits with an install hint (code 3) |
| OpenCLI, Claude in Chrome, agent-browser, PinchTab, Camoufox, cloud browsers (Kernel, Browser Use), Apify | named in the skill's ladders | Claude skips those rungs |
| [web-unlock-guard](https://github.com/lucas-saldanha-werneck/web-unlock-guard) | enforces the ladder | the skill still works; nothing stops repeated retries |

## Platform

- `fetch.sh`, `search.sh`, `blocked`: macOS, Linux, Windows (Git Bash).
- `chrome-real.sh`: macOS and Linux. On Windows it says it is unsupported; start Chrome yourself with
  `--user-data-dir=<own folder> --remote-debugging-port=9223` and use `cdp.mjs`.
- Tests run on all three in CI.

## Tests

```
bash tests/run.sh
```

No network: `curl`, `mcporter`, `tvly` and `scrapling`, `lightpanda`, `moli`, `obscura` and `firecrawl-local` are fakes on a sandboxed `PATH`, and `HOME` is a temp
folder. It covers the detector on synthetic block pages, every `fetch.sh` layer and registry lookup, search
failover, order and normalization, server mode with a fake `ssh` (off = the same output as before, byte for
byte; the server, proxy, limit, ssh-down, injection, key-leak and infrastructure-failure cases; `remote.sh setup`;
`chrome-real.sh` on a server), the user folder (`WEB_UNLOCK_HOME`, its `env`, rules, references and
registry), the first-run seeding (created when missing, existing files byte-identical, overrides respected,
no crash on a read-only folder, seeded defaults behave like no folder), `chrome-real.sh` refusals, and
`install.sh`.

`tests/docker/server.sh` (CI, Ubuntu only; needs Docker, sudo and the network) runs `remote.sh setup --docker
--chrome` against the machine's own Docker through an ssh stand-in, then checks DNS and a pass in the runner, that
the runner cannot reach the Chrome container, CDP on `127.0.0.1:9223`, and the same after applying the printed
firewall rules.

## Uninstall

```
/plugin uninstall web-unlock@lucas-tools
```

or `./install.sh --uninstall`. Your registry and keys in `~/.config/web-unlock` stay; delete that folder
yourself if you want. `rm -rf ~/.chrome-automation-profile` removes the automation Chrome's profile.

## Limits

- Server mode is tested with a fake `ssh` in the suite. It was run once against a real Linux x86_64 server with
  Docker (setup, firewall rules, a fetch through the runner); other distributions, arm64 and rootless Docker were
  not tried.
- The live checks were `fetch.sh` (L0 and r.jina.ai) and `search.sh` (free Exa MCP) on macOS against public
  pages. `chrome-real.sh start` and `cdp.mjs` against a real Chrome were not re-run for this release; on Linux
  they were never run.
- Detection works on text patterns. An unknown block page reads as OK, and a page that quotes a block
  signature can read as blocked.
- Free endpoints (r.jina.ai, the Exa MCP) rate-limit parallel calls. Run them one at a time.

## License

MIT

Built with Claude Code

## Security

See [SECURITY.md](SECURITY.md) for what this plugin accesses and how to report a vulnerability.
