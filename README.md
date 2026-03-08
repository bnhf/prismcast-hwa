# prismcast-hwa

PrismCast with VAAPI hardware-accelerated video encoding and decoding.

## Docker Compose

```yaml
services:
  prismcast-hwa:
    image: ghcr.io/mackid1993/prismcast-hwa:latest
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=America/New_York
      - DRINODE=/dev/dri/renderD128
      - DRI_NODE=/dev/dri/renderD128
      - SELKIES_MANUAL_WIDTH=1920
      - SELKIES_MANUAL_HEIGHT=1080
      - MAX_RESOLUTION=1920x1080
      - TITLE=Prismcast
      - DISABLE_IPV6=true
      - NO_GAMEPAD=true
      - SELKIES_UI_SIDEBAR_SHOW_CLIPBOARD=false
      - SELKIES_UI_SIDEBAR_SHOW_GAMEPADS=false
      - SELKIES_UI_SIDEBAR_SHOW_GAMING_MODE=false
      - SELKIES_MICROPHONE_ENABLED=false
      - SELKIES_CLIPBOARD_ENABLED=false
      - SELKIES_SECOND_SCREEN=false
      - SELKIES_ENABLE_BINARY_CLIPBOARD=false
      # Uncomment below to force a specific VA-API driver:
      # - LIBVA_DRIVER_NAME=iHD   # Intel (Broadwell+)
      # - LIBVA_DRIVER_NAME=i965  # Intel (older)
      # - LIBVA_DRIVER_NAME=radeonsi  # AMD
    devices:
      - /dev/dri:/dev/dri
    volumes:
      - /opt/prismcast-hwa:/config
    ports:
      - 3000:3000
      - 3001:3001
      - 5589:5589
    shm_size: "2gb"
    restart: unless-stopped
```

## Hardware Acceleration

The container ships with full VAAPI support for hardware-accelerated video
encode and decode. On startup, it prints the detected VA-API profiles to the
container log — use this to verify your GPU is detected correctly.

### Verifying GPU access

```bash
docker exec -it prismcast-hwa vainfo
```

### Supported GPUs

| Vendor | Driver | Notes |
|--------|--------|-------|
| Intel (Broadwell+) | `iHD` | Best supported — QuickSync H.264/H.265/VP9 |
| Intel (older) | `i965` | H.264 encode/decode |
| AMD | `radeonsi` | H.264/H.265 via Mesa VA |
| NVIDIA | — | Use NVENC image variant instead |

### Unraid Notes

Make sure `/dev/dri` is passed through to the container. If you still see
stuttering, check that the `shm_size` is at least `2gb` and that no other
container is contending for the GPU render node.