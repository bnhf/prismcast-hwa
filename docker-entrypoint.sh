#!/bin/bash
# docker-entrypoint.sh — PrismCast HWA container.
# Starts sway (Wayland compositor), wayvnc (passwordless VNC), noVNC, then PrismCast.

set -e

# ---------------------------------------------------------------------------
# Display / VNC defaults
# ---------------------------------------------------------------------------
SCREEN_WIDTH=${SCREEN_WIDTH:-1920}
SCREEN_HEIGHT=${SCREEN_HEIGHT:-1080}
REFRESH_RATE=${REFRESH_RATE:-60}
VNC_PORT=${VNC_PORT:-5900}
NOVNC_PORT=${NOVNC_PORT:-6080}

# Give the puppeteer-stream extension more time to initialize in containers.
export BROWSER_INIT_TIMEOUT="${BROWSER_INIT_TIMEOUT:-5000}"

# ---------------------------------------------------------------------------
# VAAPI / GPU environment
# ---------------------------------------------------------------------------
export DRINODE="${DRINODE:-${DRI_NODE:-/dev/dri/renderD128}}"
export DRI_NODE="${DRINODE}"

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/runtime-prismcast}"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 0700 "$XDG_RUNTIME_DIR"

# Auto-detect VAAPI driver. libva auto-detect fails in containers, so we
# probe each installed driver against the render node until one works.
if [ -z "${LIBVA_DRIVER_NAME}" ] && [ -e "${DRINODE}" ]; then
  for _drv in iHD radeonsi i965 r600 nouveau virtio_gpu; do
    if find /usr/lib -name "${_drv}_drv_video.so" 2>/dev/null | grep -q .; then
      if command -v vainfo &>/dev/null; then
        if LIBVA_DRIVER_NAME=${_drv} vainfo --display drm --device "${DRINODE}" &>/dev/null; then
          export LIBVA_DRIVER_NAME=${_drv}
          echo "  VAAPI: detected ${_drv} driver"
          break
        fi
      else
        export LIBVA_DRIVER_NAME=${_drv}
        echo "  VAAPI: forcing ${_drv} driver (no vainfo to verify)"
        break
      fi
    fi
  done
  unset _drv
fi
if [ -z "${LIBVA_DRIVER_NAME}" ]; then
  unset LIBVA_DRIVER_NAME
fi

# ---------------------------------------------------------------------------
# PrismCast directories
# ---------------------------------------------------------------------------
DATA_DIR="${PRISMCAST_DATA_DIR:-${HOME}/.prismcast}"
LOGFILE="${PRISMCAST_LOG_FILE:-${DATA_DIR}/prismcast.log}"

echo "Starting PrismCast HWA (sway + wayvnc)..."
echo "  Node: $(node --version)"
echo "  Screen: ${SCREEN_WIDTH}x${SCREEN_HEIGHT}"
echo "  PrismCast Port: ${PORT:-5589}"
echo "  noVNC Port: ${NOVNC_PORT}"
echo "  GPU: ${DRINODE} (driver: ${LIBVA_DRIVER_NAME:-none})"
# Quick VAAPI check.
if [ -e "${DRINODE}" ] && command -v vainfo &>/dev/null; then
  if vainfo --display drm --device "${DRINODE}" &>/dev/null; then
    echo "  VAAPI: working"
  else
    echo "  VAAPI: FAILED (Chrome will use software encode)"
  fi
else
  echo "  VAAPI: unavailable (no GPU passed through)"
fi
echo ""

# ---------------------------------------------------------------------------
# Graceful shutdown
# ---------------------------------------------------------------------------
cleanup() {
  echo "Shutting down..."
  [ -n "$PRISMCAST_PID" ] && kill -TERM $PRISMCAST_PID 2>/dev/null || true
  kill $(jobs -p) 2>/dev/null || true
  wait 2>/dev/null || true
  exit 0
}
trap cleanup SIGTERM SIGINT

# ---------------------------------------------------------------------------
# DBus session bus (Chrome tabCapture needs it for media IPC)
# ---------------------------------------------------------------------------
if command -v dbus-launch &>/dev/null; then
  eval "$(dbus-launch --sh-syntax)" 2>/dev/null || true
  export DBUS_SESSION_BUS_ADDRESS
