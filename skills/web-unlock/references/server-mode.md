# Server mode and the fetch cascade (details)

Read this only when `WEB_UNLOCK_REMOTE` or `WEB_UNLOCK_PROXY` is set, or when you need to know which rung of the
`fetch.sh` cascade does what.

## Server mode
`fetch.sh` runs the same ladder on the user's server over ssh (pass 1), then curl, curl_cffi and Scrapling
through a proxy (pass 2, limited per host and hour), then on this computer (pass 3), then L2 here (keys never
leave this computer). The OK line ends with `via=remote`, `via=remote+proxy`, `via=local` or `via=local+proxy`;
the BLOCKED line adds `| passes: ...`. **`FAILED ... (infra)` is never a block**: ssh down, a timeout, a busy
server or a proxy that is down say nothing about the site. Never record it in `sites.json`, and do not tell the
user the site blocks.
- `bin/remote.sh test <url>` runs one server pass; `bin/remote.sh status` shows the server's tools and exit IPs.
- `chrome-real.sh` with `CHROME_REAL_REMOTE=1` runs route D's Chrome on the server instead (same port 9223 here,
  through an ssh tunnel; `chrome-real.sh login` opens the server's screen over VNC).
- When a host opened **only** through the proxy pass (`via=remote+proxy` or `via=local+proxy`, after the direct
  pass blocked), add `"via": "proxy"` to its entry in the user's `sites.json` so `fetch.sh` goes straight to
  the proxy next time. The user's entry replaces the bundled one whole, so **merge**: read the current entry
  with `bin/sites <host>`, keep its fields (route, how, tags) and add `via`. If the host is an `alias_of`
  another key, write `via` on the target entry. Never write `via` or any route from a `FAILED ... (infra)` line.

## Cascade rungs (`fetch.sh`)
Order: curl -> curl_cffi -> oc -> r.jina.ai -> Lightpanda -> Moli -> Obscura -> Firecrawl Local -> Scrapling headless -> Scrapling
with a visible window (opt-in) -> Firecrawl -> L2. Measured 2026-12-03 on 155 reachable sites: curl 65,
curl_cffi 94, r.jina.ai 100, Lightpanda 93, Moli 97, Obscura 106, real Chrome 109, Scrapling headless 111.
DataDome and Cloudflare WAF IP blocks fail every local rung: they go to L2.
- curl_cffi (Chrome TLS, if it imports): skip with `WEB_UNLOCK_NO_CURL_CFFI=1`.
- `oc raw <url>` ([only-cli](https://github.com/only-cli/oc): `npm install -g --allow-scripts=koffi @only-cli/oc`):
  exit 2 = no readable text (JavaScript-only page, challenge, wall). Read Indeed behind Cloudflare where
  r.jina.ai got the challenge page.
- `lightpanda fetch --dump markdown` (sends no User-Agent), `moli fetch`, `obscura fetch`: binaries from `PATH`
  or `WEB_UNLOCK_LIGHTPANDA` / `_MOLI` / `_OBSCURA`; each off with `WEB_UNLOCK_NO_<NAME>=1`.
- `firecrawl-local scrape <url> --markdown --public-only` (`cargo install firecrawl-local`, Rust; needs Chrome or
  Chromium on the machine for JavaScript pages): binary from `PATH` or `WEB_UNLOCK_FIRECRAWL_LOCAL`, off with
  `WEB_UNLOCK_NO_FIRECRAWL_LOCAL=1`. The rung sets `FIRECRAWL_CLOUD=off`: without it, Firecrawl Local sends a page
  that will not load to Firecrawl Cloud. Measured 2026-12-10 on a 118-URL server list (datacenter IP): 74 pages
  read, about the level of Moli (74); through a Brazilian tunnel 80, the level of curl_cffi. It adds almost nothing
  to the ladder (1 of the 118 hosts, a Mercado Livre list, that none of the 2026-12-03 methods up to Scrapling read;
  the other 33 it missed were read by one of them); it is here for being light (about 1 s per
  page, 11 MB idle, up to 1 GB with Chrome) and because it also crawls. Not for crawling through the ladder:
  `fetch.sh` reads one URL; see "Crawl a whole site" below.
- Scrapling: `scrapling extract fetch <url> <file.md> --solve-cloudflare`; free, local, passes Cloudflare
  Turnstile and interstitials with a spoofed TLS fingerprint; try it before paid services. If it asks for a
  browser install, run `scrapling install --force`. With `WEB_UNLOCK_HEADFUL=1` (macOS, or `DISPLAY` /
  `WAYLAND_DISPLAY` set) it adds `--no-headless`: a window opens for a few seconds; passed Turnstile / Imperva
  on 7 of 13 sites where every other local method failed.
- `firecrawl scrape`: uses credits; refuses some sites (LinkedIn).

## Crawl a whole site
`FIRECRAWL_CLOUD=off firecrawl-local crawl <url> --limit 50 --out <dir> --public-only` saves one markdown file
per page (`--max-depth`, `--include` / `--exclude` path regexes, `--entire-domain`; it reads `robots.txt`).
Measured 2026-12-10 on a 4-core VPS: 50 pages in 2 to 5 s, 15 to 230 MB peak; 10 pages with `--browser always`
8 s and 540 MB. In a container: non-root user (Chromium refuses root), Playwright's seccomp profile (not
`unconfined`), build without LTO. `HTTPS_PROXY` covers only plain fetches: Chromium inside Firecrawl Local
ignores it, so through a proxy pass `--browser never`. If the user's own rules name a crawl command on their
server, use that.
