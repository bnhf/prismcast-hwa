#!/bin/bash
BIN=/usr/bin/google-chrome-stable

# PrismCast extension path (puppeteer-stream bundles it at <pkg>/extension/).
EXT_DIR=/usr/lib/node_modules/prismcast/extension

# Cleanup stale singleton locks from previous runs.
if pgrep chrome > /dev/null; then
  rm -f "$HOME/.config/google-chrome/Singleton"*
fi

# Merge HttpsFirstBalancedModeAutoEnable into puppeteer's --disable-features.
ARGS=()
for arg in "$@"; do
  if [[ "$arg" == --disable-features=* ]]; then
    arg="${arg},HttpsFirstBalancedModeAutoEnable"
  fi
  ARGS+=("$arg")
done

exec ${BIN} \
  --no-first-run \
  --no-sandbox \
  --password-store=basic \
  --simulate-outdated-no-au='Tue, 31 Dec 2099 23:59:59 GMT' \
  --start-maximized \
  --test-type \
  --user-data-dir \
  --ozone-platform=wayland \
  --enable-unsafe-extension-debugging \
  --load-extension=${EXT_DIR} \
  --disable-extensions-except=${EXT_DIR} \
  "${ARGS[@]}"
