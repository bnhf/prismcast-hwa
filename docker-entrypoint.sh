#!/bin/bash
# docker-entrypoint.sh — PrismCast HWA with noVNC and VAAPI hardware acceleration.

set -e

# ---------------------------------------------------------------------------
# Display / VNC / noVNC defaults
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

# Vulkan/EGL/Wayland tooling needs XDG_RUNTIME_DIR.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/runtime-root}"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 0700 "$XDG_RUNTIME_DIR"

# Auto-detect VAAPI driver. libva auto-detect fails in containers, so we
# probe each installed driver against the render node until one works.
# Users can override by setting LIBVA_DRIVER_NAME in their environment.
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
        # No vainfo — pick first available driver.
        export LIBVA_DRIVER_NAME=${_drv}
        echo "  VAAPI: forcing ${_drv} driver (no vainfo to verify)"
        break
      fi
    fi
  done
  unset _drv
fi
# If no driver was detected, ensure the variable is completely unset.
# An empty LIBVA_DRIVER_NAME (even from Docker env) overrides libva's
# built-in auto-detection and causes vaInitialize to fail.
if [ -z "${LIBVA_DRIVER_NAME}" ]; then
  unset LIBVA_DRIVER_NAME
fi

# ---------------------------------------------------------------------------
# PrismCast directories
# ---------------------------------------------------------------------------
DATA_DIR="${PRISMCAST_DATA_DIR:-/root/.prismcast}"
LOGFILE="${PRISMCAST_LOG_FILE:-${DATA_DIR}/prismcast.log}"

echo "Starting PrismCast HWA with noVNC support..."
echo "  Node: $(node --version) | npm: $(npm --version)"
echo "  Display: ${DISPLAY}"
echo "  Screen: ${SCREEN_WIDTH}x${SCREEN_HEIGHT}x${SCREEN_DEPTH}"
echo "  VNC Port: ${VNC_PORT}"
echo "  noVNC Port: ${NOVNC_PORT}"
echo "  PrismCast Port: ${PORT:-5589}"
echo "  Data Directory: ${DATA_DIR}"
echo "  Chrome: $(google-chrome-stable --version 2>/dev/null || echo 'not found')"
echo "  CHROME_BIN: ${CHROME_BIN:-not set}"

# ---------------------------------------------------------------------------
# GPU diagnostics
# ---------------------------------------------------------------------------
echo ""
echo "  GPU render node: ${DRINODE}"

# Check /dev/dri device permissions.
echo "  /dev/dri contents:"
ls -la /dev/dri/ 2>&1 | sed 's/^/    /' || echo "    /dev/dri not found!"

# Show which VAAPI driver will be used.
echo "  LIBVA_DRIVER_NAME: ${LIBVA_DRIVER_NAME:-auto}"
echo "  VAAPI driver files:"
find /usr/lib /usr/local/lib -name "*_drv_video.so" 2>/dev/null | sed 's/^/    /' || echo "    (none found)"

if command -v vainfo &>/dev/null; then
  echo "  VA-API support:"
  vainfo --display drm --device "${DRINODE}" 2>&1 | sed 's/^/    /' || true
else
  echo "  vainfo not found"
fi

# Verify FFmpeg VAAPI encoding actually works (not just listed).
if command -v ffmpeg &>/dev/null; then
  FFMPEG_WRAPPER="/root/channels-dvr/latest/ffmpeg"
  if [ -e "${DRINODE}" ] && ffmpeg -hide_banner -loglevel error \
       -init_hw_device vaapi=vaapi0:"${DRINODE}" \
       -f lavfi -i "nullsrc=s=64x64:d=0.04:r=25" \
       -filter_hw_device vaapi0 \
       -vf 'format=nv12,hwupload' \
       -c:v h264_vaapi -frames:v 1 \
       -f null - 2>/dev/null; then
    echo "  FFmpeg VAAPI H.264 encode test: PASSED"
  else
    echo "  FFmpeg VAAPI H.264 encode test: FAILED (will fall back to libx264 software)"
    ffmpeg -hide_banner -loglevel error \
       -init_hw_device vaapi=vaapi0:"${DRINODE}" \
       -f lavfi -i "nullsrc=s=64x64:d=0.04:r=25" \
       -filter_hw_device vaapi0 \
       -vf 'format=nv12,hwupload' \
       -c:v h264_vaapi -frames:v 1 \
       -f null - 2>&1 | sed 's/^/    /' || true
  fi
  if [ -x "$FFMPEG_WRAPPER" ]; then
    echo "  FFmpeg wrapper: installed at $FFMPEG_WRAPPER"
  fi
fi
echo ""

# ---------------------------------------------------------------------------
# Graceful shutdown
# ---------------------------------------------------------------------------
cleanup() {
  echo "Shutting down..."
  if [ -n "$PRISMCAST_PID" ]; then
    kill -TERM $PRISMCAST_PID 2>/dev/null || true
    wait $PRISMCAST_PID 2>/dev/null || true
  fi
  kill $(jobs -p) 2>/dev/null || true
  exit 0
}
trap cleanup SIGTERM SIGINT

