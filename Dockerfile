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

# Install Google Chrome.
RUN apt-get update \
    && apt-get install -y --no-install-recommends wget gnupg \
    && wget -q -O /tmp/google-chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb \
    && apt-get install -y /tmp/google-chrome.deb \
    && rm /tmp/google-chrome.deb \
    && rm -rf /var/lib/apt/lists/*

# Wayland compositor (sway), VNC (wayvnc), VAAPI, fonts, utilities.
RUN apt-get update && apt-get install -y --no-install-recommends \
    sway \
    wayvnc \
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

# Fix puppeteer-core bug: Promise.all([arr.map(...)]) wraps the map result
# in an extra array so the install-extension promises are never awaited.
# The extension isn't loaded when puppeteer-stream navigates to it.
# Fix: Promise.all([arr.map(...)]) → Promise.all(arr.map(...))
RUN node << 'PATCH'
const fs = require('fs');
const p = require.resolve('puppeteer-core/lib/esm/puppeteer/node/BrowserLauncher.js');
let c = fs.readFileSync(p, 'utf8');
const buggy  = /await Promise\.all\(\[\s*\n(\s*)enableExtensions\.map\(path => \{\s*\n\s*return browser\.installExtension\(path\);\s*\n\s*\}\),\s*\n\s*\]\);/;
const m = c.match(buggy);
if (m) {
  const indent = m[1];
  const fixed = `await Promise.all(\n${indent}enableExtensions.map(path => {\n${indent}    return browser.installExtension(path);\n${indent}})\n${indent.slice(4)});`;
  c = c.replace(buggy, fixed);
  fs.writeFileSync(p, c);
  console.log('Patched BrowserLauncher.js: fixed Promise.all extension install bug');
} else {
  console.error('WARNING: Pattern not found — may already be fixed');
}
PATCH

# Non-root user.
RUN getent group input >/dev/null || groupadd -r input \
    && groupadd -r prismcast \
    && useradd -r -g prismcast -G video,input -m -s /bin/bash prismcast

# Chromium wrapper for container use.
COPY chrome-no-sandbox.sh /usr/local/bin/chrome-no-sandbox
RUN chmod +x /usr/local/bin/chrome-no-sandbox

# Entrypoint: starts sway, wayvnc, noVNC, then PrismCast.
COPY docker-entrypoint.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# DBus system bus prerequisites (must happen as root before USER switch).
RUN dbus-uuidgen > /etc/machine-id 2>/dev/null || true \
    && mkdir -p /run/dbus

# Data directories owned by prismcast user.
RUN mkdir -p /home/prismcast/.prismcast \
    && chown -R prismcast:prismcast /home/prismcast

ENV CHROME_BIN=/usr/local/bin/chrome-no-sandbox
ENV PRISMCAST_CONTAINER=1
ENV PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true
ENV XDG_RUNTIME_DIR=/tmp/runtime-prismcast
ENV HOME=/home/prismcast
ENV WLR_BACKENDS=headless
ENV WLR_LIBINPUT_NO_DEVICES=1

USER prismcast

EXPOSE 5589 5900 6080 5004

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s \
    CMD wget -q --spider http://localhost:5589/health || exit 1

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
