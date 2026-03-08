#!/bin/bash
# FFmpeg wrapper — offloads H.264 video encoding to GPU via VAAPI.
#
# PrismCast pipeline (before):
#   Chrome tabCapture → MediaRecorder (software H.264) → FFmpeg -c:v copy → fMP4
#   Problem: Chrome's software H.264 encode is CPU-bound → frame drops.
#
# PrismCast pipeline (after):
#   Chrome tabCapture → MediaRecorder (VP8, lightweight) → FFmpeg H.264 encode → fMP4
#   Chrome only does cheap VP8 capture; FFmpeg encodes H.264 (VAAPI or software).
#
# This wrapper intercepts PrismCast's FFmpeg spawn calls. When it detects
# the WebM→fMP4 transcode call (-c:v copy), it replaces the video copy
# with H.264 encoding. VAAPI hardware is preferred; libx264 software is
# the fallback. Other calls (MPEG-TS remux) pass through unmodified.

REAL_FFMPEG=/usr/bin/ffmpeg
VAAPI_DEVICE="${DRINODE:-/dev/dri/renderD128}"

# ── PrismCast config (same env vars, same defaults) ──────────────────────
VIDEO_BITRATE="${VIDEO_BITRATE:-12000000}"          # bps (default 12 Mbps)
FRAME_RATE="${FRAME_RATE:-60}"                      # fps (default 60)
HLS_SEGMENT_DURATION="${HLS_SEGMENT_DURATION:-2}"   # seconds (default 2s)

# GOP size = one keyframe per HLS segment so every segment starts clean.
GOP_SIZE=$(( FRAME_RATE * HLS_SEGMENT_DURATION ))

# ── Encoder cache ───────────────────────────────────────────────────────
# Cache the result so we only probe once per container lifetime.
ENCODER_CACHE="/tmp/.ffmpeg-wrapper-encoder"

pick_encoder() {
  # Return cached result if available.
  if [ -f "$ENCODER_CACHE" ]; then
    cat "$ENCODER_CACHE"
    return
  fi

  local encoder="mpeg4"  # last-resort default

  # Prefer VAAPI hardware encoding — actually test that it works.
  # IMPORTANT: </dev/null prevents FFmpeg from consuming PrismCast's stdin.
  if [ -e "$VAAPI_DEVICE" ] && \
     "$REAL_FFMPEG" -nostdin -hide_banner -loglevel error \
       -init_hw_device vaapi=vaapi0:"$VAAPI_DEVICE" \
       -f lavfi -i "nullsrc=s=64x64:d=0.04:r=25" \
       -filter_hw_device vaapi0 \
       -vf 'format=nv12,hwupload' \
       -c:v h264_vaapi -frames:v 1 \
       -f null - </dev/null 2>/dev/null; then
    encoder="vaapi"
  # Fall back to libx264 software encoding.
  elif "$REAL_FFMPEG" -nostdin -hide_banner -encoders </dev/null 2>/dev/null | grep -q libx264; then
    encoder="x264"
  fi

  echo "$encoder" > "$ENCODER_CACHE"
  echo "$encoder"
}

# ── Detect PrismCast's WebM → fMP4 transcode call ───────────────────────
# PrismCast's spawnFFmpeg() passes "-c:v copy". The MPEG-TS remuxer uses
# "-c copy" (both audio+video). We only intercept the "-c:v copy" call.
if [[ "$*" == *"-c:v"*"copy"* ]]; then

  ENCODER=$(pick_encoder)
  echo "[ffmpeg-wrapper] encoder=$ENCODER bitrate=${VIDEO_BITRATE} gop=${GOP_SIZE} device=${VAAPI_DEVICE}" >&2

  ARGS=("$@")
  NEW_ARGS=()
  i=0

  while [ $i -lt ${#ARGS[@]} ]; do
    case "${ARGS[$i]}" in
      -i)
        if [ "$ENCODER" = "vaapi" ]; then
          NEW_ARGS+=("-init_hw_device" "vaapi=vaapi0:${VAAPI_DEVICE}")
        fi
        NEW_ARGS+=("-i")
        ;;
      -c:v)
        # Skip the next arg ("copy").
        ((i++))

        # Force constant framerate output. Chrome's VP8 capture drifts
        # slightly (~58fps instead of 60), causing HLS playback stutters.
        NEW_ARGS+=("-r" "$FRAME_RATE" "-fps_mode" "cfr")

        case "$ENCODER" in
          vaapi)
            NEW_ARGS+=("-filter_hw_device" "vaapi0")
            NEW_ARGS+=("-vf"      "format=nv12,hwupload")
            NEW_ARGS+=("-c:v"     "h264_vaapi")
            NEW_ARGS+=("-b:v"     "$VIDEO_BITRATE")
            NEW_ARGS+=("-maxrate" "$VIDEO_BITRATE")
            NEW_ARGS+=("-g"       "$GOP_SIZE")
            ;;
          x264)
            NEW_ARGS+=("-c:v"     "libx264")
            NEW_ARGS+=("-preset"  "ultrafast")
            NEW_ARGS+=("-tune"    "zerolatency")
            NEW_ARGS+=("-b:v"     "$VIDEO_BITRATE")
            NEW_ARGS+=("-maxrate" "$VIDEO_BITRATE")
            NEW_ARGS+=("-bufsize" "$((VIDEO_BITRATE * 2))")
            NEW_ARGS+=("-g"       "$GOP_SIZE")
            NEW_ARGS+=("-profile:v" "high")
            ;;
          mpeg4)
            NEW_ARGS+=("-c:v"     "mpeg4")
            NEW_ARGS+=("-b:v"     "$VIDEO_BITRATE")
            NEW_ARGS+=("-g"       "$GOP_SIZE")
            ;;
        esac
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