# ---------------------------------------------------------------------------
# DBus session bus. Chrome's tabCapture API requires a running session bus
# for media pipeline IPC. Without it, chrome.tabCapture.capture() hangs.
# ---------------------------------------------------------------------------
if command -v dbus-uuidgen &>/dev/null; then
  dbus-uuidgen > /etc/machine-id 2>/dev/null || true
  mkdir -p /run/dbus
  dbus-daemon --system --fork 2>/dev/null || true
  eval "$(dbus-launch --sh-syntax)" 2>/dev/null || true
  export DBUS_SESSION_BUS_ADDRESS
  echo "  DBus session: ${DBUS_SESSION_BUS_ADDRESS:-not available}"
fi

# ---------------------------------------------------------------------------
# Reset Chrome GPU crash state from previous runs.
# Chrome persists "GPU access is disabled due to frequent crashes" across
# restarts. We nuke the entire GPU state so Chrome re-probes the GPU fresh.
# ---------------------------------------------------------------------------
CHROME_DATA="${PRISMCAST_CHROME_DATA_DIR:-/root/.prismcast/chromedata}"
CHROME_STATE="${CHROME_DATA}/Local State"
if [ -f "$CHROME_STATE" ]; then
  # Remove the entire hardware_acceleration section that persists crash state.
  # sed on individual keys is fragile; nuke the whole file if it contains crash state.
  if grep -q '"gpu_mode_disabled"\|"hardware_acceleration_mode"\|"gpu_compositing_disabled"' "$CHROME_STATE" 2>/dev/null; then
    echo "  Clearing Chrome GPU crash state from Local State..."
    rm -f "$CHROME_STATE"
  fi
fi
# Remove GPU cache, shader cache, and any persisted GPU info.
rm -rf "${CHROME_DATA}/GPUCache" 2>/dev/null || true
rm -rf "${CHROME_DATA}/ShaderCache" 2>/dev/null || true
rm -rf "${CHROME_DATA}/GrShaderCache" 2>/dev/null || true
rm -rf "${CHROME_DATA}/Default/GPUCache" 2>/dev/null || true

# ---------------------------------------------------------------------------
# Start Xorg display server.
# When /dev/dri is available, use the modesetting driver for real DRI3
# support — required for Vulkan presentation and VAAPI. Falls back to
# the dummy driver (no DRI3) when no GPU is present, then to Xvfb.
# ---------------------------------------------------------------------------
rm -f /tmp/.X${DISPLAY_NUM}-lock /tmp/.X11-unix/X${DISPLAY_NUM}

# Docker containers lack /dev/tty* device nodes that Xorg needs for VT
# management. Create a minimal one so Xorg doesn't crash on open().
if [ ! -e /dev/tty1 ]; then
  mknod /dev/tty1 c 4 1 2>/dev/null || true
fi

XORG_CONF="/tmp/xorg-generated.conf"

if [ -e /dev/dri/card0 ]; then
  # GPU available — use modesetting driver for DRI3 support.
  XORG_DRIVER="modesetting"
  cat > "$XORG_CONF" <<XEOF
Section "ServerLayout"
    Identifier  "Layout0"
    Screen      "Screen0"
EndSection

Section "Device"
    Identifier  "Device0"
    Driver      "modesetting"
    Option      "kmsdev" "/dev/dri/card0"
    Option      "PageFlip" "off"
EndSection

Section "Monitor"
    Identifier  "Monitor0"
    HorizSync   28.0-120.0
    VertRefresh 48.0-75.0
    Option      "Enable" "true"
EndSection

Section "Screen"
    Identifier  "Screen0"
    Device      "Device0"
    Monitor     "Monitor0"
    DefaultDepth ${SCREEN_DEPTH}
    SubSection "Display"
        Depth   ${SCREEN_DEPTH}
        Virtual ${SCREEN_WIDTH} ${SCREEN_HEIGHT}
    EndSubSection
EndSection

Section "Extensions"
    Option "DRI3" "on"
EndSection

Section "ServerFlags"
    Option "DontVTSwitch" "true"
    Option "AllowMouseOpenFail" "true"
    Option "AutoEnableDevices" "false"
    Option "AutoAddDevices" "false"
EndSection
XEOF
else
  # No GPU — use dummy driver (software only, no DRI3).
  XORG_DRIVER="dummy"
  cat > "$XORG_CONF" <<XEOF
Section "ServerLayout"
    Identifier  "Layout0"
    Screen      "Screen0"
EndSection

Section "Device"
    Identifier  "Device0"
    Driver      "dummy"
    VideoRam    $(( (SCREEN_WIDTH * SCREEN_HEIGHT * 4 / 1024) + 65536 ))
EndSection

Section "Monitor"
    Identifier  "Monitor0"
    HorizSync   28.0-120.0
    VertRefresh 48.0-75.0
EndSection

