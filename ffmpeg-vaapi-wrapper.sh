#!/bin/bash
# FFmpeg wrapper — re-encodes H.264 via VAAPI when a GPU is available.
#
# PrismCast pipeline (without GPU):
#   Chrome tabCapture → MediaRecorder (H.264) → FFmpeg -c:v copy → fMP4
#   No change — Chrome's H.264 is passed through as-is.
#
# PrismCast pipeline (with GPU):
#   Chrome tabCapture → MediaRecorder (H.264) → FFmpeg VAAPI H.264 → fMP4
#   FFmpeg decodes Chrome's H.264 and re-encodes via hardware at a
#   controlled bitrate/GOP, offloading encode work from Chrome to the GPU.
#
# This wrapper intercepts PrismCast's FFmpeg spawn calls. When it detects
# the WebM→fMP4 transcode call (-c:v copy) AND VAAPI is available, it
# replaces the video copy with VAAPI H.264 encoding. Without a GPU the
# call passes through unmodified. Other calls (MPEG-TS remux) always
# pass through.

REAL_FFMPEG=/usr/bin/ffmpeg
VAAPI_DEVICE="${DRINODE:-/dev/dri/renderD128}"

# ── PrismCast config (same env vars, same defaults) ──────────────────────
VIDEO_BITRATE="${VIDEO_BITRATE:-12000000}"          # bps (default 12 Mbps)
FRAME_RATE="${FRAME_RATE:-60}"                      # fps (default 60)
HLS_SEGMENT_DURATION="${HLS_SEGMENT_DURATION:-2}"   # seconds (default 2s)

# GOP size = one keyframe per HLS segment so every segment starts clean.
GOP_SIZE=$(( FRAME_RATE * HLS_SEGMENT_DURATION ))

# ── VAAPI probe (cached) ────────────────────────────────────────────────
ENCODER_CACHE="/tmp/.ffmpeg-wrapper-encoder"

has_vaapi() {
  if [ -f "$ENCODER_CACHE" ]; then
    [ "$(cat "$ENCODER_CACHE")" = "vaapi" ]
    return
  fi

  local result="copy"

  if [ -e "$VAAPI_DEVICE" ] && \
     "$REAL_FFMPEG" -nostdin -hide_banner -loglevel error \
       -init_hw_device vaapi=vaapi0:"$VAAPI_DEVICE" \
       -f lavfi -i "nullsrc=s=64x64:d=0.04:r=25" \
       -filter_hw_device vaapi0 \
       -vf 'format=nv12,hwupload' \
       -c:v h264_vaapi -frames:v 1 \
       -f null - </dev/null 2>/dev/null; then
    result="vaapi"
  fi

  echo "$result" > "$ENCODER_CACHE"
  [ "$result" = "vaapi" ]
}

# ── Detect PrismCast's WebM → fMP4 transcode call ───────────────────────
# PrismCast's spawnFFmpeg() passes "-c:v copy". The MPEG-TS remuxer uses
# "-c copy" (both audio+video). We only intercept the "-c:v copy" call,
# and only when VAAPI hardware encoding is available.
if [[ "$*" == *"-c:v"*"copy"* ]] && has_vaapi; then

  echo "[ffmpeg-wrapper] VAAPI encode: bitrate=${VIDEO_BITRATE} fps=${FRAME_RATE} gop=${GOP_SIZE} device=${VAAPI_DEVICE}" >&2

  ARGS=("$@")
  NEW_ARGS=()
  i=0

  while [ $i -lt ${#ARGS[@]} ]; do
    case "${ARGS[$i]}" in
      -i)
        NEW_ARGS+=("-init_hw_device" "vaapi=vaapi0:${VAAPI_DEVICE}")
        NEW_ARGS+=("-i")
        ;;
      -c:v)
        # Skip the next arg ("copy").
        ((i++))

        NEW_ARGS+=("-r" "$FRAME_RATE" "-fps_mode" "cfr")
        NEW_ARGS+=("-filter_hw_device" "vaapi0")
        NEW_ARGS+=("-vf"      "format=nv12,hwupload")
        NEW_ARGS+=("-c:v"     "h264_vaapi")
        NEW_ARGS+=("-b:v"     "$VIDEO_BITRATE")
        NEW_ARGS+=("-maxrate" "$VIDEO_BITRATE")
        NEW_ARGS+=("-g"       "$GOP_SIZE")
        ;;
      *)
        NEW_ARGS+=("${ARGS[$i]}")
        ;;
    esac
    ((i++))
  done

  exec "$REAL_FFMPEG" "${NEW_ARGS[@]}"
else
  # No VAAPI or non-transcode call — pass through unmodified.
  exec "$REAL_FFMPEG" "$@"
fi
