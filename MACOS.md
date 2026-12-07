# Installing YAMS on macOS

YAMS runs on macOS (Apple Silicon and Intel) using a Docker runtime that runs a small Linux VM.
The installer detects macOS and handles the differences for you.

## Quick install

```bash
# 1. Homebrew, if you don't have it: https://brew.sh
# 2. Get YAMS and run the installer (with your normal user, not sudo)
git clone https://github.com/rogsme/yams.git ~/Claude/yams
cd ~/Claude/yams
bash install.sh
```

If no Docker runtime is installed, the installer offers to install one with Homebrew:

| Option | Notes |
| --- | --- |
| OrbStack (default) | Light, fast, free for personal use |
| Colima | Open source, command line only (`colima start`) |
| Docker Desktop | The official app |

If you already have one, start it before you run the installer. If it isn't running, the installer starts Colima itself or opens OrbStack or Docker Desktop and waits.

## What the installer does differently on macOS

- **Default folders live in your home folder**: `~/yams-server` for config and `~/Media` for media. On macOS, `/opt` and `/srv` belong to root, and the system volume is read-only.
- **Works with the bash 3.2 and BSD tools that come with macOS**, so you don't need to install a newer bash or GNU sed.
- **Sets the time zone with `TZ`** (read from your Mac) and doesn't bind-mount `/etc/localtime`, which doesn't map cleanly into Docker's VM.
- **Plex publishes port 32400** and doesn't use `network_mode: host`, because host networking on macOS stays inside the VM and doesn't reach your LAN.
- **Registers Homebrew's `docker-compose` as the `docker compose` plugin** (needed with Colima).
- **Shows your Mac's LAN IP** in the service URLs, using `ipconfig getifaddr` since macOS has no `hostname -I`.
- **Installs the `yams` CLI in `/usr/local/bin`** and creates that folder if it's missing, which is common on Apple Silicon.

## Things to know

- **No hardware transcoding.** Containers can't use the Mac's GPU (VideoToolbox), so Jellyfin, Emby and Plex transcode on the CPU. Direct play is fine. If you need heavy transcoding, run the media server natively on macOS and keep the rest in YAMS.
- **Keep the Mac awake.** Turn on System Settings → Energy → "Prevent automatic sleeping when the display is off". Also set your Docker app to start at login.
- **External drives:** OrbStack and Docker Desktop share `/Volumes` by default. With Colima, add the drive to `mounts:` in `~/.colima/default/colima.yaml`, then run `colima restart`.
- **The VPN (Gluetun) works** on all three runtimes, because their VMs provide `/dev/net/tun`.
- **Media folders in iCloud Drive or other synced folders aren't supported.** Use a local folder or an external drive.

## Uninstall

```bash
yams destroy
rm -rf ~/yams-server        # config (your media in ~/Media is untouched)
sudo rm /usr/local/bin/yams
```
