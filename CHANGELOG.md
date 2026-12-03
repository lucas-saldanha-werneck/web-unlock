# Changelog

All notable changes to this plugin. Versions follow `.claude-plugin/plugin.json`.

## 0.3.10 (2026-12-03)

- `fetch.sh`: new optional rungs, chosen from a measured test (177 real sites, 2 rounds, 9 methods). L0 adds curl_cffi (Chrome TLS identity, when the python found can import it). L1 adds Lightpanda, Moli and Obscura (when installed) after r.jina.ai, and Scrapling with a visible window (only when a display exists) after headless Scrapling.
- Every optional rung can be turned off with `WEB_UNLOCK_NO_<CURL_CFFI|OC|LIGHTPANDA|MOLI|OBSCURA|SCRAPLING|FIRECRAWL>=1`; binaries come from `PATH` or `WEB_UNLOCK_LIGHTPANDA` / `WEB_UNLOCK_MOLI` / `WEB_UNLOCK_OBSCURA`. A BLOCKED line now ends with `| skipped: ...` naming each rung that did not run and why. About 60 s per optional rung when `timeout` or `gtimeout` exists (`WEB_UNLOCK_RUNG_TIMEOUT`).
- The visible-window Scrapling rung is opt-in: it runs only with `WEB_UNLOCK_HEADFUL=1` (and a display), so a robot never opens a browser window on your screen unasked. When skipped, the BLOCKED line says `headed Scrapling (set WEB_UNLOCK_HEADFUL=1)`.
- Detector: an r.jina.ai reply with an empty `Markdown Content:` (or its CAPTCHA warning on a thin body) is BLOCKED (`reader-empty-content`, `reader-captcha-warning`), not OK. Fixes a false OK on a header-only reply.
- Detector: Vercel's "Security Checkpoint" page ("We're verifying your browser") is BLOCKED (`vercel-checkpoint`), not OK. Lightpanda returned it as a 129-byte page on two sites from a datacenter IP.
- Detector: the F5 BIG-IP "Request Rejected ... Your support ID is" page is BLOCKED (`f5-asm-block`), even with HTTP 200.
- Detector: three more false OKs from the 2026-12-03 run are BLOCKED. r.jina.ai returning its own browser's navigation error as the page ("AssertionFailureError: Failed to goto ... net::ERR_SSL_...", as text or JSON) is `reader-navigation-error`. A short Portuguese service error page ("ocorreu uma falha na utilização do serviço", "tente novamente ou volte mais tarde") is `error-wall`, under the same short-page rule as the existing Portuguese wall. An r.jina.ai reply whose `Final URL:` is a sign-in page (a path segment such as `/login`, `/signin`, `/accounts/login/`, `/auth`) is `reader-login-redirect`, unless the URL asked for was itself a sign-in page.
- Agensi scripts (`check_blocked.py`, `fetch_page.py`) print UTF-8 on every platform, so a non-ASCII match no longer comes out garbled on Windows when the output is piped.
- Tests for the skip logic of the new rungs and for the detector change.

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
