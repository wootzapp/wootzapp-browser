# syntax=docker/dockerfile:1
FROM node:24-bookworm-slim AS node-runtime

FROM ubuntu:24.04

ARG VCS_REF=unknown

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    CHROMIUM_BIN=/opt/wootzapp/chrome \
    CHROMIUM_RUNTIME_DIR=/tmp/chromium-runtime \
    CHROMIUM_HOME=/home/wootz \
    CHROMIUM_USER_DATA_DIR=/home/wootz/wootz-browser-sessions \
    CHROMIUM_HEADLESS=0 \
    CHROMIUM_RESET_PROFILE=0 \
    CHROMIUM_CDP_PORT=9223 \
    CDP_PORT=9222 \
    DISPLAY=:0 \
    VNC_PORT=5900 \
    NOVNC_PORT=6080 \
    VNC_SCREEN=1365x768x24

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
      ca-certificates \
      fontconfig \
      fonts-liberation \
      libasound2t64 \
      libatk-bridge2.0-0 \
      libatk1.0-0 \
      libatspi2.0-0 \
      libcairo2 \
      libcups2 \
      libcurl4 \
      libdbus-1-3 \
      libdrm2 \
      libexpat1 \
      libgbm1 \
      libglib2.0-0 \
      libgtk-3-0 \
      libnspr4 \
      libnss3 \
      libpango-1.0-0 \
      libpangocairo-1.0-0 \
      libx11-6 \
      libx11-xcb1 \
      libxcb1 \
      libxcomposite1 \
      libxdamage1 \
      libxext6 \
      libxfixes3 \
      libxkbcommon0 \
      libxrandr2 \
      libxrender1 \
      libxshmfence1 \
      libxss1 \
      libxtst6 \
      novnc \
      python3 \
      socat \
      util-linux \
      websockify \
      x11vnc \
      xvfb \
    && rm -rf /var/lib/apt/lists/*

ARG WOOTZ_UID=1200
ARG WOOTZ_GID=1200
RUN groupadd --gid "${WOOTZ_GID}" wootz \
    && useradd --uid "${WOOTZ_UID}" --gid wootz --create-home \
      --home-dir /home/wootz --shell /bin/bash wootz \
    && mkdir -p \
      /opt/wootzapp \
      /home/wootz/wootz-browser-sessions \
      /tmp/chromium-runtime \
      /tmp/.X11-unix \
    && chmod 1777 /tmp/.X11-unix \
    && chown -R wootz:wootz \
      /opt/wootzapp \
      /home/wootz \
      /tmp/chromium-runtime

COPY --from=node-runtime /usr/local/bin/node /usr/local/bin/node
COPY --from=node-runtime /usr/local/lib/node_modules/ /usr/local/lib/node_modules/
RUN ln -sf /usr/local/lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -sf /usr/local/lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx

WORKDIR /opt/agent-browser
COPY agent-browser/package.json agent-browser/package-lock.json ./
RUN npm ci --omit=dev \
    && ln -sf /opt/agent-browser/node_modules/.bin/agent-browser \
      /usr/local/bin/agent-browser \
    && agent-browser --version

COPY --chown=wootz:wootz build/ /opt/wootzapp/
COPY --chmod=0755 entrypoint.sh /usr/local/bin/chromium-runtime-entrypoint

LABEL org.opencontainers.image.title="Wootzapp Browser" \
      org.opencontainers.image.source="https://github.com/wootzapp/wootzapp-browser" \
      org.opencontainers.image.revision="${VCS_REF}"

WORKDIR /home/wootz
EXPOSE 9222 5900 6080

HEALTHCHECK --interval=10s --timeout=5s --start-period=30s --retries=6 \
  CMD ["chromium-runtime-entrypoint", "status", "--quiet", "--timeout", "2"]

ENTRYPOINT ["chromium-runtime-entrypoint"]
CMD ["serve"]
