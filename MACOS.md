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

YAMS on macOS runs on [OrbStack](https://orbstack.dev). If OrbStack isn't installed, the installer offers to install it with Homebrew. It then starts OrbStack and switches the `docker` CLI to the `orbstack` context, so another runtime you have installed, such as Colima or Docker Desktop, won't take over. To use a different runtime anyway, answer "n" when asked to install OrbStack.

If you also have Colima, stop it so it isn't running a second VM: `colima stop` (or uninstall it: `brew uninstall colima`).

## What the installer does differently on macOS

- **Default folders live in your home folder**: `~/yams-server` for config and `~/Media` for media. On macOS, `/opt` and `/srv` belong to root, and the system volume is read-only.
- **Works with the bash 3.2 and BSD tools that come with macOS**, so you don't need to install a newer bash or GNU sed.
- **Sets the time zone with `TZ`** (read from your Mac) and doesn't bind-mount `/etc/localtime`, which doesn't map cleanly into Docker's VM.
- **Plex publishes port 32400** and doesn't use `network_mode: host`, because host networking on macOS stays inside the VM and doesn't reach your LAN.
- **Shows your Mac's LAN IP** in the service URLs, using `ipconfig getifaddr` since macOS has no `hostname -I`.
- **Installs the `yams` CLI in `/usr/local/bin`** and creates that folder if it's missing, which is common on Apple Silicon.

## Things to know

- **Jellyfin can run natively for hardware transcoding.** Containers can't use the Mac's GPU, so Jellyfin in Docker transcodes on the CPU only. When you pick Jellyfin, the installer asks whether to use the native Jellyfin app (the default). If you say yes, it installs the app with Homebrew (`brew install --cask jellyfin`), leaves the Jellyfin container out, and prints the remaining steps:
  - Add libraries using paths on your Mac, such as `~/Media/tvshows` and `~/Media/movies`. Don't use `/data/...`, which only exists inside the containers.
  - Turn on hardware transcoding: Dashboard → Playback → Transcoding → Hardware acceleration: **Apple VideoToolbox**.
  - Add Jellyfin to System Settings → General → Login Items.
  - In Sonarr/Radarr → Settings → Connect → Emby / Jellyfin, use host `host.docker.internal` and port `8096`.
  - The native app isn't managed by `yams start/stop/update-containers` or Watchtower. Update it with `brew upgrade --cask jellyfin`.
- **Keep the Mac awake.** Turn on System Settings → Energy → "Prevent automatic sleeping when the display is off". Also turn on OrbStack → Settings → "Start at login".
- **External drives:** OrbStack shares `/Volumes` by default, so a media folder on an external drive just works.
- **The VPN (Gluetun) works**, because OrbStack's VM provides `/dev/net/tun`.
- **Media folders in iCloud Drive or other synced folders aren't supported.** Use a local folder or an external drive.

## Uninstall

```bash
yams destroy
rm -rf ~/yams-server        # config (your media in ~/Media is untouched)
sudo rm /usr/local/bin/yams
```
