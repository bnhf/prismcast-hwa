#!/bin/bash
# Chrome wrapper with VAAPI hardware acceleration flags.
# Runs without sandbox for rootless container operation.

BIN=/usr/bin/google-chrome-stable

# Clean up stale singleton locks from previous runs.
if pgrep chrome > /dev/null; then
  rm -f "$HOME/.config/google-chrome/Singleton"*
fi

# DRI render node for VAAPI.
DRI_RENDER_NODE="${DRINODE:-${DRI_NODE:-/dev/dri/renderD128}}"

# Chrome feature flags for hardware-accelerated video.
ENABLE_FEATURES="VaapiVideoDecoder"
ENABLE_FEATURES="${ENABLE_FEATURES},VaapiVideoEncoder"
ENABLE_FEATURES="${ENABLE_FEATURES},VaapiVideoDecodeLinuxGL"
ENABLE_FEATURES="${ENABLE_FEATURES},VaapiIgnoreDriverChecks"
ENABLE_FEATURES="${ENABLE_FEATURES},Vulkan"
ENABLE_FEATURES="${ENABLE_FEATURES},DefaultANGLEVulkan"
ENABLE_FEATURES="${ENABLE_FEATURES},VulkanFromANGLE"
ENABLE_FEATURES="${ENABLE_FEATURES},CanvasOopRasterization"
ENABLE_FEATURES="${ENABLE_FEATURES},UseSkiaRenderer"

DISABLE_FEATURES="UseChromeOSDirectVideoDecoder"

exec ${BIN} \
  --no-first-run \
  --no-sandbox \
  --disable-setuid-sandbox \
  --password-store=basic \
  --simulate-outdated-no-au='Tue, 31 Dec 2099 23:59:59 GMT' \
  --start-maximized \
  --test-type \
  --user-data-dir \
  --ignore-gpu-blocklist \
  --enable-gpu-rasterization \
  --enable-zero-copy \
  --use-gl=egl \
  --enable-accelerated-video-decode \
  --disable-gpu-vsync \
  --disable-frame-rate-limit \
  --enable-features="${ENABLE_FEATURES}" \
  --disable-features="${DISABLE_FEATURES}" \
  "$@"
