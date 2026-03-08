#!/bin/bash
# Chrome wrapper — enables VAAPI hardware acceleration when a GPU is available,
# falls back to safe software rendering when it isn't.

BIN=/usr/bin/google-chrome-stable

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/runtime-root}"
mkdir -p "$XDG_RUNTIME_DIR" 2>/dev/null
export DRINODE="${DRINODE:-/dev/dri/renderD128}"

# Auto-detect VAAPI driver if not already set.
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
if [ -z "${LIBVA_DRIVER_NAME}" ]; then
  unset LIBVA_DRIVER_NAME
fi

# Clean up stale singleton locks from previous runs.
if pgrep chrome > /dev/null; then
  rm -f "$HOME/.config/google-chrome/Singleton"*
fi

# ── Build flags based on GPU availability ────────────────────────────────
GPU_ARGS=()
ENABLE_FEATURES=""
DISABLE_FEATURES="CalculateNativeWinOcclusion,IntensiveWakeUpThrottling"

if [ -e "$DRINODE" ] && [ -n "${LIBVA_DRIVER_NAME:-}" ]; then
  # GPU + working VAAPI driver detected.
  ENABLE_FEATURES="VaapiVideoDecoder,VaapiVideoEncoder"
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

  DISABLE_FEATURES="${DISABLE_FEATURES},UseChromeOSDirectVideoDecoder"
  DISABLE_FEATURES="${DISABLE_FEATURES},UseOutOfProcessVideoDecoding"

  GPU_ARGS+=(
    --ignore-gpu-blocklist
    --disable-gpu-driver-bug-workarounds
    --enable-gpu-rasterization
    --enable-zero-copy
    --use-gl=angle
    --use-angle=vulkan
    --enable-accelerated-video-decode
    --enable-accelerated-video-encode
  )
  echo "[chrome-wrapper] GPU mode: VAAPI (${LIBVA_DRIVER_NAME}, ${DRINODE})" >&2
else
  # No GPU or no working driver — software rendering.
  GPU_ARGS+=(
    --disable-gpu
    --disable-software-rasterizer
  )
  echo "[chrome-wrapper] GPU mode: software (no VAAPI)" >&2
fi

exec ${BIN} \
  --no-first-run \
  --no-sandbox \
  --disable-setuid-sandbox \
  --disable-gpu-sandbox \
  --password-store=basic \
  --simulate-outdated-no-au='Tue, 31 Dec 2099 23:59:59 GMT' \
  --test-type \
  --disable-background-timer-throttling \
  --disable-backgrounding-occluded-windows \
  --disable-renderer-backgrounding \
  --disable-hang-monitor \
  --autoplay-policy=no-user-gesture-required \
  "${GPU_ARGS[@]}" \
  ${ENABLE_FEATURES:+--enable-features="${ENABLE_FEATURES}"} \
  --disable-features="${DISABLE_FEATURES}" \
  "$@"
