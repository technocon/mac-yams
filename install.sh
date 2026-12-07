#!/bin/bash
set -euo pipefail

printf "\033c"
echo "===================================================="
echo "                 ___           ___           ___    "
echo "     ___        /  /\         /__/\         /  /\   "
echo "    /__/|      /  /::\       |  |::\       /  /:/_  "
echo "   |  |:|     /  /:/\:\      |  |:|:\     /  /:/ /\ "
echo "   |  |:|    /  /:/~/::\   __|__|:|\:\   /  /:/ /::\\"
echo " __|__|:|   /__/:/ /:/\:\ /__/::::| \:\ /__/:/ /:/\:\\"
echo "/__/::::\   \  \:\/:/__\/ \  \:\~~\__\/ \  \:\/:/~/:/"
echo "   ~\~~\:\   \  \::/       \  \:\        \  \::/ /:/ "
echo "     \  \:\   \  \:\        \  \:\        \__\/ /:/  "
echo "      \__\/    \  \:\        \  \:\         /__/:/   "
echo "                \__\/         \__\/         \__\/    "
echo "===================================================="
echo "Welcome to YAMS (Yet Another Media Server)"
echo "Installation process should be really quick"
echo "We just need you to answer some questions"
echo "We are going to ask for your sudo password in the end"
echo "To finish the installation of the CLI"
echo "===================================================="
echo ""

# Constants
# Platform detection (macOS ships bash 3.2 and BSD tools, so keep this script portable)
if [ "$(uname -s)" = "Darwin" ]; then
    readonly IS_MACOS=1
    # /opt and /srv are root-owned (and /srv can't be created) on macOS, so default to the home folder
    readonly DEFAULT_INSTALL_DIR="$HOME/yams-server"
    readonly DEFAULT_MEDIA_DIR="$HOME/Media"
else
    readonly IS_MACOS=0
    readonly DEFAULT_INSTALL_DIR="/opt/yams"
    readonly DEFAULT_MEDIA_DIR="/srv/media"
fi
readonly SUPPORTED_MEDIA_SERVICES=("jellyfin" "emby" "plex")
readonly DEFAULT_MEDIA_SERVICE="jellyfin"
readonly DEFAULT_VPN_SERVICE="protonvpn"
readonly MEDIA_SUBDIRS=("tvshows" "movies" "music" "books" "downloads/usenet/complete" "downloads/usenet/incomplete" "downloads/torrents" "blackhole")

# Color codes
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly NC='\033[0m' # No Color

# Dependencies
readonly REQUIRED_COMMANDS=("curl" "sed" "awk")

log_success() {
    echo -e "${GREEN}$1${NC}"
}

log_error() {
    echo -e "${RED}$1${NC}" >&2
    exit 1
}

log_warning() {
    echo -e "${YELLOW}$1${NC}"
}

log_info() {
    echo "$1"
}

# Lowercase a string (bash 3.2 on macOS has no $(lower "${var}"))
lower() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

# In-place sed that works with both GNU sed (Linux) and BSD sed (macOS)
sed_inplace() {
    if sed --version >/dev/null 2>&1; then
        sed -i "$@"
    else
        sed -i '' "$@"
    fi
}

# Best-effort LAN IP of this machine
get_host_ip() {
    local ip=""
    if [ "$IS_MACOS" = "1" ]; then
        local iface
        iface=$(route -n get default 2>/dev/null | awk '/interface:/ { print $2 }')
        [ -n "$iface" ] && ip=$(ipconfig getifaddr "$iface" 2>/dev/null || true)
        [ -z "$ip" ] && ip=$(ipconfig getifaddr en0 2>/dev/null || true)
    else
        ip=$(hostname -I 2>/dev/null | awk '{ print $1 }')
    fi
    echo "${ip:-localhost}"
}

# Host time zone as an IANA name, e.g. Europe/Tirane
get_timezone() {
    local tz=""
    if [ -L /etc/localtime ]; then
        tz=$(readlink /etc/localtime | sed -E 's|.*/zoneinfo/||')
    fi
    echo "${tz:-UTC}"
}

