# prismcast-hwa

PrismCast with VAAPI hardware-accelerated video encoding and decoding. A fork of [PrismCast](https://github.com/hjdhjd/prismcast) that adds GPU acceleration for smoother streaming.

## Docker Compose

```yaml
services:
  prismcast-hwa:
    image: ghcr.io/mackid1993/prismcast-hwa:latest
    network_mode: host
    environment:
      - DRINODE=/dev/dri/renderD128
      - SCREEN_WIDTH=1920
      - SCREEN_HEIGHT=1080
      - QUALITY_PRESET=1080p-high
      # Uncomment below to force a specific VA-API driver:
      # - LIBVA_DRIVER_NAME=iHD   # Intel (Broadwell+)
      # - LIBVA_DRIVER_NAME=i965  # Intel (older)
      # - LIBVA_DRIVER_NAME=radeonsi  # AMD
    devices:
      - /dev/dri:/dev/dri
    volumes:
      - /opt/prismcast-hwa:/root/.prismcast
    shm_size: "2gb"
    restart: unless-stopped
```

## Ports

| Port | Service | Description |
|------|---------|-------------|
| 5589 | Web UI | PrismCast web interface and HLS/MPEG-TS streaming |
| 5900 | VNC | Direct VNC access to Chrome |
| 6080 | noVNC | Browser-based VNC at `http://[IP]:6080/vnc.html` |
| 5004 | HDHomeRun | HDHomeRun emulation for Plex |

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