fi

# ---------------------------------------------------------------------------
# Reset Chrome GPU crash state from previous runs
# ---------------------------------------------------------------------------
CHROME_DATA="${PRISMCAST_CHROME_DATA_DIR:-${HOME}/.prismcast/chromedata}"
CHROME_STATE="${CHROME_DATA}/Local State"
if [ -f "$CHROME_STATE" ]; then
  if grep -q '"gpu_mode_disabled"\|"hardware_acceleration_mode"\|"gpu_compositing_disabled"' "$CHROME_STATE" 2>/dev/null; then
    rm -f "$CHROME_STATE"
  fi
fi
rm -rf "${CHROME_DATA}/GPUCache" "${CHROME_DATA}/ShaderCache" \
       "${CHROME_DATA}/GrShaderCache" "${CHROME_DATA}/Default/GPUCache" 2>/dev/null || true

# ---------------------------------------------------------------------------
# Start sway (Wayland compositor, headless)
# ---------------------------------------------------------------------------
SWAY_CONFIG="${HOME}/.config/sway/config"
mkdir -p "$(dirname "$SWAY_CONFIG")"
cat > "$SWAY_CONFIG" << SWAYCFG
# Headless output at configured resolution.
output HEADLESS-1 resolution ${SCREEN_WIDTH}x${SCREEN_HEIGHT}@${REFRESH_RATE}Hz

# No title bars, no borders.
default_border none
default_floating_border none
titlebar_border_thickness 0
titlebar_padding 0

# No idle/lock.
exec swayidle -w
SWAYCFG

export WLR_BACKENDS=headless
export WLR_LIBINPUT_NO_DEVICES=1

echo "Starting sway compositor (${SCREEN_WIDTH}x${SCREEN_HEIGHT}@${REFRESH_RATE}Hz)..."
sway &
SWAY_PID=$!
sleep 2

if ! kill -0 $SWAY_PID 2>/dev/null; then
  echo "ERROR: sway compositor failed to start."
  exit 1
fi

# Find the Wayland socket that sway created.
WAYLAND_SOCKET=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -name "wayland-*" ! -name "*.lock" -printf '%f\n' 2>/dev/null | head -1)
if [ -z "$WAYLAND_SOCKET" ]; then
  echo "ERROR: No Wayland socket found in $XDG_RUNTIME_DIR"
  ls -la "$XDG_RUNTIME_DIR/" 2>&1
  exit 1
fi
export WAYLAND_DISPLAY="$WAYLAND_SOCKET"
echo "  Wayland display: ${WAYLAND_DISPLAY}"

# ---------------------------------------------------------------------------
# Start wayvnc (passwordless VNC server for sway)
# ---------------------------------------------------------------------------
echo "Starting wayvnc on port ${VNC_PORT} (no auth)..."
wayvnc --output=HEADLESS-1 --render-cursor 0.0.0.0 ${VNC_PORT} &
sleep 1

# ---------------------------------------------------------------------------
# Start noVNC (WebSocket proxy → wayvnc)
# ---------------------------------------------------------------------------
/usr/share/novnc/utils/novnc_proxy --vnc localhost:${VNC_PORT} --listen ${NOVNC_PORT} &
sleep 1

echo "noVNC: http://localhost:${NOVNC_PORT}/vnc.html"
echo ""

# ---------------------------------------------------------------------------
# Start PrismCast
# ---------------------------------------------------------------------------
mkdir -p "$DATA_DIR"
[ -n "$PRISMCAST_CHROME_DATA_DIR" ] && mkdir -p "$PRISMCAST_CHROME_DATA_DIR"

prismcast "$@" &
PRISMCAST_PID=$!

# Tail the log file when it appears.
for i in $(seq 1 20); do
  [ -f "$LOGFILE" ] && break
  sleep 0.5
done
[ -f "$LOGFILE" ] && tail -n 0 -f "$LOGFILE" &

set +e
wait $PRISMCAST_PID
EXIT_CODE=$?

echo ""
echo "PrismCast exited with code: ${EXIT_CODE}"
[ -f "$LOGFILE" ] && tail -20 "$LOGFILE"

exit $EXIT_CODE
