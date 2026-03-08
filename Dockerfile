# syntax=docker/dockerfile:1
FROM node:22-slim

ENV DEBIAN_FRONTEND=noninteractive

# Enable non-free for Intel media driver (full codec support for Gen12+).
RUN sed -i 's/Components: main/Components: main non-free non-free-firmware/' /etc/apt/sources.list.d/debian.sources 2>/dev/null || \
    sed -i 's/bookworm main/bookworm main non-free non-free-firmware/' /etc/apt/sources.list 2>/dev/null || true

RUN apt-get update && apt-get install -y --no-install-recommends \
    curl \
    wget \
    gnupg \
    ca-certificates \
    # Wayland compositor + VNC
    sway \
    xwayland \
    seatd \
    wlr-randr \
    wayvnc \
    # noVNC (web-based VNC client for provider authentication)
    novnc \
    # Chrome dependency libraries
    libasound2 \
    libatk1.0-0 \
    libatk-bridge2.0-0 \
    libc6 \
    libcairo2 \
    libcups2 \
    libdbus-1-3 \
    libdrm2 \
    libexpat1 \
    libfontconfig1 \
    libgbm1 \
    libgcc1 \
    libgdk-pixbuf2.0-0 \
    libglib2.0-0 \
    libgtk-3-0 \
    libnspr4 \
    libnss3 \
    libpango-1.0-0 \
    libpangocairo-1.0-0 \
    libstdc++6 \
    libx11-6 \
    libx11-xcb1 \
    libxcb1 \
    libxcomposite1 \
    libxcursor1 \
    libxdamage1 \
    libxext6 \
    libxfixes3 \
    libxi6 \
    libxkbcommon0 \
    libxrandr2 \
    libxrender1 \
    libxss1 \
    libxtst6 \
    xdg-utils \
    # Fonts
    fonts-liberation \
    fonts-ipafont-gothic \
    fonts-wqy-zenhei \
    fonts-thai-tlwg \
    fonts-kacst \
    fonts-freefont-ttf \
    # DBus (Chrome's tabCapture API needs a session bus for media IPC)
    dbus \
    dbus-x11 \
    # Utilities
    procps \
    # VAAPI hardware acceleration (video decode/encode via /dev/dri)
    vainfo \
    libva2 \
    libva-drm2 \
    intel-media-va-driver-non-free \
    mesa-va-drivers \
    # EGL / OpenGL
    libegl1-mesa \
    libgl1-mesa-dri \
    libgl1-mesa-glx \
    && rm -rf /var/lib/apt/lists/*

# Install Google Chrome.
RUN wget -q -O /tmp/google-chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb \
    && apt-get update \
    && apt-get install -y /tmp/google-chrome.deb \
    && rm /tmp/google-chrome.deb \
    && rm -rf /var/lib/apt/lists/*

# Install PrismCast.
RUN npm install -g prismcast

# Non-root user — sway/cage refuse to run as root.
RUN getent group input >/dev/null || groupadd -r input \
    && groupadd -r prismcast \
    && useradd -r -g prismcast -G video,input -m -s /bin/bash prismcast

# Ensure Widevine CDM is accessible by non-root user (needed for DRM content).
# The CDM .so needs both read and execute; manifest.json needs read.
RUN chmod -R a+rX /opt/google/chrome/WidevineCdm 2>/dev/null || true

# Chrome wrapper with VAAPI flags for GPU-accelerated rendering.
COPY chrome-no-sandbox.sh /usr/local/bin/chrome-no-sandbox
RUN chmod +x /usr/local/bin/chrome-no-sandbox

# Entrypoint: starts sway (Wayland), wayvnc, noVNC, then PrismCast.
COPY docker-entrypoint.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# DBus system bus prerequisites (must happen as root before USER switch).
RUN dbus-uuidgen > /etc/machine-id 2>/dev/null || true \
    && mkdir -p /run/dbus

# Data directories owned by prismcast user.
RUN mkdir -p /home/prismcast/.prismcast /home/prismcast/.vnc \
    && chown -R prismcast:prismcast /home/prismcast

ENV CHROME_BIN=/usr/local/bin/chrome-no-sandbox
ENV PRISMCAST_CONTAINER=1
ENV PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true
ENV XDG_RUNTIME_DIR=/tmp/runtime-prismcast
ENV HOME=/home/prismcast

USER prismcast

# 5589 = PrismCast web UI / HLS / MPEG-TS
# 5900 = VNC
# 6080 = noVNC
# 5004 = HDHomeRun emulation
EXPOSE 5589 5900 6080 5004

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s \
    CMD wget -q --spider http://localhost:5589/health || exit 1

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
