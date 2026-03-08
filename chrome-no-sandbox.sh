#!/bin/bash
# Chrome wrapper with VAAPI hardware acceleration.
# Uses ANGLE/Vulkan for GPU context and VAAPI for video encode/decode.

BIN=/usr/bin/google-chrome-stable

# Clean up stale singleton locks from previous runs.
if pgrep chrome > /dev/null; then
  rm -f "$HOME/.config/google-chrome/Singleton"*
fi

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

CHROME_LOG="/tmp/chrome-debug.log"
echo "[chrome-wrapper] Launching Chrome at $(date -Iseconds)" >> "$CHROME_LOG"
exec ${BIN} \
  --enable-logging=stderr \
  --v=1 \
  --no-first-run \
  --no-sandbox \
  --disable-setuid-sandbox \
  --disable-gpu-sandbox \
  --password-store=basic \
  --simulate-outdated-no-au='Tue, 31 Dec 2099 23:59:59 GMT' \
  --test-type \
  --ignore-gpu-blocklist \
  --enable-gpu-rasterization \
  --enable-zero-copy \
  --use-gl=angle \
  --use-angle=vulkan \
  --enable-accelerated-video-decode \
  --disable-gpu-vsync \
  --disable-frame-rate-limit \
  --disable-gpu-process-crash-limit \
  --enable-features="${ENABLE_FEATURES}" \
  --disable-features="${DISABLE_FEATURES}" \
  "$@" 2>> "$CHROME_LOG"
