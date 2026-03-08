#!/bin/bash
BIN=/usr/bin/google-chrome
# Cleanup
if pgrep chrome > /dev/null;then
  rm -f $HOME/.config/google-chrome/Singleton*
fi

# Append our disable-features to any --disable-features passed by PrismCast/puppeteer,
# since Chrome only honours the last --disable-features flag.
EXTRA_DISABLE="HttpsFirstBalancedModeAutoEnable"
ARGS=()
for arg in "$@"; do
  if [[ "$arg" == --disable-features=* ]]; then
    arg="${arg},${EXTRA_DISABLE}"
    EXTRA_DISABLE=""
  fi
  ARGS+=("$arg")
done
# If no --disable-features was passed, add our own.
if [ -n "$EXTRA_DISABLE" ]; then
  ARGS+=("--disable-features=${EXTRA_DISABLE}")
fi

${BIN} \
  --no-first-run \
  --no-sandbox \
  --password-store=basic \
  --simulate-outdated-no-au='Tue, 31 Dec 2099 23:59:59 GMT' \
  --start-maximized \
  --test-type \
  --user-data-dir \
  --ozone-platform=wayland \
   "${ARGS[@]}" > /dev/null 2>&1
