#!/bin/bash
# Chrome wrapper with VAAPI hardware acceleration.
# Uses ANGLE/Vulkan for GPU context and VAAPI for video encode/decode.

BIN=/usr/bin/google-chrome-stable

# VAAPI environment. Set XDG_RUNTIME_DIR first — libva needs it.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/runtime-root}"
mkdir -p "$XDG_RUNTIME_DIR" 2>/dev/null
export DRINODE="${DRINODE:-/dev/dri/renderD128}"

# Auto-detect VAAPI driver if not already set. Probe each installed driver
# against the render node. Priority: Intel iHD > AMD radeonsi > older chips.
if [ -z "${LIBVA_DRIVER_NAME}" ] && [ -e "${DRINODE}" ]; then
  for _drv in iHD radeonsi i965 r600 nouveau virtio_gpu; do
    if find /usr/lib -name "${_drv}_drv_video.so" 2>/dev/null | grep -q .; then
      if LIBVA_DRIVER_NAME=${_drv} vainfo --display drm --device "${DRINODE}" &>/dev/null; then
        export LIBVA_DRIVER_NAME=${_drv}
        break
      fi
    fi
  done
  unset _drv
fi

# Clean up stale singleton locks from previous runs.
if pgrep chrome > /dev/null; then
  rm -f "$HOME/.config/google-chrome/Singleton"*
fi

# Chrome feature flags for hardware-accelerated video.
# Both Vaapi* (legacy) and Accelerated* (Chrome 131+) flags are set for
# broad version compatibility.
ENABLE_FEATURES="VaapiVideoDecoder"
ENABLE_FEATURES="${ENABLE_FEATURES},VaapiVideoEncoder"
ENABLE_FEATURES="${ENABLE_FEATURES},AcceleratedVideoEncoder"
ENABLE_FEATURES="${ENABLE_FEATURES},VaapiVideoDecodeLinuxGL"
ENABLE_FEATURES="${ENABLE_FEATURES},AcceleratedVideoDecodeLinuxGL"
ENABLE_FEATURES="${ENABLE_FEATURES},AcceleratedVideoDecodeLinuxZeroCopyGL"
ENABLE_FEATURES="${ENABLE_FEATURES},VaapiIgnoreDriverChecks"
ENABLE_FEATURES="${ENABLE_FEATURES},UseMultiPlaneFormatForHardwareVideo"
ENABLE_FEATURES="${ENABLE_FEATURES},Vulkan"
ENABLE_FEATURES="${ENABLE_FEATURES},DefaultANGLEVulkan"
ENABLE_FEATURES="${ENABLE_FEATURES},VulkanFromANGLE"
ENABLE_FEATURES="${ENABLE_FEATURES},CanvasOopRasterization"

DISABLE_FEATURES="UseChromeOSDirectVideoDecoder"
DISABLE_FEATURES="${DISABLE_FEATURES},UseOutOfProcessVideoDecoding"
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