create_and_verify_directory() {
    local dir="$1"
    local dir_type="$2"

    if [ ! -d "$dir" ]; then
        echo "The directory \"$dir\" does not exist. Attempting to create..."
        if mkdir -p "$dir"; then
            log_success "Directory $dir created ✅"
        else
            log_error "Failed to create $dir_type directory at \"$dir\". Check permissions ❌"
        fi
    fi

    if [ ! -w "$dir" ] || [ ! -r "$dir" ]; then
        log_error "Directory \"$dir\" is not writable or readable. Check permissions ❌"
    fi
}

setup_directory_structure() {
    local media_dir="$1"

    create_and_verify_directory "$media_dir" "media"

    for subdir in "${MEDIA_SUBDIRS[@]}"; do
        create_and_verify_directory "$media_dir/$subdir" "media subdirectory"
    done
}

verify_user_permissions() {
    local username="$1"
    local directory="$2"

    if ! id -u "$username" &>/dev/null; then
        log_error "User \"$username\" doesn't exist!"
    fi

    if ! sudo -u "$username" test -w "$directory"; then
        log_error "User \"$username\" doesn't have write permissions to \"$directory\""
    fi
}

check_dependencies() {
    local missing_packages=()

    # Check for required commands and collect missing ones
    for pkg in "${REQUIRED_COMMANDS[@]}"; do
        if ! command -v "$pkg" &> /dev/null; then
            missing_packages+=("$pkg")
        else
            log_success "$pkg exists ✅"
        fi
    done

    # If there are missing packages, offer to install them
    if [ ${#missing_packages[@]} -gt 0 ]; then
        log_warning "Missing required packages: ${missing_packages[*]}"
        read -p "Would you like to install the missing packages? (y/N) [Default = n]: " install_deps
        install_deps=${install_deps:-"n"}

        if [ "$(lower "${install_deps}")" = "y" ]; then
            echo "Installing missing packages..."
            if [ "$IS_MACOS" = "1" ]; then
                command -v brew &>/dev/null || log_error "Homebrew is required to install packages on macOS. Get it at https://brew.sh"
                brew install "${missing_packages[@]}" || log_error "Failed to install missing packages. Please install them manually: ${missing_packages[*]}"
            elif ! sudo apt update && sudo apt install -y "${missing_packages[@]}"; then
                log_error "Failed to install missing packages. Please install them manually: ${missing_packages[*]}"
            fi
            log_success "Successfully installed missing packages ✅"
        else
            log_error "Please install the required packages manually: ${missing_packages[*]}"
        fi
    fi

    # macOS has its own Docker setup (OrbStack)
    if [ "$IS_MACOS" = "1" ]; then
        check_docker_macos
        return 0
    fi

    # Check Docker and Docker Compose
    if command -v docker &> /dev/null; then
        # Check if Docker is installed via snap
        if [[ $(which docker) == "/snap/bin/docker" ]]; then
            log_error "Docker is installed via snap. YAMS requires the official Docker installation from docker.com. Please remove snap Docker and install Docker from https://docs.docker.com/engine/install/ or install docker using YAMS"
        fi
        log_success "docker exists ✅"
    fi

    if docker compose version &> /dev/null; then
        log_success "docker compose exists ✅"
        return 0
    fi

    log_warning "⚠️  Docker/Docker Compose not found! ⚠️"
    read -p "Install Docker and Docker Compose? Only works on Debian/Ubuntu (y/N) [Default = n]: " install_docker
    install_docker=${install_docker:-"n"}

    if [ "$(lower "${install_docker}")" = "y" ]; then
        bash ./docker.sh
    else
        log_error "Please install Docker and Docker Compose first"
    fi
}

# macOS: Docker runs inside a VM. YAMS prefers OrbStack; Docker Desktop and Colima still work if you choose them.
check_docker_macos() {
    local orbstack_app="/Applications/OrbStack.app"

    if [ ! -d "$orbstack_app" ] && [ ! -d "$HOME/Applications/OrbStack.app" ]; then
        log_warning "OrbStack isn't installed."
        log_info "YAMS on macOS runs on OrbStack (light, fast, free for personal use): https://orbstack.dev"
        read -p "Install OrbStack with Homebrew now? (Y/n) [Default = y]: " install_orbstack
        install_orbstack=${install_orbstack:-"y"}
        if [ "$(lower "$install_orbstack")" = "y" ]; then
            command -v brew &>/dev/null || log_error "Homebrew is required for this. Install it from https://brew.sh and run this script again"
            brew install --cask orbstack || log_error "Failed to install OrbStack"
            hash -r
        else
            command -v docker &>/dev/null || log_error "Install OrbStack (https://orbstack.dev) or another Docker runtime, then run this script again"
            log_warning "Continuing with your current Docker runtime."
        fi
    fi

    # Start OrbStack and point the docker CLI at it (another runtime such as Colima may own the current context)
    if [ -d "$orbstack_app" ] || [ -d "$HOME/Applications/OrbStack.app" ]; then
        export PATH="$HOME/.orbstack/bin:$PATH"
        if command -v orb &>/dev/null; then
            orb start &>/dev/null || open -a OrbStack || true
        else
            open -a OrbStack || true
        fi
        log_info "Waiting for OrbStack (finish its first-run window if it shows one)..."
        local waited=0
        until docker context inspect orbstack &>/dev/null; do
            sleep 3; waited=$((waited + 3))
            [ $waited -ge 180 ] && log_error "OrbStack didn't finish starting. Open it, complete setup, and run this script again"
        done
        docker context use orbstack &>/dev/null || log_warning "Couldn't switch the docker context to OrbStack"
        log_success "Using OrbStack ✅"
    fi

    command -v docker &>/dev/null || log_error "The docker command isn't available. Open OrbStack once, then run this script again"

    if ! docker compose version &>/dev/null; then
        log_error "\"docker compose\" isn't available. Open OrbStack once (it installs Docker Compose) and run this script again"
    fi
    log_success "docker compose exists ✅"

    local waited=0
    until docker info &>/dev/null; do
        sleep 3; waited=$((waited + 3))
        [ $waited -ge 180 ] && log_error "Docker isn't responding. Make sure OrbStack is running and run this script again"
    done
    log_success "docker is running ✅"
}

# macOS: install and start the native Jellyfin app
install_native_jellyfin() {
    if [ ! -d "/Applications/Jellyfin.app" ] && [ ! -d "$HOME/Applications/Jellyfin.app" ]; then
        log_info "Installing the native Jellyfin app..."
        command -v brew &>/dev/null || log_error "Homebrew is required to install Jellyfin. Install it from https://brew.sh, or get Jellyfin from https://jellyfin.org/downloads/macos"
        brew install --cask jellyfin || log_error "Failed to install Jellyfin"
    fi
    open -a Jellyfin || log_warning "Couldn't start Jellyfin. Open it from Applications."
    log_success "Native Jellyfin is installed ✅"
}

native_jellyfin_instructions() {
    log_info "========================================================"
    log_warning "Finish setting up native Jellyfin (http://localhost:8096):"
    log_info "1. Add your libraries using the paths on your Mac (not /data/...):"
    log_info "     TV shows: $media_directory/tvshows"
    log_info "     Movies:   $media_directory/movies"
    log_info "     Music:    $media_directory/music"
    log_info "2. Turn on hardware transcoding: Dashboard > Playback > Transcoding >"
    log_info "     Hardware acceleration: Apple VideoToolbox"
    log_info "3. Start it at login: System Settings > General > Login Items > add Jellyfin"
    log_info "4. In Sonarr/Radarr (Settings > Connect > Emby / Jellyfin), use host"
    log_info "     host.docker.internal and port 8096"
    log_info "Jellyfin isn't managed by the yams command or Watchtower. Update it with:"
    log_info "     brew upgrade --cask jellyfin"
    log_info "========================================================"
}

# macOS: adjust the compose file for Docker running in a VM
apply_macos_compose_tweaks() {
    local filename="$1"
    local env_file="$2"
    local tz
    tz=$(get_timezone)

    log_info "Applying macOS tweaks (time zone $tz)..."
    # Bind-mounting /etc/localtime from macOS doesn't work reliably in Docker's VM; pass TZ instead
    sed_inplace -e '/\/etc\/localtime:\/etc\/localtime:ro/d' \
                -e '/- TZ=America\/Montevideo/d' "$filename"
    awk '{ print } /- PUID=\$\{PUID\}/ { match($0, /^ */); printf "%s- TZ=${TZ}\n", substr($0, 1, RLENGTH) }' \
        "$filename" > "$filename.tmp" && mv "$filename.tmp" "$filename"
    printf '\n# Time zone for the containers (macOS)\nTZ=%s\n' "$tz" >> "$env_file"

    # Native Jellyfin: drop the media server container (it's the first service in the compose file)
    if [ "$native_media_service" = "y" ]; then
        awk 'BEGIN { skip = 0 }
             /^  # .* is used to serve your media to the client devices/ { skip = 1 }
             skip && /^  # qBitorrent/ { skip = 0 }
             !skip { print }' "$filename" > "$filename.tmp" && mv "$filename.tmp" "$filename"
    fi

    # Host networking doesn't expose Plex to your network on macOS; publish its port instead
    if [ "$media_service" == "plex" ]; then
        sed_inplace -e 's|^\( *\)network_mode: host # plex|\1#network_mode: host # plex|' \
                    -e 's|^\( *\)#ports: # plex|\1ports: # plex|' \
                    -e 's|#- 8096:8096 # plex|- 32400:32400 # plex|' \
                    -e 's|- 8096:8096 # plex|- 32400:32400 # plex|' "$filename"
    fi
}

configure_media_service() {
    echo
    echo
    echo
    log_info "Time to choose your media service."
    log_info "Your media service is responsible for serving your files to your network."
    log_info "Supported media services:"
    log_info "- jellyfin (recommended, easier)"
    log_info "- emby"
    log_info "- plex (advanced, always online)"

    read -p "Choose your media service [$DEFAULT_MEDIA_SERVICE]: " media_service
    media_service=${media_service:-$DEFAULT_MEDIA_SERVICE}
    media_service=$(echo "$media_service" | awk '{print tolower($0)}')

    if [[ ! " ${SUPPORTED_MEDIA_SERVICES[@]} " =~ " ${media_service} " ]]; then
        log_error "\"$media_service\" is not supported by YAMS"
    fi

    # Set media service port
    if [ "$media_service" == "plex" ]; then
        media_service_port=32400
    else
        media_service_port=8096
    fi

    echo
    log_success "YAMS will install \"$media_service\" on port \"$media_service_port\""

    # macOS: Jellyfin can run as the native app so it can use the Mac's hardware transcoder (VideoToolbox)
    native_media_service="n"
    if [ "$IS_MACOS" = "1" ] && [ "$media_service" == "jellyfin" ]; then
        echo
        log_info "On macOS, containers can't use the Mac's GPU, so Jellyfin in Docker can only transcode on the CPU."
        log_info "The native Jellyfin app can use hardware transcoding (VideoToolbox)."
        read -p "Use the native Jellyfin app instead of the container? (Y/n) [Default = y]: " native_media_service
        native_media_service=$(lower "${native_media_service:-y}")
        [ "$native_media_service" = "y" ] && log_success "YAMS will use the native Jellyfin app on port 8096"
    fi

    # Export for use in other functions
    export media_service media_service_port native_media_service
}

configure_vpn() {
    echo
    echo
    echo
    log_info "Time to set up the VPN."
    log_info "Supported VPN providers: https://yams.media/advanced/vpn"

    read -p "Configure VPN? (Y/n) [Default = y]: " setup_vpn
    setup_vpn=${setup_vpn:-"y"}

    is_protonvpn_free_tier="n"
    enable_port_forwarding="n"

    if [ "$(lower "${setup_vpn}")" != "y" ]; then
        export setup_vpn="n"
        export enable_port_forwarding="n"
        export is_protonvpn_free_tier="n"
        return 0
    fi

    read -p "VPN service? (with spaces) [$DEFAULT_VPN_SERVICE]: " vpn_service
    vpn_service=${vpn_service:-$DEFAULT_VPN_SERVICE}

# Clear screen and show dramatic warning
    printf "\033c"

    cat << "EOF"


██╗    ██╗ █████╗ ██████╗ ███╗   ██╗██╗███╗   ██╗ ██████╗
██║    ██║██╔══██╗██╔══██╗████╗  ██║██║████╗  ██║██╔════╝
██║ █╗ ██║███████║██████╔╝██╔██╗ ██║██║██╔██╗ ██║██║  ███╗
██║███╗██║██╔══██║██╔══██╗██║╚██╗██║██║██║╚██╗██║██║   ██║
╚███╔███╔╝██║  ██║██║  ██║██║ ╚████║██║██║ ╚████║╚██████╔╝
 ╚══╝╚══╝ ╚═╝  ╚═╝╚═╝  ╚═╝╚═╝  ╚═══╝╚═╝╚═╝  ╚═══╝ ╚═════╝


EOF
    log_warning "READ THIS EXTREMELY CAREFULLY"
    log_warning "YOU MUST READ YOUR VPN DOCUMENTATION!"
    echo
    log_info "Most VPN setup failures happen because users don't read the documentation"
    log_info "for their specific VPN provider. Each VPN has different requirements!"
    echo
    log_warning "YOUR VPN DOCUMENTATION IS HERE:"
    echo "https://github.com/qdm12/gluetun-wiki/blob/main/setup/providers/${vpn_service// /-}.md"
    echo

    if [ "$vpn_service" = "protonvpn" ]; then
       log_warning "DO NOT USE YOUR PROTON ACCOUNT USERNAME AND PASSWORD. REFER TO THE DOCUMENTATION ABOVE TO OBTAIN THE CORRECT VPN USERNAME AND PASSWORD."
       echo

       read -p "Are you using a free ProtonVPN account? (y/N) [Default = n]: " reply
       is_protonvpn_free_tier="${reply:-n}"
       is_protonvpn_free_tier="$(lower "${is_protonvpn_free_tier}")"

       if [ "$is_protonvpn_free_tier" = "y" ]; then
           log_warning "⚠️ ProtonVPN Free Tier Users: If you plan to use a free ProtonVPN account, please be aware that port forwarding is not supported. See our ProtonVPN Free Tier guide here: https://yams.media/advanced/vpn/#protonvpn-free-tier for more details."
           echo
       fi
    fi

    export is_protonvpn_free_tier

    log_info "The next steps WILL FAIL if you don't follow the documentation correctly."
    read -p "Press ENTER after you've READ the VPN documentation to continue..." -r

    echo
    if [ "$vpn_service" = "mullvad" ]; then
       log_warning "Mullvad is removing OpenVPN support on January 15, 2026."
       log_warning "If you plan to use Mullvad, you MUST migrate to WireGuard after installation."
       log_warning "Read more: https://mullvad.net/en/blog/removing-openvpn-15th-january-2026"
       log_warning "WireGuard setup instructions: https://yams.media/advanced/wireguard/"
       echo
    fi

    read -p "VPN username (without spaces): " vpn_user
    [ -z "$vpn_user" ] && log_error "VPN username cannot be empty"

    # Port forwarding configuration
    if [ "$is_protonvpn_free_tier" = "y" ]; then
        log_warning "Port forwarding is automatically disabled for ProtonVPN Free Tier accounts"
        enable_port_forwarding="n"
    else
        echo
        log_info "Port forwarding allows for better connectivity in certain applications."
        log_info "However, not all VPN providers support this feature."
        log_info "Please check your VPN provider's documentation to see if they support port forwarding."
        read -p "Enable port forwarding? (y/N) [Default = n]: " user_enable_port_forwarding
        enable_port_forwarding=${user_enable_port_forwarding:-"n"}
    fi

    # Handle special cases for VPN providers
    if [ "$vpn_service" = "protonvpn" ] && [ "$(lower "${enable_port_forwarding}")" = "y" ] && [ "$is_protonvpn_free_tier" != "y" ] && [[ ! "$vpn_user" =~ \+pmp$ ]]; then
        vpn_user="${vpn_user}+pmp"
        log_info "Added +pmp suffix to username for ProtonVPN port forwarding"
    fi

    # Handle password input based on VPN service
    if [ "$vpn_service" = "mullvad" ]; then
        vpn_password="$vpn_user"
        log_info "Using Mullvad username as password"
    else
        # Use hidden input for password
        unset vpn_password
        charcount=0
        prompt="VPN password: "
        while IFS= read -p "$prompt" -r -s -n 1 char; do
            if [[ $char == $'\0' ]]; then
                break
            fi
            if [[ $char == $'\177' ]]; then
                if [ $charcount -gt 0 ]; then
                    charcount=$((charcount-1))
                    prompt=$'\b \b'
                    vpn_password="${vpn_password%?}"
                else
                    prompt=''
                fi
            else
                charcount=$((charcount+1))
                prompt='*'
                vpn_password+="$char"
            fi
        done
        echo

        [ -z "$vpn_password" ] && log_error "VPN password cannot be empty"
    fi

    # Export for use in other functions
    export vpn_service vpn_user vpn_password setup_vpn enable_port_forwarding
}

running_services_location() {
    local host_ip
    host_ip=$(get_host_ip)

    # Parallel lists instead of an associative array (bash 3.2 on macOS has none)
    local names=("qBittorrent" "SABnzbd" "Radarr" "Sonarr" "Lidarr" "Prowlarr" "Bazarr" "$media_service" "Portainer")
    local ports=("8081" "8080" "7878" "8989" "8686" "9696" "6767" "$media_service_port" "9000")

    echo -e "Service URLs:"
    local i
    for i in "${!names[@]}"; do
        if [ "${names[$i]}" = "plex" ]; then
            echo "${names[$i]}: http://$host_ip:${ports[$i]}/web"
        else
            echo "${names[$i]}: http://$host_ip:${ports[$i]}/"
        fi
    done
}

get_user_info() {
    read -p "User to own the media server files? [$USER]: " username
    username=${username:-$USER}

    if id -u "$username" &>/dev/null; then
        puid=$(id -u "$username")
        pgid=$(id -g "$username")
    else
        log_error "User \"$username\" doesn't exist!"
    fi

    export username puid pgid
}

get_installation_paths() {
    read -p "Installation directory? [$DEFAULT_INSTALL_DIR]: " install_directory
    install_directory=${install_directory:-$DEFAULT_INSTALL_DIR}
    create_and_verify_directory "$install_directory" "installation"

    read -p "Media directory? [$DEFAULT_MEDIA_DIR]: " media_directory
    media_directory=${media_directory:-$DEFAULT_MEDIA_DIR}

    read -p "Are you sure your media directory is \"$media_directory\"? (y/N) [Default = n]: " media_directory_correct
    media_directory_correct=${media_directory_correct:-"n"}

    if [ "$(lower "${media_directory_correct}")" != "y" ]; then
        log_error "Media directory is not correct. Please fix it and run the script again ❌"
    fi

    setup_directory_structure "$media_directory"
    verify_user_permissions "$username" "$media_directory"

    export install_directory media_directory
}

copy_configuration_files() {
    local sources=("docker-compose.example.yaml" ".env.example" "docker-compose.custom.yaml")
    local targets=("docker-compose.yaml" ".env" "docker-compose.custom.yaml")

    local i
    for i in "${!sources[@]}"; do
        local src="${sources[$i]}"
        local dest="$install_directory/${targets[$i]}"
        echo
        log_info "Copying $src to $dest..."

        if cp "$src" "$dest"; then
            log_success "$src copied successfully ✅"
        else
            log_error "Failed to copy $src to $dest. Check permissions ❌"
        fi
    done
}

update_configuration_files() {
    local filename="$install_directory/docker-compose.yaml"
    local env_file="$install_directory/.env"
    local yams_script="yams"

    # Update .env file
    log_info "Updating environment configuration..."
    sed_inplace -e "s|<your_PUID>|$puid|g" \
           -e "s|<your_PGID>|$pgid|g" \
           -e "s|<media_directory>|$media_directory|g" \
           -e "s|<media_service>|$media_service|g" \
           -e "s|<install_directory>|$install_directory|g" \
           -e "s|vpn_enabled|$setup_vpn|g" "$env_file" || \
        log_error "Failed to update .env file"

    # Update VPN configuration in .env file
if [ "$(lower "${setup_vpn}")" == "y" ]; then
sed_inplace -e "s|^VPN_ENABLED=.*|VPN_ENABLED=y|" \
        -e "s|^VPN_SERVICE=.*|VPN_SERVICE=$vpn_service|" \
        -e "s|^VPN_USER=.*|VPN_USER=$vpn_user|" \
        -e "s|^VPN_PASSWORD=.*|VPN_PASSWORD=$vpn_password|" "$env_file" || \
        log_error "Failed to update VPN configuration in .env"
else
sed_inplace -e "s|^VPN_ENABLED=.*|VPN_ENABLED=n|" "$env_file" || \
        log_error "Failed to update VPN configuration in .env"
fi

    # Update docker-compose.yaml
    log_info "Updating docker-compose configuration..."
    sed_inplace "s|<media_service>|$media_service|g" "$filename" || \
        log_error "Failed to update docker-compose.yaml"

    # Configure Plex-specific settings
    if [ "$media_service" == "plex" ]; then
        log_info "Configuring Plex-specific settings..."
        sed_inplace -e 's|#network_mode: host # plex|network_mode: host # plex|g' \
               -e 's|ports: # plex|#ports: # plex|g' \
               -e 's|- 8096:8096 # plex|#- 8096:8096 # plex|g' "$filename" || \
            log_error "Failed to configure Plex settings"
    fi

    # Configure VPN settings if enabled
    if [ "$(lower "${setup_vpn}")" == "y" ]; then
        log_info "Configuring VPN settings..."

        local port_forward_settings="off"
        if [ "$(lower "${enable_port_forwarding}")" = "y" ] && [ "$(lower "${is_protonvpn_free_tier}")" != "y" ]; then
            port_forward_settings="on"
        fi

        sed_inplace -e "s|vpn_service|$vpn_service|g" \
               -e "s|vpn_user|$vpn_user|g" \
               -e "s|vpn_password|$vpn_password|g" \
               -e "/PORT_FORWARD_ONLY=/s/=on/=$port_forward_settings/" \
               -e "/VPN_PORT_FORWARDING=/s/=on/=$port_forward_settings/" \
               -e "/VPN_PORT_FORWARDING=/ { s/^ *VPN_PORT_FORWARDING=.*/$( [ "$(lower "${is_protonvpn_free_tier}")" = "y" ] && echo "#" )VPN_PORT_FORWARDING=$port_forward_settings # ProtonVPN Free Tier does not support port forwarding/ }" \
               -e 's|#network_mode: "service:gluetun"|network_mode: "service:gluetun"|g' \
               -e 's|ports: # qbittorrent|#ports: # qbittorrent|g' \
               -e 's|ports: # sabnzbd|#ports: # sabnzbd|g' \
               -e 's|- 8081:8081 # qbittorrent|#- 8081:8081 # qbittorrent|g' \
               -e 's|- 8080:8080 # sabnzbd|#- 8080:8080 # sabnzbd|g' \
               -e 's|#- 8080:8080/tcp # gluetun|- 8080:8080/tcp # gluetun|g' \
               -e 's|#- 8081:8081/tcp # gluetun|- 8081:8081/tcp # gluetun|g' "$filename" || \
            log_error "Failed to configure VPN settings"

        if [ "$(lower "${is_protonvpn_free_tier}")" = "y" ]; then
            awk '{ print } /FIREWALL_OUTBOUND_SUBNETS=/ { print "      - FREE_ONLY=true" }' "$filename" > "$filename.tmp" && mv "$filename.tmp" "$filename"
        fi
    fi

    if [ "$IS_MACOS" = "1" ]; then
        apply_macos_compose_tweaks "$filename" "$env_file"
    fi

    # Update YAMS CLI script
    log_info "Updating YAMS CLI configuration..."
    sed_inplace -e "s|<filename>|$filename|g" \
           -e "s|<custom_file_filename>|$install_directory/docker-compose.custom.yaml|g" \
           -e "s|<install_directory>|$install_directory|g" "$yams_script" || \
        log_error "Failed to update YAMS CLI script"
}

install_cli() {
    echo
    log_info "Installing YAMS CLI..."
    sudo mkdir -p /usr/local/bin
    if sudo cp yams /usr/local/bin/yams && sudo chmod +x /usr/local/bin/yams; then
        log_success "YAMS CLI installed successfully ✅"
    else
        log_error "Failed to install YAMS CLI. Check permissions ❌"
    fi
}

set_permissions() {
    local dirs=("$media_directory" "$install_directory" "$install_directory/config")

    for dir in "${dirs[@]}"; do
        log_info "Setting permissions for $dir..."
        if [ ! -d "$dir" ]; then
            mkdir -p "$dir" || log_error "Failed to create directory $dir"
        fi

        if sudo chown -R "$puid:$pgid" "$dir"; then
            log_success "Permissions set successfully for $dir ✅"
        else
            log_error "Failed to set permissions for $dir ❌"
        fi
    done
}

# Prevent running as root
if [[ "$EUID" = 0 ]]; then
    log_error "YAMS must run without sudo! Please run with regular permissions"
fi

# Check all dependencies
log_info "Checking prerequisites..."
check_dependencies

# Get user information
get_user_info

# Get installation paths
get_installation_paths

# Configure services
configure_media_service
configure_vpn

log_info "Configuring the docker-compose file for user \"$username\" in \"$install_directory\"..."

# Copy and update configuration files
copy_configuration_files
update_configuration_files

log_success "Everything installed correctly! 🎉"

# Start services
log_info "Starting YAMS services..."
log_info "This may take a while..."

if ! docker compose -f "$install_directory/docker-compose.yaml" up -d; then
    log_error "Failed to start YAMS services"
fi

if [ "${native_media_service:-n}" = "y" ]; then
    install_native_jellyfin
fi

# Install CLI and set permissions
echo
log_info "We need your sudo password to install the YAMS CLI and configure permissions..."
install_cli
set_permissions

printf "\033c"

cat << "EOF"
========================================================
     _____          ___           ___           ___
    /  /::\        /  /\         /__/\         /  /\
   /  /:/\:\      /  /::\        \  \:\       /  /:/_
  /  /:/  \:\    /  /:/\:\        \  \:\     /  /:/ /\
 /__/:/ \__\:|  /  /:/  \:\   _____\__\:\   /  /:/ /:/_
 \  \:\ /  /:/ /__/:/ \__\:\ /__/::::::::\ /__/:/ /:/ /\\
  \  \:\  /:/  \  \:\ /  /:/ \  \:\~~\~~\/ \  \:\/:/ /:/
   \  \:\/:/    \  \:\  /:/   \  \:\  ~~~   \  \::/ /:/
    \  \::/      \  \:\/:/     \  \:\        \  \:\/:/
     \__\/        \  \::/       \  \:\        \  \::/
                   \__\/         \__\/         \__\/
========================================================
EOF

log_success "All done!✅  Enjoy YAMS!"
log_info "You can check the installation in $install_directory"
log_info "========================================================"
log_info "Everything should be running now! To check everything running, go to:"
echo

running_services_location

echo
log_info "You might need to wait for a couple of minutes while everything gets up and running"
echo
log_info "All the service locations are also saved in ~/yams_services.txt"
running_services_location > ~/yams_services.txt

log_info "========================================================"
echo
if [ "${native_media_service:-n}" = "y" ]; then
    native_jellyfin_instructions
    echo
fi

log_info "To configure YAMS, check the documentation at"
log_info "https://yams.media/config"
echo
log_info "========================================================"

exit 0
