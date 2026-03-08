#!/bin/bash
# FFmpeg wrapper — offloads H.264 video encoding to GPU via VAAPI.
#
# PrismCast pipeline (before):
#   Chrome tabCapture → MediaRecorder (software H.264) → FFmpeg -c:v copy → fMP4
#   Problem: Chrome's software H.264 encode is CPU-bound → frame drops.
#
# PrismCast pipeline (after):
#   Chrome tabCapture → MediaRecorder (VP8, lightweight) → FFmpeg VAAPI H.264 → fMP4
#   Chrome only does cheap VP8 capture; FFmpeg encodes H.264 on the GPU.
#
# This wrapper intercepts PrismCast's FFmpeg spawn calls. When it detects
# the WebM→fMP4 transcode call (-c:v copy), it replaces the video copy
# with VAAPI hardware encoding. Other calls (MPEG-TS remux) pass through.
#
# Configuration is read from PrismCast's own environment variables so that
# bitrate, framerate, and HLS segment alignment stay consistent.

REAL_FFMPEG=/usr/bin/ffmpeg
VAAPI_DEVICE="${DRINODE:-/dev/dri/renderD128}"

# ── PrismCast config (same env vars, same defaults) ──────────────────────
VIDEO_BITRATE="${VIDEO_BITRATE:-12000000}"          # bps (default 12 Mbps)
FRAME_RATE="${FRAME_RATE:-60}"                      # fps (default 60)
HLS_SEGMENT_DURATION="${HLS_SEGMENT_DURATION:-2}"   # seconds (default 2s)

# GOP size = one keyframe per HLS segment so every segment starts clean.
GOP_SIZE=$(( FRAME_RATE * HLS_SEGMENT_DURATION ))

# ── Detect PrismCast's WebM → fMP4 transcode call ───────────────────────
# PrismCast's spawnFFmpeg() passes "-c:v copy". The MPEG-TS remuxer uses
# "-c copy" (both audio+video). We only intercept the "-c:v copy" call.
if [ -e "$VAAPI_DEVICE" ] && [[ "$*" == *"-c:v"*"copy"* ]]; then

  ARGS=("$@")
  NEW_ARGS=()
  i=0

  while [ $i -lt ${#ARGS[@]} ]; do
    case "${ARGS[$i]}" in
      -i)
        # Initialise VAAPI device before the input.
        NEW_ARGS+=("-vaapi_device" "$VAAPI_DEVICE")
        NEW_ARGS+=("-i")
        ;;
      -c:v)
        # Replace "-c:v copy" with VAAPI hardware H.264 encoder.
        ((i++))   # skip the "copy" argument

        # Upload decoded frames to GPU, then encode.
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
  # Pass through unmodified (MPEG-TS remux, etc.)
  exec "$REAL_FFMPEG" "$@"
fi
