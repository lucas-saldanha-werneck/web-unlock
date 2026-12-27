# Changelog

All notable changes to this plugin. Versions follow `.claude-plugin/plugin.json`.

## 0.5.3 (2026-12-27)

- SKILL.md and `references/block-signals.md`: test a saved page with `bin/blocked <file> --expect-page`. Without the
  flag, a small empty JavaScript shell reads as OK (seen on 2 of 6 live pages, 4 and 7 KB of HTML).
- SKILL.md: `cdp.mjs --text` prints to stdout, so the example now shows `> f`. Agents wrote `--text file`, which
  saves nothing.

## 0.5.2 (2026-12-10)

- New optional L1 rung: Firecrawl Local (`firecrawl-local`, the free Rust build of Firecrawl), after Obscura and
  before Scrapling. Binary from `PATH` or `WEB_UNLOCK_FIRECRAWL_LOCAL`; off with `WEB_UNLOCK_NO_FIRECRAWL_LOCAL=1`;
  skipped and named in the BLOCKED line when not installed. It runs with `FIRECRAWL_CLOUD=off` so it never falls
  back to Firecrawl Cloud. Measured on the server list of 118 URLs: 74 read directly, 80 through a tunnel.
- Docs: "Crawl a whole site" (README and `references/server-mode.md`): `firecrawl-local crawl` for saving a whole
  site as markdown, how to run it in a container on a server, and that Chromium inside it ignores `HTTPS_PROXY`.

## 0.5.1 (2026-12-09)

- New option `WEB_UNLOCK_REMOTE_BUILD`: a command on the server that builds the images of `remote.sh setup --docker`,
  called as `<command> <image:tag> <folder>`. Empty (the default) keeps `docker build -t`. For a server short on
  memory, a script there can build on another machine and load the image back. Anything but letters, digits and
  `space . _ / = -` is refused before ssh.

## 0.5.0 (2026-12-06)

Shorter skill, same behaviour. The SKILL.md went from 16,047 to about 10,300 characters: the Purpose, Instructions, Prerequisites, Limitations, Troubleshooting and Examples sections repeated the body and are gone, and the server-mode details, cascade timings and per-rung switches moved to `references/server-mode.md`, which the skill loads only when it needs them. No script changed.

## 0.4.1 (2026-12-04)

- New option `WEB_UNLOCK_REMOTE_TZ` (a time zone name such as `Europe/Berlin`): `remote.sh setup --docker --chrome`
  makes the Chrome container with `-e TZ=<zone>`. Empty (the default) adds nothing, so the container stays in UTC as
  before. Some bot checks compare the browser's zone with the IP's location. A name with anything but letters,
  digits and `_ / + -` is refused before ssh. The Chrome image now installs `tzdata`.

## 0.4.0 (2026-12-03)

- Optional server mode, off unless `WEB_UNLOCK_REMOTE` or `WEB_UNLOCK_PROXY` is set (off = the same output as
  0.3.10, checked byte for byte in the tests). `fetch.sh` runs passes: the L0-L1 ladder on your server over ssh,
  then curl / curl_cffi / Scrapling through a proxy (`WEB_UNLOCK_REMOTE_PROXY` on the server or `WEB_UNLOCK_PROXY`
  here, `WEB_UNLOCK_PROXY_LIMIT` per host and hour), then this computer (`WEB_UNLOCK_REMOTE_LOCAL`), then L2 here.
  `WEB_UNLOCK_PASS_BUDGET` seconds per pass (30); only http(s) URLs; OK lines end with `via=...`; infrastructure
  failures (ssh, timeout, busy server, cut transfer, proxy down) are `FAILED ... (infra)`, never BLOCKED.
- The code travels with each call (a bundle on stdin with the URL and the proxy), ssh runs with `env -i`, and the
  server-side runner forces `WEB_UNLOCK_ENV=/dev/null` and `WEB_UNLOCK_ROLE=runner`: no key leaves your computer.
- New `bin/remote.sh` (`setup <server> [--docker] [--chrome]`, `status`, `test <url>`), `remote/runner.sh`, a
  tools-only Docker image and a logged-in Chrome image (Chrome stable, Xvfb, VNC; CDP and VNC on the server's
  127.0.0.1 only, ssh tunnel, stops after 15 min unused, `--memory=1500m`). Firewall rules are printed, never applied.
