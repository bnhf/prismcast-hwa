#!/bin/bash
# docker-entrypoint.sh — PrismCast HWA container.
# Starts Xvfb, x11vnc, noVNC, then PrismCast.

set -e

# ---------------------------------------------------------------------------
# Display / VNC defaults
# ---------------------------------------------------------------------------
DISPLAY_NUM=${DISPLAY_NUM:-99}
SCREEN_WIDTH=${SCREEN_WIDTH:-1920}
SCREEN_HEIGHT=${SCREEN_HEIGHT:-1080}
SCREEN_DEPTH=${SCREEN_DEPTH:-24}
VNC_PORT=${VNC_PORT:-5900}
NOVNC_PORT=${NOVNC_PORT:-6080}

export DISPLAY=:${DISPLAY_NUM}

# ---------------------------------------------------------------------------
# VAAPI / GPU environment
# ---------------------------------------------------------------------------
export DRINODE="${DRINODE:-${DRI_NODE:-/dev/dri/renderD128}}"
export DRI_NODE="${DRINODE}"

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/runtime-root}"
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
DATA_DIR="${PRISMCAST_DATA_DIR:-/root/.prismcast}"
LOGFILE="${PRISMCAST_LOG_FILE:-${DATA_DIR}/prismcast.log}"

echo "Starting PrismCast HWA..."
echo "  Node: $(node --version)"
echo "  Display: ${DISPLAY} (${SCREEN_WIDTH}x${SCREEN_HEIGHT})"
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
if command -v dbus-uuidgen &>/dev/null; then
  dbus-uuidgen > /etc/machine-id 2>/dev/null || true
  mkdir -p /run/dbus
  dbus-daemon --system --fork 2>/dev/null || true
  eval "$(dbus-launch --sh-syntax)" 2>/dev/null || true
  export DBUS_SESSION_BUS_ADDRESS
fi

# ---------------------------------------------------------------------------
# Reset Chrome GPU crash state from previous runs
# ---------------------------------------------------------------------------
CHROME_DATA="${PRISMCAST_CHROME_DATA_DIR:-/root/.prismcast/chromedata}"
CHROME_STATE="${CHROME_DATA}/Local State"
if [ -f "$CHROME_STATE" ]; then
  if grep -q '"gpu_mode_disabled"\|"hardware_acceleration_mode"\|"gpu_compositing_disabled"' "$CHROME_STATE" 2>/dev/null; then
    rm -f "$CHROME_STATE"
  fi
fi
rm -rf "${CHROME_DATA}/GPUCache" "${CHROME_DATA}/ShaderCache" \
       "${CHROME_DATA}/GrShaderCache" "${CHROME_DATA}/Default/GPUCache" 2>/dev/null || true

# ---------------------------------------------------------------------------
# Start Xvfb
# ---------------------------------------------------------------------------
rm -f /tmp/.X${DISPLAY_NUM}-lock /tmp/.X11-unix/X${DISPLAY_NUM}

Xvfb ${DISPLAY} -screen 0 ${SCREEN_WIDTH}x${SCREEN_HEIGHT}x${SCREEN_DEPTH} \
  -ac -nolisten tcp &
XVFB_PID=$!
sleep 1

if ! kill -0 $XVFB_PID 2>/dev/null; then
  echo "ERROR: Xvfb failed to start."
  exit 1
fi

# ---------------------------------------------------------------------------
# Start x11vnc + noVNC
# ---------------------------------------------------------------------------
if [ -n "$NOVNC_PASSWORD" ] && [ ! -f /root/.vnc/passwd ]; then
  x11vnc -storepasswd "$NOVNC_PASSWORD" /root/.vnc/passwd
fi

if [ -f /root/.vnc/passwd ]; then
  x11vnc -display ${DISPLAY} -forever -shared -rfbauth /root/.vnc/passwd -rfbport ${VNC_PORT} -quiet &
else
  x11vnc -display ${DISPLAY} -forever -shared -nopw -rfbport ${VNC_PORT} -quiet &
fi
sleep 1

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
