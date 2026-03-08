# syntax=docker/dockerfile:1
FROM node:22-slim

ENV DEBIAN_FRONTEND=noninteractive

# Enable non-free for Intel media driver (full codec support for Gen12+).
RUN sed -i 's/Components: main/Components: main non-free non-free-firmware/' /etc/apt/sources.list.d/debian.sources 2>/dev/null || \
    sed -i 's/bookworm main/bookworm main non-free non-free-firmware/' /etc/apt/sources.list 2>/dev/null || true

# Install system dependencies: X11, VNC, noVNC, Chrome prereqs, VAAPI, Vulkan.
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl \
    wget \
    gnupg \
    ca-certificates \
    # X11 / virtual display (Xorg + dummy driver for DRI3/GPU access)
    xserver-xorg-core \
    xserver-xorg-video-dummy \
    xvfb \
    x11vnc \
    x11-xkb-utils \
    x11-xserver-utils \
    xfonts-100dpi \
    xfonts-75dpi \
    xfonts-scalable \
    x11-apps \
    xauth \
    # noVNC (web-based VNC client)
    novnc \
    # Chrome dependency libraries
    gconf-service \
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
    libgconf-2-4 \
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
    lsb-release \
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
    # Vulkan (ANGLE uses Vulkan to access /dev/dri without X11 EGL)
    mesa-vulkan-drivers \
    libvulkan1 \
    vulkan-tools \
    # EGL / OpenGL
    libegl1-mesa \
    libgl1-mesa-dri \
    libgl1-mesa-glx \
    mesa-utils \
    # FFmpeg with VAAPI support for hardware H264 encoding
    ffmpeg \
    && rm -rf /var/lib/apt/lists/*

# Install Google Chrome.
RUN wget -q -O /tmp/google-chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb \
    && apt-get update \
    && apt-get install -y /tmp/google-chrome.deb \
    && rm /tmp/google-chrome.deb \
    && rm -rf /var/lib/apt/lists/*

# Install PrismCast.
RUN npm install -g prismcast

# Patch PrismCast's MediaRecorder to use VP8 instead of H.264.
# VP8 is a much lighter software encode for Chrome. The real H.264
# encoding is offloaded to FFmpeg with VAAPI hardware acceleration.
RUN find /usr/local/lib/node_modules/prismcast -name "setup.js" -exec \
    sed -i 's|video/webm;codecs=h264,opus|video/webm;codecs=vp8,opus|g' {} \;

# FFmpeg VAAPI wrapper — intercepts PrismCast's FFmpeg calls and replaces
# the video passthrough (-c:v copy) with hardware H.264 encoding via VAAPI.
# Placed at ~/channels-dvr/latest/ffmpeg which PrismCast checks first.
COPY ffmpeg-vaapi-wrapper.sh /root/channels-dvr/latest/ffmpeg
RUN chmod +x /root/channels-dvr/latest/ffmpeg

# Chrome wrapper with VAAPI flags for GPU-accelerated rendering.
COPY chrome-no-sandbox.sh /usr/local/bin/chrome-no-sandbox
RUN chmod +x /usr/local/bin/chrome-no-sandbox

# Entrypoint: starts Xorg, x11vnc, noVNC, then PrismCast.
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