- `chrome-real.sh`: `CHROME_REAL_REMOTE=1` runs the automation Chrome on the server; new `vnc-password`.
- `sites.json`: a `"via": "proxy"` field (read by `fetch.sh`, `lib/sites.py via <host>`); SKILL.md says how to
  merge it into an existing entry.
- Tests: a fake ssh first on PATH, and every `WEB_UNLOCK_*` / `CHROME_REAL_*` variable cleared at the start.
- Server Chrome: `cdp.mjs` never closes the last tab (Chrome on Linux quits when its last tab closes, so the first
  `cdp.mjs` call stopped the server's Chrome), and the container closes Chrome's tabs before TERM, on stop and when
  idle, so a login made just before `chrome-real.sh stop` is written to the profile.
- Shared servers: both containers run with `--oom-score-adj 1000`, so if the server runs out of memory the kernel
  stops them before anything else on it, and `chrome-real.sh start` refuses to start the Chrome container when the
  server has less free memory than `WEB_UNLOCK_REMOTE_CHROME_MIN_MB` (1536).
- Review fixes: the containers use public DNS servers (`WEB_UNLOCK_REMOTE_DNS`, default `1.1.1.1 8.8.8.8`) so
  the printed firewall rules cannot cut DNS, and the printed checks include DNS; inside a pass, no HTTP status and
  no detector verdict (DNS down, `node` missing, a proxy answering 407) is `FAILED ... (infra)`, not BLOCKED;
  `--start L2` with server mode on is BLOCKED (exit 2) again; the local proxy pass keeps the proxy off command
  lines; `setup` masks a proxy password and `--chrome` refuses a proxy with one; browser rungs close the lock's
  descriptor, and a busy browser slot skips only the browser rungs (10 s wait) instead of failing the pass; the
  Chrome container runs with `--cap-drop ALL`, CDP/VNC bound to its own address and CDP to the gateway only;
  `remote.sh test -o` without a file no longer loops; proxy lines are printed only with a proxy, no ip6tables line.

## 0.3.10 (2026-12-03)

- `fetch.sh`: new optional rungs, chosen from a measured test (177 real sites, 2 rounds, 9 methods). L0 adds curl_cffi (Chrome TLS identity, when the python found can import it). L1 adds Lightpanda, Moli and Obscura (when installed) after r.jina.ai, and, opt-in with `WEB_UNLOCK_HEADFUL=1`, Scrapling with a visible window after headless Scrapling (see below).
- Every optional rung can be turned off with `WEB_UNLOCK_NO_<CURL_CFFI|OC|LIGHTPANDA|MOLI|OBSCURA|SCRAPLING|FIRECRAWL>=1`; binaries come from `PATH` or `WEB_UNLOCK_LIGHTPANDA` / `WEB_UNLOCK_MOLI` / `WEB_UNLOCK_OBSCURA`. A BLOCKED line now ends with `| skipped: ...` naming each rung that did not run and why. Each optional rung (oc, curl_cffi, Lightpanda, Moli, Obscura, each Scrapling run, Firecrawl) is capped at `WEB_UNLOCK_RUNG_TIMEOUT` seconds (default 60; whole seconds from 10 to 3600, anything else falls back to 60) when `timeout` or `gtimeout` exists. Worst case with every rung installed and blocked: about 11 minutes at 60.
- The visible-window Scrapling rung is opt-in: it runs only with `WEB_UNLOCK_HEADFUL=1` (and a display), so a robot never opens a browser window on your screen unasked. When skipped, the BLOCKED line says `headed Scrapling (set WEB_UNLOCK_HEADFUL=1)`.
- Detector: an r.jina.ai reply with an empty `Markdown Content:` (or its CAPTCHA warning on a thin body) is BLOCKED (`reader-empty-content`, `reader-captcha-warning`), not OK. Fixes a false OK on a header-only reply.
- Detector: Vercel's "Security Checkpoint" page ("We're verifying your browser") is BLOCKED (`vercel-checkpoint`), not OK. Lightpanda returned it as a 129-byte page on two sites from a datacenter IP.
- Detector: the F5 BIG-IP "Request Rejected ... Your support ID is" page is BLOCKED (`f5-asm-block`), even with HTTP 200.
- Detector: both of these count only on a short page (under 2000 visible characters), so a docs page, blog post or forum answer that quotes them stays OK.
- Detector: three more false OKs from the 2026-12-03 run are BLOCKED. r.jina.ai returning its own browser's navigation error as the page ("AssertionFailureError: Failed to goto ... net::ERR_SSL_...", as text or JSON) is `reader-navigation-error`. A short Portuguese service error page ("ocorreu uma falha na utilização do serviço") is `error-wall`, under the same short-page rule as the existing Portuguese wall; the generic "tente novamente ou volte mais tarde" alone (a hidden toast, for example) does not count. An r.jina.ai reply whose `Final URL:` is a sign-in page is `reader-login-redirect`, unless the URL asked for was itself a sign-in page. A sign-in page is a path segment that is exactly `login`, `signin`, `sign-in`, `loginpage`, `ServiceLogin` (or `login.html` and the like), `/auth` as the first segment, or an `accounts.*` / `login.*` host; a repository such as `github.com/supabase/auth` or `github.com/x/react-login` does not count.
- Agensi scripts (`check_blocked.py`, `fetch_page.py`) print UTF-8 on every platform, so a non-ASCII match no longer comes out garbled on Windows when the output is piped.
- `fetch.sh`: curl_cffi no longer sends the fixed Chrome/140 Mac User-Agent, so the headers match the TLS identity `impersonate="chrome"` picks (Accept-Language is still sent). Moli and Obscura save raw HTML, so without `-o` the file gets `.html`, as L0 does. A `WEB_UNLOCK_LIGHTPANDA` / `WEB_UNLOCK_MOLI` / `WEB_UNLOCK_OBSCURA` that points to a folder is not taken as the binary.
- Tests for the skip logic of the new rungs, the curl_cffi rung (with a fake module, no network), bad `WEB_UNLOCK_RUNG_TIMEOUT` values, and the detector change, with pages that quote a block page and must stay OK. The test suite turns the curl_cffi rung off for every other run, so it never reaches the network when the host python has curl_cffi.

## 0.3.9 (2026-11-19)

- Security: API keys (Exa, Serper, Jina, Bright Data) are passed to curl on stdin (`--config -`) instead of `-H` arguments, so they no longer show in the process list.

## 0.3.8 (2026-11-13)

- Skill schema and score: version and tags in the frontmatter, third-person description, Purpose, Prerequisites, Limitations and Troubleshooting sections; skill score badge.
- README: demo video and badges; adds SECURITY.md.

## 0.3.7 (2026-11-13)

- Add author metadata, Instructions and Examples sections to SKILL.md.

## 0.3.6 (2026-11-12)

- Fix invalid YAML in the SKILL.md frontmatter.

## 0.3.5 (2026-11-12)

- `fetch.sh`: a private work folder per run; curl failures and 4xx/5xx no longer count as OK; L0 honors `-o`.
- Detector: a 4xx/5xx with `--expect-page` is not a page; `search.sh` checks `-n`.
- `chrome-real.sh --fresh` only deletes a folder it created; uninstall checks the install marker.

## 0.3.4 (2026-11-11)

- Points to the catalog repo's new name, `lucas-tools`.

## 0.3.3 (2026-11-11)

- Catalog renamed to `lucas-tools`.

## 0.3.2 (2026-11-11)

- `chrome-real.sh`: the process lookup no longer matches itself.

## 0.3.1 (2026-11-09)

- Docs: one-line description, catalog install, one Settings section.

## 0.3.0 (2026-11-09)

- The detector catches the Cloudflare verification page through r.jina.ai; `oc` is the first L1 reader.

## 0.2.1 (2026-11-08)

- The detector works under a parent `package.json` with type commonjs.

## 0.2.0 (2026-11-08)

- A user folder for rules, references, registry and settings that survive updates, created on first run.
- Detector: Mercado Livre's Portuguese error wall; review fixes for env precedence, symlinks and relative paths.

## 0.1.0 (2026-11-08)

- First release: a skill for blocked web pages, with fetch, search, detector and real-Chrome scripts.
