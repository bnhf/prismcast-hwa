# syntax=docker/dockerfile:1
FROM ubuntu:25.04

ENV DEBIAN_FRONTEND=noninteractive

# Replace minimal Docker sources with full Ubuntu repos (main + universe + restricted).
RUN cat > /etc/apt/sources.list.d/ubuntu.sources <<'EOF'
Types: deb
URIs: http://archive.ubuntu.com/ubuntu/
Suites: plucky plucky-updates plucky-backports
Components: main restricted universe
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: http://security.ubuntu.com/ubuntu/
Suites: plucky-security
Components: main restricted universe
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF

# Install Node.js 22.
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates \
    && curl -fsSL https://deb.nodesource.com/setup_22.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

# Install Google Chrome (let apt resolve its dependencies).
RUN apt-get update \
    && apt-get install -y --no-install-recommends wget gnupg \
    && wget -q -O /tmp/google-chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb \
    && apt-get install -y /tmp/google-chrome.deb \
    && rm /tmp/google-chrome.deb \
    && rm -rf /var/lib/apt/lists/*

# Wayland compositor, VNC, VAAPI, fonts, utilities.
RUN apt-get update && apt-get install -y --no-install-recommends \
    weston \
    novnc \
    fonts-liberation \
    fonts-ipafont-gothic \
    fonts-wqy-zenhei \
    fonts-thai-tlwg \
    fonts-kacst \
    fonts-freefont-ttf \
    dbus \
    dbus-x11 \
    procps \
    xdg-utils \
    vainfo \
    libva2 \
    libva-drm2 \
    intel-media-va-driver \
    mesa-va-drivers \
    libegl-mesa0 \
    libgl1-mesa-dri \
    && rm -rf /var/lib/apt/lists/*

# Install PrismCast.
RUN npm i -g npm && npm i -g prismcast


# Non-root user — weston refuses to run as root.
RUN getent group input >/dev/null || groupadd -r input \
    && groupadd -r prismcast \
    && useradd -r -g prismcast -G video,input -m -s /bin/bash prismcast

# Ensure Widevine CDM is accessible by non-root user (needed for DRM content).
RUN chmod -R a+rX /opt/google/chrome/WidevineCdm 2>/dev/null || true

# Chrome wrapper with VAAPI flags for GPU-accelerated rendering.
COPY chrome-no-sandbox.sh /usr/local/bin/chrome-no-sandbox
RUN chmod +x /usr/local/bin/chrome-no-sandbox

# Custom noVNC page that auto-connects with credentials (bypasses password dialog).
COPY vnc.html /usr/share/novnc/vnc.html

# Headless VNC client to keep weston display active.
COPY vnc-keepalive.py /usr/local/bin/vnc-keepalive
RUN chmod +x /usr/local/bin/vnc-keepalive

# Entrypoint: starts weston (Wayland + VNC), noVNC, then PrismCast.
COPY docker-entrypoint.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# DBus system bus prerequisites (must happen as root before USER switch).
RUN dbus-uuidgen > /etc/machine-id 2>/dev/null || true \
    && mkdir -p /run/dbus

# Permissive PAM config so weston VNC allows passwordless connections.
RUN printf 'auth    sufficient   pam_permit.so\naccount sufficient   pam_permit.so\n' \
    > /etc/pam.d/weston-remote-access

# Data directories owned by prismcast user.
RUN mkdir -p /home/prismcast/.prismcast /home/prismcast/.vnc \
    && chown -R prismcast:prismcast /home/prismcast

ENV CHROME_BIN=/usr/local/bin/chrome-no-sandbox
ENV PRISMCAST_CONTAINER=1
ENV PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true
ENV XDG_RUNTIME_DIR=/tmp/runtime-prismcast
ENV HOME=/home/prismcast

USER prismcast

EXPOSE 5589 5900 6080 5004

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s \
    CMD wget -q --spider http://localhost:5589/health || exit 1

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
