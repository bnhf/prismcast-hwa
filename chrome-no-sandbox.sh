#!/bin/bash
BIN=/usr/bin/google-chrome-stable
# Cleanup
if pgrep chrome > /dev/null;then
  rm -f $HOME/.config/google-chrome/Singleton*
fi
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
   "$@"
