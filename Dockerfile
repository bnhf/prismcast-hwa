# syntax=docker/dockerfile:1
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

# Node.js 22.x from nodesource.
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates gnupg \
    && curl -fsSL https://deb.nodesource.com/setup_22.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

RUN apt-get update && apt-get install -y --no-install-recommends \
    wget \
    # Xvfb virtual framebuffer
    xvfb \
    x11vnc \
    x11-xkb-utils \
    x11-xserver-utils \
    xfonts-100dpi \
    xfonts-75dpi \
    xfonts-scalable \
    xauth \
    # noVNC (web-based VNC client for provider authentication)
    novnc \
    # Chrome dependency libraries
    libasound2t64 \
    libatk1.0-0t64 \
    libatk-bridge2.0-0t64 \
    libcairo2 \
    libcups2t64 \
    libdbus-1-3 \
    libdrm2 \
    libexpat1 \
    libfontconfig1 \
    libgbm1 \
    libgdk-pixbuf-2.0-0 \
    libglib2.0-0t64 \
    libgtk-3-0t64 \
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
    libva-x11-2 \
    intel-media-va-driver-non-free \
    mesa-va-drivers \
    # Vulkan (Chrome ANGLE backend for GPU access)
    mesa-vulkan-drivers \
    libvulkan1 \
    # EGL / OpenGL
    libegl1 \
    libgl1-mesa-dri \
    libglx-mesa0 \
    && rm -rf /var/lib/apt/lists/*

# Install Google Chrome.
RUN wget -q -O /tmp/google-chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb \
    && apt-get update \
    && apt-get install -y /tmp/google-chrome.deb \
    && rm /tmp/google-chrome.deb \
    && rm -rf /var/lib/apt/lists/*

# Install PrismCast.
RUN npm install -g prismcast

# Patch PrismCast to use user-configured frame rate instead of hardcoded 60.
RUN SETUP="$(npm root -g)/prismcast/dist/streaming/setup.js" \
    && test -f "$SETUP" \
    && sed -i 's|maxFrameRate: 60|maxFrameRate: CONFIG.streaming.frameRate|g' "$SETUP"

# Chrome wrapper with VAAPI flags for GPU-accelerated rendering.
COPY chrome-no-sandbox.sh /usr/local/bin/chrome-no-sandbox
RUN chmod +x /usr/local/bin/chrome-no-sandbox

# Entrypoint: starts Xvfb, x11vnc, noVNC, then PrismCast.
COPY docker-entrypoint.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# VNC password directory.
RUN mkdir -p /root/.vnc

ENV DISPLAY=:99
ENV CHROME_BIN=/usr/local/bin/chrome-no-sandbox
ENV PRISMCAST_CONTAINER=1
ENV PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true
ENV XDG_RUNTIME_DIR=/tmp/runtime-root

# 5589 = PrismCast web UI / HLS / MPEG-TS
# 5900 = VNC
# 6080 = noVNC
# 5004 = HDHomeRun emulation
EXPOSE 5589 5900 6080 5004

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s \
    CMD wget -q --spider http://localhost:5589/health || exit 1

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
