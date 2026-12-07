# mac-yams

[YAMS (Yet Another Media Server)](https://github.com/rogsme/yams), adapted for macOS:

- Runs on **OrbStack** (the installer can install it with Homebrew)
- Can use the **native Jellyfin app** so transcoding runs on the Mac's GPU (VideoToolbox)
- Works with the bash 3.2 and BSD tools that ship with macOS

All of upstream's YAMS docs still apply: [README.org](README.org), [yams.media](https://yams.media). The macOS details are in [MACOS.md](MACOS.md).

## Install

```bash
git clone https://github.com/technocon/mac-yams.git ~/Claude/yams
cd ~/Claude/yams
bash install.sh          # as your normal user, not sudo
```

Defaults: config in `~/yams-server`, media in `~/Media`, and Jellyfin as the native app.

## Update

There are a few separate parts to update. Each one is optional and can be done on its own.

### 1. Back up first

```bash
yams backup ~/yams-backups
```

### 2. Containers (Sonarr, Radarr, qBittorrent, …)

Watchtower already updates them automatically. To update them now:

```bash
yams update-containers
```

### 3. Native Jellyfin

The `yams` command and Watchtower don't manage the native app. Update it with:

```bash
brew upgrade --cask jellyfin
```

Jellyfin keeps its libraries and settings across upgrades.

### 4. OrbStack

OrbStack updates itself (menu bar icon → Check for Updates). If you installed it with Homebrew, you can also run `brew upgrade --cask orbstack`.

### 5. This repo (installer and `yams` CLI)

The installer writes your paths into the `yams` file in this folder. Throw away that local change before you pull, or git will refuse to pull:

```bash
cd ~/Claude/yams
git restore yams         # the installed copy in /usr/local/bin is unaffected
git pull                 # gets the latest from technocon/mac-yams
```

You don't need to reinstall. The `yams` command and your running setup keep working.

### 6. Bring in new upstream YAMS changes

`upstream` points to [rogsme/yams](https://github.com/rogsme/yams). If you cloned fresh, add it once with `git remote add upstream https://github.com/rogsme/yams.git`.

```bash
cd ~/Claude/yams
git restore yams
git fetch upstream
git merge upstream/master    # resolve any conflicts, keeping the macOS changes
git push                     # update your fork on GitHub
```

You can also click **Sync fork** on the GitHub page. If GitHub reports a conflict, use the commands above instead.

### 7. Pick up compose-file changes (rarely needed)

`git pull` doesn't touch your live config in `~/yams-server`. If a new version changes `docker-compose.example.yaml`, for example a new service or image, either:

- copy the change into `~/yams-server/docker-compose.yaml` yourself and run `yams restart`, or
- back up (step 1), then run `bash install.sh` again with the same answers. This overwrites `~/yams-server/docker-compose.yaml` and `.env`, but keeps each app's settings in `~/yams-server/config`.

## Credits

Everything except the macOS changes is from [rogsme/yams](https://github.com/rogsme/yams) (GPL-3.0).
