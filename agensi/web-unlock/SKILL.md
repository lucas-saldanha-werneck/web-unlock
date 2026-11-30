---
name: web-unlock
description: >-
  What to do when a normal web fetch or search fails or comes back empty: tell a real page from a block
  page (Cloudflare "Just a moment", 403/429, captcha walls, login walls, empty JavaScript shells, reader
  errors), try the legitimate routes in order (plain fetch, a public reader, the site's official API or feed,
  the Internet Archive, Agensi page and search tools), and stop honestly when a site does not want automated
  access. Use when a page will not load, looks empty or blocked, or before concluding "it does not exist".
summary: >-
  When a web fetch comes back blocked or empty, detect the block, try only legitimate routes (public
  reader, official API, archive, Agensi tools) and stop honestly instead of guessing or bypassing.
version: "1.0.0"
tags: [web, research, fetch, blocked-page, cloudflare, search, archive]
---

# Web Unlock: read hard pages the legitimate way

Use this when your normal web tools (built-in fetch, built-in search, `curl`) returned a block page, an
empty shell, an error or nothing useful. It gives you a detector, an ordered list of legitimate routes and a
clear point to stop.

**Ground rules (always):**
- Never try to defeat a bot challenge or captcha, never fake being a browser, never use the user's cookies,
  passwords or logged-in browser, and never use a paid captcha-solving service. A challenge or login wall
  means the site does not want automated access: switch to another source or stop.
- Never print a page body to the terminal. Save it to a file and read the file.
- Never present a block page, a reader error or an old archive snapshot as the live page.
- Run fetches one at a time; free public endpoints rate-limit parallel calls.

## Scripts

Both scripts are single files with no dependencies beyond Python 3.8+. They read no other file and no
environment variable. Run each one exactly as shipped from a temporary file, passing arguments after the
script name.

- `scripts/check_blocked.py FILE [--status N] [--expect-page] [--json]`: prints `OK` (exit 0) or
  `BLOCKED:<reason> (<vendor>) - <match>` (exit 2). Use it on anything you saved from another tool.
  `--expect-page` also flags a near-empty page; `--status` passes the HTTP status you got.
- `scripts/fetch_page.py URL [-o FILE]`: tries direct fetch, then the public reader, then the newest
  Internet Archive snapshot, and prints one line: `OK <route> <file> <bytes>` (plus `snapshot=<date>` for the
  archive) or `BLOCKED <route>:<reason> ...`, then `robots: allowed|disallowed|unknown` and, when blocked,
  `next:` lines with public alternatives for that site. `--suggest` prints only the alternatives, with no
  network call. `--no-reader` and `--no-archive` skip those routes.

## Steps

1. **Check what you already have.** If a fetch or search result looks wrong (very short, "Just a moment",
   "Verify you are human", "Access Denied", a page of scripts with no text, a reader line "Warning: Target
   URL returned error 403"), save it to a file and run `scripts/check_blocked.py <file> --expect-page`. See
   `references/block-signals.md` for what each reason means. If it says `OK` and the content answers the
   question, you are done.
2. **Prefer an official route over the HTML page.** Run `scripts/fetch_page.py <url> --suggest`. If it names
   an official API, JSON endpoint, oEmbed or feed for that site (GitHub, Reddit, Wikipedia, YouTube, Hacker
   News, arXiv, Stack Overflow, PyPI, npm), use it: it is faster, structured and meant for programs. See
   `references/public-routes.md` for more sites and how to search.
3. **Fetch with the ladder.** Run `scripts/fetch_page.py <url>`. Read the file it names, not the terminal.
   - `OK direct` or `OK reader`: use it.
   - `OK archive ... snapshot=YYYYMMDDhhmmss`: use it only if an older copy answers the question, and tell
     the user the snapshot date. Prices, stock, schedules and job posts in a snapshot may be out of date.
   - `BLOCKED`: go to step 4. Do not retry the same route; the same route twice gives the same block.
4. **Use an Agensi tool, if the user has Agensi tools available.** Read one public page as clean text with
   `agensi:web.extract` (send the URL; use the text it returns), or pull typed fields with
   `agensi:web.extract.structured` (send the URL and a plain-English description or JSON schema of the
   fields; read `data`). One call per page. If it also comes back blocked or empty, stop on that page.
5. **Find the same facts elsewhere.** Search for the content on another public source: the official site or
   docs, a press release, a mirror, a news article, a cached copy in a search engine. Use your built-in
   search, or `agensi:google.serp.organic` (send `q` and `limit`; read `results`). Open the links you get
   before switching tools.
6. **Stop and say so.** If the page is behind a login, a captcha or a bot challenge on every route, stop.
   Tell the user in one or two lines: which routes you tried, the reason each one gave, and what they can do
   (open it in their own browser and paste the text, export it from the site, or point you to another
   source). If `robots: disallowed` came back, do not crawl that site beyond the single page the user asked
   for.

## Before saying "it does not exist"

"I did not find it" is a fact about your search; "it does not exist" is a claim about the world. Before you
conclude a negative, or publish a price list or comparison built from searches, read
`references/search-doctrine.md` and follow it.

## Limits

- Detection works on text patterns: an unknown block page can read as OK, and a page that quotes a block
  signature can read as blocked. When the content looks wrong, trust your reading over the `OK`.
- The public reader and the Internet Archive are third-party services with their own rate limits and gaps.
- This skill does not operate logged-in sites, click through pages, or read sites that block all automated
  access. That is by design.

## Examples

- A product page returns "Just a moment...". Run `scripts/fetch_page.py <url>`. It prints
  `OK reader /tmp/page-ab12.txt 48211`; read that file and answer from it.
- A LinkedIn profile returns an authwall. `fetch_page.py` prints `BLOCKED direct:http-999 reader:authwall
  archive:no-snapshot` and a `next:` line saying the site is login-walled. Stop and ask the user to paste the
  text.
- A GitHub file is needed. `fetch_page.py <url> --suggest` prints the raw file URL; fetch that instead of the
  HTML page.