Section "Screen"
    Identifier  "Screen0"
    Device      "Device0"
    Monitor     "Monitor0"
    DefaultDepth ${SCREEN_DEPTH}
    SubSection "Display"
        Depth   ${SCREEN_DEPTH}
        Virtual ${SCREEN_WIDTH} ${SCREEN_HEIGHT}
    EndSubSection
EndSection

Section "ServerFlags"
    Option "DontVTSwitch" "true"
    Option "AllowMouseOpenFail" "true"
    Option "PciForceNone" "true"
    Option "AutoEnableDevices" "false"
    Option "AutoAddDevices" "false"
EndSection
XEOF
fi

XSERVER_PID=""
echo "Starting Xorg (${XORG_DRIVER} driver, ${SCREEN_WIDTH}x${SCREEN_HEIGHT})..."
Xorg ${DISPLAY} \
  -config "$XORG_CONF" \
  -noreset \
  +extension GLX \
  +extension RANDR \
  +extension RENDER \
  -nolisten tcp \
  -novtswitch \
  -sharevts \
  -keeptty \
  -logfile /tmp/Xorg.log \
  vt1 2>/dev/null &
XSERVER_PID=$!
sleep 2

if ! kill -0 $XSERVER_PID 2>/dev/null; then
  echo "WARNING: Xorg (${XORG_DRIVER}) failed to start. Trying Xvfb..."
  [ -f /tmp/Xorg.log ] && tail -5 /tmp/Xorg.log | sed 's/^/  /'
  Xvfb ${DISPLAY} -screen 0 ${SCREEN_WIDTH}x${SCREEN_HEIGHT}x${SCREEN_DEPTH} &
  XSERVER_PID=$!
  sleep 2
  if ! kill -0 $XSERVER_PID 2>/dev/null; then
    echo "ERROR: Both Xorg and Xvfb failed to start."
    exit 1
  fi
  echo "Xvfb started (GPU acceleration may be limited)."
else
  echo "Xorg (${XORG_DRIVER}) started successfully."
fi

# ---------------------------------------------------------------------------
# Start x11vnc
# ---------------------------------------------------------------------------
echo "Starting x11vnc..."
if [ -f /root/.vnc/passwd ]; then
  x11vnc -display ${DISPLAY} -forever -shared -rfbauth /root/.vnc/passwd -rfbport ${VNC_PORT} -quiet &
else
  if [ -n "$NOVNC_PASSWORD" ]; then
    x11vnc -storepasswd "$NOVNC_PASSWORD" /root/.vnc/passwd
    x11vnc -display ${DISPLAY} -forever -shared -rfbauth /root/.vnc/passwd -rfbport ${VNC_PORT} -quiet &
  else
    x11vnc -display ${DISPLAY} -forever -shared -nopw -rfbport ${VNC_PORT} -quiet &
  fi
fi
X11VNC_PID=$!
sleep 1

if ! kill -0 $X11VNC_PID 2>/dev/null; then
  echo "ERROR: x11vnc failed to start."
  exit 1
fi
echo "x11vnc started successfully."

# ---------------------------------------------------------------------------
# Start noVNC
# ---------------------------------------------------------------------------
echo "Starting noVNC..."
/usr/share/novnc/utils/novnc_proxy --vnc localhost:${VNC_PORT} --listen ${NOVNC_PORT} &
NOVNC_PID=$!
sleep 1

if ! kill -0 $NOVNC_PID 2>/dev/null; then
  echo "ERROR: noVNC failed to start."
  exit 1
fi
echo "noVNC started successfully."

echo ""
echo "=============================================="
echo "  noVNC available at: http://localhost:${NOVNC_PORT}/vnc.html"
echo "  PrismCast UI at:    http://localhost:${PORT:-5589}"
echo "=============================================="
echo ""

# ---------------------------------------------------------------------------
# Start PrismCast
# ---------------------------------------------------------------------------
echo "Starting PrismCast..."
mkdir -p "$DATA_DIR"

if [ -n "$PRISMCAST_CHROME_DATA_DIR" ]; then
  mkdir -p "$PRISMCAST_CHROME_DATA_DIR"
fi

prismcast "$@" &
PRISMCAST_PID=$!

# Wait for PrismCast to create its log file (up to 10 seconds).
for i in {1..20}; do
  if [ -f "$LOGFILE" ]; then
    break
  fi
  sleep 0.5
done

if [ -f "$LOGFILE" ]; then
  tail -n 0 -f "$LOGFILE" &
  TAIL_PID=$!
fi

set +e
wait $PRISMCAST_PID
EXIT_CODE=$?

echo ""
echo "PrismCast exited with code: ${EXIT_CODE}"
echo "--- Last 20 lines of PrismCast log ---"
[ -f "$LOGFILE" ] && tail -20 "$LOGFILE" || echo "(no log file found)"
echo "--- Chrome crash dumps ---"
find "${CHROME_DATA}" -name "*.dmp" -o -name "crash*" 2>/dev/null | head -5 || true
echo "--------------------------------------"

if [ -n "$TAIL_PID" ]; then
  kill $TAIL_PID 2>/dev/null || true
fi

exit $EXIT_CODE
