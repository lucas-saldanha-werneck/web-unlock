# web-unlock logged-in Chrome on a server: Google Chrome stable, a virtual screen (Xvfb) and VNC to see it.
# Built by: bin/remote.sh setup <server> --docker --chrome.  Started/stopped by: bin/chrome-real.sh (CHROME_REAL_REMOTE=1).
# The profile (logins) lives in the volume mounted at /data, so it survives restarts. Nothing is ever copied into it
# from another browser. CDP (9223) and VNC (5900) are published only on the server's 127.0.0.1 and reached through
# an ssh tunnel. The container stops by itself after 15 min without a CDP or VNC connection.
# Google publishes Chrome for Linux on x86_64; on other machines this image falls back to Debian's Chromium.
FROM debian:trixie-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl gnupg xvfb x11vnc socat tini util-linux procps tzdata \
      fonts-liberation fonts-noto-color-emoji \
 && if [ "$(dpkg --print-architecture)" = amd64 ]; then \
      curl -fsSL https://dl.google.com/linux/linux_signing_key.pub | gpg --dearmor -o /usr/share/keyrings/google-chrome.gpg \
      && echo "deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main" \
           > /etc/apt/sources.list.d/google-chrome.list \
      && apt-get update && apt-get install -y --no-install-recommends google-chrome-stable; \
    else \
      echo "not x86_64: Google Chrome stable is not published here, installing Chromium"; \
      apt-get install -y --no-install-recommends chromium; \
    fi \
 && rm -rf /var/lib/apt/lists/*

RUN useradd -m -u 1000 wu && mkdir -p /data /run/web-unlock /tmp/.X11-unix && chown wu:wu /data /run/web-unlock \
 && chmod 1777 /tmp/.X11-unix
COPY entrypoint.sh /usr/local/bin/web-unlock-chrome
RUN chmod 755 /usr/local/bin/web-unlock-chrome
USER wu
VOLUME /data
EXPOSE 9223 5900
ENTRYPOINT ["tini", "--", "/usr/local/bin/web-unlock-chrome"]
