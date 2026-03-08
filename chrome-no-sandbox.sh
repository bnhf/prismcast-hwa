#!/bin/bash
# Chrome wrapper with VAAPI hardware acceleration.
# Uses ANGLE/Vulkan for GPU context and VAAPI for video encode/decode.

BIN=/usr/bin/google-chrome-stable

# VAAPI environment. Auto-detection fails in containers — force iHD for Intel.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/runtime-root}"
mkdir -p "$XDG_RUNTIME_DIR" 2>/dev/null
export LIBVA_DRIVER_NAME="${LIBVA_DRIVER_NAME:-iHD}"
export DRINODE="${DRINODE:-/dev/dri/renderD128}"

# Clean up stale singleton locks from previous runs.
if pgrep chrome > /dev/null; then
  rm -f "$HOME/.config/google-chrome/Singleton"*
fi

# Chrome feature flags for hardware-accelerated video.
ENABLE_FEATURES="VaapiVideoDecoder"
ENABLE_FEATURES="${ENABLE_FEATURES},VaapiVideoEncoder"
ENABLE_FEATURES="${ENABLE_FEATURES},AcceleratedVideoEncoder"
ENABLE_FEATURES="${ENABLE_FEATURES},VaapiVideoDecodeLinuxGL"
ENABLE_FEATURES="${ENABLE_FEATURES},AcceleratedVideoDecodeLinuxGL"
ENABLE_FEATURES="${ENABLE_FEATURES},VaapiIgnoreDriverChecks"
ENABLE_FEATURES="${ENABLE_FEATURES},Vulkan"
ENABLE_FEATURES="${ENABLE_FEATURES},DefaultANGLEVulkan"
ENABLE_FEATURES="${ENABLE_FEATURES},VulkanFromANGLE"
ENABLE_FEATURES="${ENABLE_FEATURES},CanvasOopRasterization"
ENABLE_FEATURES="${ENABLE_FEATURES},UseSkiaRenderer"

DISABLE_FEATURES="UseChromeOSDirectVideoDecoder"
DISABLE_FEATURES="${DISABLE_FEATURES},CalculateNativeWinOcclusion"
DISABLE_FEATURES="${DISABLE_FEATURES},IntensiveWakeUpThrottling"

exec ${BIN} \
  --no-first-run \
  --no-sandbox \
  --disable-setuid-sandbox \
  --disable-gpu-sandbox \
  --password-store=basic \
  --simulate-outdated-no-au='Tue, 31 Dec 2099 23:59:59 GMT' \
  --test-type \
  --ignore-gpu-blocklist \
  --disable-gpu-driver-bug-workarounds \
  --enable-gpu-rasterization \
  --enable-zero-copy \
  --use-gl=angle \
  --use-angle=vulkan \
  --enable-accelerated-video-decode \
  --enable-accelerated-video-encode \
  --disable-gpu-vsync \
  --disable-frame-rate-limit \
  --disable-gpu-process-crash-limit \
  --disable-background-timer-throttling \
  --disable-backgrounding-occluded-windows \
  --disable-renderer-backgrounding \
  --disable-hang-monitor \
  --autoplay-policy=no-user-gesture-required \
  --enable-features="${ENABLE_FEATURES}" \
  --disable-features="${DISABLE_FEATURES}" \
  "$@"
