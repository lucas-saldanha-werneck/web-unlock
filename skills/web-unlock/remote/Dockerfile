# web-unlock runner image: the TOOLS only. The scripts are not in it: every call from your computer brings its
# own copy over ssh (remote/runner.sh), so this image changes only when a tool changes.
# Built and started by: bin/remote.sh setup <server> --docker
# No keys, no settings file: WEB_UNLOCK_ROLE=runner and WEB_UNLOCK_ENV=/dev/null are fixed here.
# No Xvfb: a virtual screen opened no extra site in the measured test.
FROM python:3.12-slim-trixie

RUN apt-get update \
 && apt-get install -y --no-install-recommends bash ca-certificates curl nodejs util-linux coreutils procps tar xz-utils \
 && rm -rf /var/lib/apt/lists/*

# curl_cffi (Chrome TLS identity) and Scrapling with its browser, shared by every user of the image.
ENV PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright
RUN pip install --no-cache-dir curl_cffi "scrapling[fetchers]" && scrapling install
RUN if [ -d /opt/ms-playwright ]; then chmod -R a+rX /opt/ms-playwright; fi

# Optional engines (fetch.sh skips each one that is missing; "remote.sh status" lists what is here).
# Override the download URLs with --build-arg if a release moved.
ARG LIGHTPANDA_URL=""
ARG MOLI_URL=""
ARG OBSCURA_URL=""
RUN set -u; mkdir -p /opt/wu/bin; arch="$(uname -m)"; \
    lp="${LIGHTPANDA_URL:-https://github.com/lightpanda-io/browser/releases/download/nightly/lightpanda-${arch}-linux}"; \
    mo="${MOLI_URL:-https://github.com/lexmount/moli/releases/latest/download/moli-${arch}-unknown-linux-gnu.tar.gz}"; \
    ob="${OBSCURA_URL:-https://github.com/h4ckf0r0day/obscura/releases/latest/download/obscura-${arch}-linux.tar.gz}"; \
    if curl -fsSL --max-time 300 "$lp" -o /opt/wu/bin/lightpanda; then chmod 755 /opt/wu/bin/lightpanda; else rm -f /opt/wu/bin/lightpanda; echo "optional: lightpanda not installed ($lp)"; fi; \
    for t in "moli $mo" "obscura $ob"; do n="${t%% *}"; u="${t#* }"; w="/tmp/$n"; mkdir -p "$w"; \
      if curl -fsSL --max-time 300 "$u" -o "$w/a.tgz" && tar -xzf "$w/a.tgz" -C "$w" && b="$(find "$w" -type f -name "$n" | head -n 1)" && [ -n "$b" ]; then \
        install -m 755 "$b" "/opt/wu/bin/$n"; else echo "optional: $n not installed ($u)"; fi; rm -rf "$w"; done

RUN useradd -m -u 1000 wu && mkdir -p /run/web-unlock && chown wu:wu /run/web-unlock
ENV PATH=/opt/wu/bin:$PATH \
    WEB_UNLOCK_ROLE=runner \
    WEB_UNLOCK_ENV=/dev/null \
    WEB_UNLOCK_LOCK_DIR=/run/web-unlock
USER wu
WORKDIR /home/wu
CMD ["sleep", "infinity"]
