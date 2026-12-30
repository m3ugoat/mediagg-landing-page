#!/bin/sh
# The installer of one Mediagg server, for macOS and Linux: sets up Docker where it is missing, starts the server and
# gives its address. Run again, it is the update: it asks nothing and keeps everything.
#
#   curl -fsSL <where it is served> | sh
#   … | sh -s -- --location PATH    the folder or drive for media, unasked; the server's own folder is made in it
#   … | sh -s -- --port N           the port to serve on (7979, or the next one free)
#   … | sh -s -- --docker           on a Mac: Docker as it is here, not Mediagg's own engine
#   … | sh -s -- --dry-run          says what it would do, and changes nothing
#   … | sh -s -- --status | --stop | --start | --uninstall [--yes]
#
# MEDIAGG_IMAGE: another image. MEDIAGG_NO_PULL=1: the image is here already. MEDIAGG_NAME: another name for the
# container and its folder, so that two run side by side.
#
# Made of installer/src/*.sh by installer/build.sh: change those, not the file it makes. Everything is a function
# until the last line, so a download cut short runs nothing.
set -eu


# ---------------------------------------------------------------- which server
# What only Full does is in 70-full.sh.
PRODUCT="Mediagg Server"
EDITION=full
FOLDER=MediaggServer
OWN_NAME=mediagg-server-full
EARLIER_NAME=mediagg-manager
NAME="${MEDIAGG_NAME:-$OWN_NAME}"
IMAGE="${MEDIAGG_IMAGE:-ghcr.io/m3ugoat/mediagg-server-full@sha256:c5cfeba676c69d8470695d327ce097c25eb43fcf8e1a775aaf94bb556bbdc5e0}"
OWNER_COMMAND="mediagg-server-full owner"
LOCATION_USE="can use"
LOCATION_LABEL="Location"
REMOVED_WITH_IT="the services it set up, and all their settings, accounts and paired devices"
# Mediagg's engine on a Mac, as it is made: v1's size for a dozen services. A smaller one is raised (engine_raise).
ENGINE_CPUS=4
ENGINE_MEMORY=4
ENGINE_DISK=100
# The services with a website, and the port its door is tried at first. A service with a door has no port of its own on
# the computer, so the door takes it; a media server keeps its own for its apps, and its door is 10000 above.
# Emby's own is Jellyfin's 8096, or the next.
DOORS="sonarr=8989 radarr=7878 lidarr=8686 prowlarr=9696 qbittorrent=8080 seerr=5055 bazarr=6767 cleanuparr=11011 hearr=8282
    jellyfin=18096 emby=18097 navidrome=14533 audiobookshelf=23378"
# The ports the services publish themselves (Service.kt), so never a door's: Jellyfin and Emby, Plex, Navidrome,
# Audiobookshelf, FlareSolverr, and Hearr's backend.
SERVICE_PORTS="8096 8097 32400 4533 13378 8191 8484"
# The first Docker that mounts one folder of a volume, as each service is given its settings.
DOCKER_OLDEST=26
# ---------------------------------------------------------------- the terminal
# On a terminal, a step that takes a while is drawn as it runs — a breathing star, its text and the time so far,
# "✻ Setting up Mediagg's engine… 0:42" — and replaced by "✔ Mediagg's engine is ready · 0:58" when it ends.
# Anywhere else (a log, CI, test-install.sh) the output is the plain one, byte for byte: "… done".
# Colour unless NO_COLOR; ASCII glyphs where the locale is not UTF-8.
fancy=false
if [ -t 1 ] && [ "${TERM:-}" != dumb ]; then fancy=true; fi
utf8=false
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *[Uu][Tt][Ff]-8* | *[Uu][Tt][Ff]8*) utf8=true ;; esac
c_accent="" c_dim="" c_green="" c_red="" c_bold="" c_off=""
if [ "$fancy" = true ] && [ -z "${NO_COLOR:-}" ]; then
    c_accent="$(printf '\033[36m')" c_dim="$(printf '\033[2m')" c_green="$(printf '\033[32m')"
    c_red="$(printf '\033[31m')" c_bold="$(printf '\033[1m')" c_off="$(printf '\033[0m')"
fi
if [ "$utf8" = true ]; then
    g_frames="· ✢ ✳ ✶ ✻ ✽ ✻ ✶ ✳ ✢" g_ok="✔" g_fail="✘" g_ask="?"
else
    g_frames='- \ | /' g_ok="[ok]" g_fail="[x]" g_ask="?"
fi
step_open=false
step_text=""
step_ready=""
step_started=0
ticker=""
# m:ss since the step started.
step_elapsed() {
    e=$(($(date +%s) - step_started))
    printf '%d:%02d' $((e / 60)) $((e % 60))
}
ticker_start() {
    [ "$fancy" = true ] || return 0
    printf '\033[?25l'
    (
        trap 'exit 0' TERM INT
        set -f
        while :; do
            for frame in $g_frames; do
                printf '\r\033[K%s%s%s %s %s%s%s' "$c_accent" "$frame" "$c_off" "$step_text" "$c_dim" "$(step_elapsed)" "$c_off"
                sleep 0.12 2>/dev/null || sleep 1
            done
        done
    ) &
    ticker=$!
}
ticker_stop() {
    if [ -n "$ticker" ]; then
        kill "$ticker" 2>/dev/null || true
        wait "$ticker" 2>/dev/null || true
        ticker=""
        printf '\r\033[K\033[?25h'
    fi
}
# step TEXT [READY]: READY is what the line says once it is done ("Mediagg's engine is ready").
step() {
    step_text="$1"
    step_ready="${2:-$1}"
    step_open=true
    step_started="$(date +%s)"
    if [ "$fancy" = true ]; then
        # A password sudo would ask for mid-step is asked first, before anything is drawn over it.
        if [ -n "${SUDO:-}" ] && ! sudo -n true 2>/dev/null; then sudo -v 2>/dev/null </dev/tty || true; fi
        ticker_start
    else
        printf '%s ' "$1"
    fi
}
step_done() {
    if [ "$fancy" = true ]; then
        ticker_stop
        printf '%s%s%s %s %s· %s%s\n' "$c_green" "$g_ok" "$c_off" "$step_ready" "$c_dim" "$(step_elapsed)" "$c_off"
    else
        printf 'done\n'
    fi
    step_open=false
}
# Something to say while a step is drawn: the step's line is cleared, the words said, and the step drawn again.
step_pause() { if [ -n "$ticker" ]; then ticker_stop; return 0; fi; return 1; }
say() {
    if step_pause; then
        say_line "$*"
        ticker_start
    else
        say_line "$*"
    fi
}
# Bold on a terminal, plain words anywhere else (a pipe, a file, a log).
say_line() {
    if [ "$fancy" = true ]; then printf '\033[1m%s\033[0m\n' "$1"; else printf '%s\n' "$1"; fi
}
fail() {
    if [ "$fancy" = true ] && [ "$step_open" = true ]; then
        ticker_stop
        printf '%s%s%s %s\n' "$c_red" "$g_fail" "$c_off" "$step_text"
    elif [ "$step_open" = true ]; then
        printf '\n'
    fi
    step_open=false
    printf '\033[31m%s\033[0m\n' "$*" >&2
    exit 1
}
# Never a spinner left running, the cursor hidden or typing unseen: on any way out.
typing_hidden=false
# What undoes a step half done, while there is one.
undo=""
leave() {
    ticker_stop
    if [ "$typing_hidden" = true ]; then stty echo </dev/tty 2>/dev/null || true; typing_hidden=false; fi
    if [ -n "$undo" ]; then undoing="$undo" undo=""; "$undoing"; fi
}
trap leave EXIT
trap 'leave; exit 130' INT
trap 'leave; exit 143' TERM
# A question, to the terminal: "? " before it on a terminal that draws.
question() {
    if [ "$fancy" = true ]; then
        printf '%s%s%s %s%s%s\n' "$c_bold$c_accent" "$g_ask" "$c_off" "$c_bold" "$1" "$c_off"
    else
        printf '\033[1m%s\033[0m\n' "$1"
    fi
}
# A path, with the home folder as ~.
tilde() { case "$1" in "$HOME") printf '~' ;; "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;; *) printf '%s' "$1" ;; esac; }
# A `docker run` as it would be made, quoted to paste: --dry-run's output.
show() {
    printf '%s' "$1"
    shift
    for word in "$@"; do
        case "$word" in
            *[!A-Za-z0-9_./:=,@%+-]* | "") printf " '%s'" "$(printf '%s' "$word" | sed "s/'/'\\\\''/g")" ;;
            *) printf ' %s' "$word" ;;
        esac
    done
    printf '\n'
}

# Under `curl | sh` standard input is the script, so answers come from the terminal itself.
terminal() { (: </dev/tty) 2>/dev/null; }
ask() { # question: yes or no
    printf '%s [y/N] ' "$1" >/dev/tty
    read -r answer </dev/tty || answer=""
    case "$answer" in [Yy] | [Yy][Ee][Ss]) return 0 ;; *) return 1 ;; esac
}
ask_line() { # label default: the answer in $answer
    printf '%s [%s]: ' "$1" "$2" >/dev/tty
    read -r answer </dev/tty || answer=""
    if [ -z "$answer" ]; then answer="$2"; fi
}
ask_secret() { # label: the answer in $answer
    printf '%s: ' "$1" >/dev/tty
    typing_hidden=true
    stty -echo </dev/tty 2>/dev/null || true
    IFS= read -r answer </dev/tty || answer=""
    stty echo </dev/tty 2>/dev/null || true
    typing_hidden=false
    printf '\n' >/dev/tty
}

read_path() {
    if command -v bash >/dev/null 2>&1; then
        answer_file="$(mktemp)"
        bash -c 'read -e -r -p "$1" a && printf %s "$a" >"$2"' _ "$1" "$answer_file" 2>/dev/null </dev/tty >/dev/tty 2>/dev/tty || true
        answer="$(cat "$answer_file" 2>/dev/null || true)"
        rm -f "$answer_file"
    else
        printf '%s' "$1" 2>/dev/null >/dev/tty
        read -r answer 2>/dev/null </dev/tty || answer=""
    fi
    printf '%s' "$answer"
}

# ---------------------------------------------------------------- this computer
# A container cannot see the computer's own addresses, name or time zone: they are found here and handed in.
# MEDIAGG_OS is for test.sh: Linux's ways on a Mac.
computer_os() {
    case "${MEDIAGG_OS:-$(uname -s)}" in
        Darwin | macos) OS=macos ;;
        Linux | linux) OS=linux ;;
        *) fail "$PRODUCT installs on macOS and Linux." ;;
    esac
    # Signed in from elsewhere, or no desktop: no folder picker and no browser to open.
    headless=false
    if [ -n "${SSH_CONNECTION:-}" ]; then headless=true; fi
    if [ "$OS" = linux ] && [ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then headless=true; fi
}
facts_macos() {
    zone="$(readlink /etc/localtime | sed 's#.*/zoneinfo/##')"
    # The interface the default route leaves by comes first: the address a phone is handed is the first one.
    primary="$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}')"
    addresses="$(for i in ${primary:+$primary} $(ifconfig -l); do ipconfig getifaddr "$i" 2>/dev/null || true; done)"
    computer="$(scutil --get ComputerName 2>/dev/null || hostname)"
    # Bonjour announces every Mac by this name; any computer or iPhone on the network resolves it.
    local_name="${MEDIAGG_LOCAL_NAME:-$(scutil --get LocalHostName 2>/dev/null || true)}"
    case "$local_name" in "" | *.local) ;; *) local_name="$local_name.local" ;; esac
}

facts_linux() {
    zone="$(timedatectl show -p Timezone --value 2>/dev/null || true)"
    if [ -z "$zone" ]; then zone="$(cat /etc/timezone 2>/dev/null || true)"; fi
    # Docker's own bridges are private addresses too, and no phone can reach them.
    # The default route's source address comes first: the address a phone is handed is the first one,
    # and interface order alone puts Wi-Fi ahead of a wired address on a bridge (a Proxmox vmbr0).
    primary="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "src") print $(i + 1)}')"
    addresses="$primary
$(ip -4 -o addr show scope global 2>/dev/null | awk '$2 !~ /^(docker|br-|veth|virbr|cni|flannel)/ {print $4}' | cut -d/ -f1)"
    computer="$(hostnamectl --pretty 2>/dev/null || true)"
    if [ -z "$computer" ]; then computer="$(hostname)"; fi
    # The name Avahi actually announces, from Avahi itself: it renames on a clash (raspberrypi-2.local).
    # None without Avahi running, and then nothing is promised.
    local_name="${MEDIAGG_LOCAL_NAME:-$(busctl --system call org.freedesktop.Avahi / org.freedesktop.Avahi.Server GetHostNameFqdn 2>/dev/null \
        | awk '{gsub(/"/, "", $2); print $2}' || true)}"
}

port_taken_macos() { lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1; }
port_taken_linux() { ss -Hltn "sport = :$1" 2>/dev/null | grep -q .; }
facts() {
    "facts_$OS"
    addresses="$(printf '%s\n' "$addresses" | grep . | awk '!seen[$0]++' | paste -sd, - || true)"
}
free_port() { # first: it, or the next one free, or let go of by an earlier server that is replaced
    p="$1"
    while case "${earlier_ports:-}" in *" $p "*) false ;; *) "port_taken_$OS" "$p" ;; esac; do p=$((p + 1)); done
    printf '%s' "$p"
}

canonical() {
    if [ -d "$1" ]; then (cd "$1" 2>/dev/null && pwd -P) || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi
}

absolute() {
    case "$1" in
        "~") path="$HOME" ;;
        "~/"*) path="$HOME/${1#"~/"}" ;;
        "" | /*) path="$1" ;;
        *) path="$PWD/$1" ;;
    esac
    if [ "$path" = / ]; then printf '/'; else printf '%s' "${path%/}"; fi
}

# For XML, and for a word of a shell script.
xml() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
quoted() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# A server's name at first: the computer's, with the product after it; a DNS-SD name is at most 63 bytes.
default_server_name() {
    name_suffix=" ($2)"
    name_base="$1"
    name_room=$((63 - $(printf '%s' "$name_suffix" | wc -c)))
    if [ "$(printf '%s' "$name_base" | wc -c)" -gt "$name_room" ] && command -v perl >/dev/null 2>&1; then
        name_base="$(printf '%s' "$name_base" | ROOM="$name_room" perl -CS -ne 'my $s = $_; my $b = $s; utf8::encode($b);
            while (length($b) > $ENV{ROOM}) { chop $s; $b = $s; utf8::encode($b) } $s =~ s/\s+$//; print $s')"
    fi
    printf '%s%s' "$name_base" "$name_suffix"
}

# ---------------------------------------------------------------- Docker
# Linux: Docker Engine, installed where it is missing; through sudo until the user's docker group takes effect.
# A Mac: Mediagg's own engine (40-engine.sh), or with --docker (or DOCKER_HOST set) the Docker that is here.
SUDO=""
DOCKER="docker"
RUNTIME=""
docker_which() {
    if [ "$OS" = linux ]; then
        RUNTIME=docker
        if [ "$(id -u)" = 0 ]; then
            if [ -n "${SUDO_USER:-}" ]; then fail "Run this as yourself, without sudo: it asks for sudo when it needs it."; fi
        else
            SUDO="sudo"
            if command -v docker >/dev/null 2>&1 && ! docker info >/dev/null 2>&1; then DOCKER="sudo docker"; fi
        fi
        return 0
    fi
    RUNTIME="$(kept engine)"
    if [ -z "$RUNTIME" ]; then
        RUNTIME=mediagg
        if [ "$docker_wanted" = true ] || { [ -n "${DOCKER_HOST:-}" ] && [ "$DOCKER_HOST" != "unix://$ENGINE_SOCKET" ]; }; then RUNTIME=docker; fi
    elif [ "$docker_wanted" = true ] && [ "$RUNTIME" = mediagg ]; then
        fail "$PRODUCT here runs on Mediagg's engine. To move it to Docker, uninstall it and install it again; your media is kept."
    fi
    if [ "$RUNTIME" = mediagg ]; then
        engine_docker_env
    else
        PATH="$PATH:/Applications/Docker.app/Contents/Resources/bin"
    fi
}
docker_ready() { # Docker answers when this returns
    case "$OS:$RUNTIME" in
        macos:mediagg) engine_ready ;;
        macos:*) start_docker_macos ;;
        *) install_docker_linux; start_docker_linux ;;
    esac
}
# Docker Desktop does not start at sign-in by itself; with it up, the container is back (unless-stopped).
docker_desktop_login() {
    if [ "$OS:$RUNTIME" != macos:docker ] || [ -n "${DOCKER_HOST:-}" ] || [ ! -d /Applications/Docker.app ]; then return 0; fi
    launch_agent "app.mediagg.$NAME.login" false /usr/bin/open -g -j -a Docker
}
start_docker_macos() {
    command -v docker >/dev/null 2>&1 || fail "Docker is not on this Mac. Install Docker Desktop, or run this without --docker to use Mediagg's own engine."
    if docker info >/dev/null 2>&1; then return 0; fi
    if [ -n "${DOCKER_HOST:-}" ]; then fail "The Docker at $DOCKER_HOST does not answer."; fi
    step "Starting Docker Desktop…" "Docker Desktop is running"
    open -a Docker
    i=0
    until docker info >/dev/null 2>&1; do
        i=$((i + 1))
        [ "$i" -gt 90 ] && fail "Docker Desktop did not start. Open it once from Applications, then run this again."
        sleep 2
    done
    step_done
}
install_docker_linux() {
    if command -v docker >/dev/null 2>&1; then return 0; fi
    if [ -n "$SUDO" ]; then say "Docker is not on this computer. Installing it needs your password for sudo."; sudo -v 2>/dev/null </dev/tty || true; fi
    step "Installing Docker…" "Installed Docker"
    # Its own output is pages of versions and advice; kept, and shown only if it fails.
    log="$(mktemp)"
    if ! curl -fsSL https://get.docker.com | $SUDO sh >"$log" 2>&1; then
        tail -20 "$log" >&2
        fail "Docker's install script failed (all of its output: $log)."
    fi
    step_done
    rm -f "$log"
    if [ -n "$SUDO" ]; then
        $SUDO usermod -aG docker "$(id -un)"
        DOCKER="sudo docker"
    fi
}
start_docker_linux() {
    $SUDO systemctl enable --now docker >/dev/null 2>&1 || $SUDO service docker start >/dev/null 2>&1 || true
    i=0
    until $DOCKER info >/dev/null 2>&1; do
        i=$((i + 1))
        [ "$i" -gt 30 ] && fail "Docker did not start. See: sudo systemctl status docker"
        sleep 2
    done
}

# A LaunchAgent of ours, loaded now and at each sign-in: label, whether it is kept running, program and arguments.
launch_agent() {
    label="$1" keep="$2"
    shift 2
    agent="$HOME/Library/LaunchAgents/$label.plist"
    mkdir -p "$HOME/Library/LaunchAgents"
    {
        printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
            '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
            '<plist version="1.0">' '<dict>' '    <key>Label</key>' "    <string>$(xml "$label")</string>" \
            '    <key>ProgramArguments</key>' '    <array>'
        for word in "$@"; do printf '        <string>%s</string>\n' "$(xml "$word")"; done
        printf '    </array>\n'
        background_app_plist_keys "$label"
        printf '    <key>RunAtLoad</key>\n    <true/>\n'
        if [ "$keep" = true ]; then printf '    <key>KeepAlive</key>\n    <true/>\n'; fi
        printf '</dict>\n</plist>\n'
    } >"$agent"
    launchctl bootout "gui/$(id -u)" "$agent" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$agent" 2>/dev/null || true
}
launch_agent_gone() { # label
    agent="$HOME/Library/LaunchAgents/$1.plist"
    if [ ! -f "$agent" ]; then return 0; fi
    launchctl bootout "gui/$(id -u)" "$agent" 2>/dev/null || true
    rm -f "$agent"
}
# A small background app for a LaunchAgent to run, so macOS names the login item after Mediagg: it names a
# LaunchAgent after the program it runs (Background Items Added: "sh" can run in the background; System
# Settings › General › Login Items), or, with AssociatedBundleIdentifiers in the plist, after that app.
# Both are used here: the executable is named like the app, and the plist names the bundle.
#   background_app "<dir>" "Mediagg Engine" app.mediagg.engine /bin/sh "<script>"
# makes <dir>/Mediagg Engine.app, an app with no window and no Dock icon, whose program is
# `exec /bin/sh "<script>" "$@"`; the agent's ProgramArguments are then `background_app_program` (the path
# it prints) and the script's own arguments, and its plist carries the AssociatedBundleIdentifiers
# (background_app_plist_keys). The Bonjour agent uses the same: one more call, its own name and id.
# No icon: install.sh is one file, with none to copy. Signed ad hoc where codesign is, as macOS
# identifies an app by its signature; registered with Launch Services so the name resolves.
background_app() { # dir name bundle-id program [arguments…]
    dir="$1" name="$2" id="$3"
    shift 3
    rm -rf "$dir/$name.app"
    mkdir -p "$dir/$name.app/Contents/MacOS"
    cat >"$dir/$name.app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>$(xml "$name")</string>
    <key>CFBundleIdentifier</key>
    <string>$(xml "$id")</string>
    <key>CFBundleName</key>
    <string>$(xml "$name")</string>
    <key>CFBundleDisplayName</key>
    <string>$(xml "$name")</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1</string>
    <key>LSUIElement</key>
    <true/>
    <key>LSBackgroundOnly</key>
    <true/>
</dict>
</plist>
PLIST
    {
        printf '#!/bin/sh\n# Made by install.sh: runs'
        for part in "$@"; do printf ' %s' "$(quoted "$part")"; done
        printf ' with the arguments it was given.\nexec'
        for part in "$@"; do printf ' %s' "$(quoted "$part")"; done
        printf ' "$@"\n'
    } >"$dir/$name.app/Contents/MacOS/$name"
    chmod +x "$dir/$name.app/Contents/MacOS/$name"
    if command -v codesign >/dev/null 2>&1; then codesign --force --sign - "$dir/$name.app" >/dev/null 2>&1 || true; fi
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dir/$name.app" >/dev/null 2>&1 || true
}
background_app_program() { printf '%s/%s.app/Contents/MacOS/%s' "$1" "$2" "$2"; } # dir name
background_app_plist_keys() { # bundle-id: the lines for the agent's plist
    printf '    <key>AssociatedBundleIdentifiers</key>\n    <array>\n        <string>%s</string>\n    </array>\n' "$(xml "$1")"
}

# ---------------------------------------------------------------- Mediagg's engine, on a Mac
# Docker Engine in a small Linux VM (Lima, Apple's Virtualization framework) in ~/.mediagg-engine: nothing else to
# install. One engine for every Mediagg server on the Mac: one that is here already is used, never replaced or made
# smaller, and only the one this made is removed with it. Its size is 05-product's.
#
# Pinned: each Lima hash is the release's own SHA256SUMS line; Docker publishes none for its command line, so those
# are ours, taken when pinned.
LIMA_VERSION=2.2.1
LIMA_SHA256_ARM64=9e9eacce88f37e185c346bad73aa6136f738d8cdf8c3bb23cd42b071824bc66e
LIMA_SHA256_X86_64=6b776e4bc41f358e6ee01fefcc78e2eb26f11635a0fcff632234af77a566c6c4
DOCKER_VERSION=29.8.2
DOCKER_SHA256_ARM64=5ffa2bafbabe073470f0333f4a129599230b73d1170bb61146b3d9b08e1d1325
DOCKER_SHA256_X86_64=384d9b259c1efd2265e6a0ff05512d5998035df0877053cb7763405caf17ca23
engine_yaml() {
    cat <<'ENGINE_YAML'
# Mediagg's own engine: Docker Engine in a small Linux VM (Lima, Apple's Virtualization.framework).
# Measured in CONSUMER.md §6a. Created once by the app (`limactl create`), then started at login.
# The image is Alpine Linux's own cloud image (the one Lima's alpine template pins, by URL and SHA-512),
# with Docker from Alpine's packages installed on the first start (under a minute, with one reboot Lima
# makes itself); OpenRC starts it at every boot after, in about 7 seconds.
base:
- template:_images/alpine-3.23
vmType: vz
mountType: virtiofs
cpus: 4
memory: 4GiB
disk: 100GiB
# containerd is Docker's own, not Lima's.
containerd:
  system: false
  user: false
provision:
# host.docker.internal: the Mac, as on Docker Desktop.
- mode: system
  script: |
    #!/bin/sh
    sed -i 's/host.lima.internal.*/host.lima.internal host.docker.internal/' /etc/hosts
# Docker from Alpine's packages, started by OpenRC at boot. Its socket belongs to the user's group, so
# Lima's forward (made as the user) reaches it, as the docker-rootful template's SocketUser does.
- mode: system
  script: |
    #!/bin/sh
    set -eux
    if ! command -v dockerd >/dev/null 2>&1; then
        apk add --no-cache docker
    fi
    mkdir -p /etc/docker
    printf '{"group": "%s", "features": {"cdi": true, "containerd-snapshotter": true}}\n' "$(id -gn {{.User}})" >/etc/docker/daemon.json
    rc-update add docker default
    rc-service docker start
# A start without waits, from the next one on: no boot menu (the image's GRUB waits 10 s for a key no one
# can press), DHCP without its address probe (the VM is alone on Lima's network), and the clock synced
# in the background (the VM starts with the Mac's time) rather than before anything else starts.
- mode: system
  script: |
    #!/bin/sh
    set -eux
    if grep -q '^GRUB_TIMEOUT=[1-9]' /etc/default/grub; then
        sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=0/' /etc/default/grub
        grub-mkconfig -o /boot/grub/grub.cfg
    fi
    grep -qx noarp /etc/dhcpcd.conf || echo noarp >>/etc/dhcpcd.conf
    sed -i 's/^FAST_STARTUP=no$/FAST_STARTUP=yes/' /etc/conf.d/chronyd
probes:
- script: |
    #!/bin/sh
    set -eux
    if ! timeout 60 sh -c "until command -v docker >/dev/null 2>&1; do sleep 3; done"; then
      echo >&2 "docker is not installed yet"
      exit 1
    fi
    if ! timeout 60 sh -c "until [ -S /var/run/docker.sock ]; do sleep 3; done"; then
      echo >&2 "dockerd is not running"
      exit 1
    fi
  hint: See "/var/log/cloud-init-output.log" and "/var/log/docker.log" in the guest
hostResolver:
  hosts:
    host.docker.internal: host.lima.internal
# The same paths inside as on the Mac, so the stack's folders and a drive under /Volumes are where
# the manager and Docker expect them; files written in the VM belong to the user on the Mac.
mounts:
- location: "~"
  writable: true
- location: "/Volumes"
  writable: true
# Docker's socket to the Mac, and every published port to the Mac's network as Docker publishes it:
# a port the stack binds to 127.0.0.1 stays on this Mac, one it opens to the home network (0.0.0.0)
# reaches phones and TVs.
portForwards:
- guestSocket: "/var/run/docker.sock"
  hostSocket: "{{.Dir}}/sock/docker.sock"
- guestIP: "0.0.0.0"
  hostIP: "0.0.0.0"
ENGINE_YAML
}
ENGINE_HOME="${MEDIAGG_ENGINE_HOME:-$HOME/.mediagg-engine}"
ENGINE_DIR="$ENGINE_HOME/_engine"
ENGINE_SOCKET="$ENGINE_HOME/engine/sock/docker.sock"
# Its login item, there while it is wanted at sign-in; and the mark of an engine stopped by hand.
ENGINE_STOPPED="$ENGINE_HOME/stopped"
# Whose it is: the name of the server whose installer made it.
ENGINE_MADE_BY="$ENGINE_HOME/made-by"
LIMACTL="$ENGINE_DIR/bin/limactl"
lima() { LIMA_HOME="$ENGINE_HOME" "$LIMACTL" "$@"; }
engine_status() { lima list engine --format '{{.Status}}' 2>/dev/null || true; }
engine_docker_env() {
    PATH="$(dirname "$LIMACTL"):$PATH"
    DOCKER_HOST="unix://$ENGINE_SOCKET"
    DOCKER_CONFIG="$ENGINE_HOME/_docker"
    export DOCKER_HOST DOCKER_CONFIG
}

# Lima and Docker's command line, downloaded and checked against the pins.
engine_fetch() {
    case "$(uname -m)" in
        arm64) lima_arch=arm64 docker_arch=aarch64 guest=aarch64 lima_sha="$LIMA_SHA256_ARM64" docker_sha="$DOCKER_SHA256_ARM64" ;;
        x86_64) lima_arch=x86_64 docker_arch=x86_64 guest=x86_64 lima_sha="$LIMA_SHA256_X86_64" docker_sha="$DOCKER_SHA256_X86_64" ;;
        *) fail "Mediagg's engine runs on Apple silicon and Intel Macs ($(uname -m) here)." ;;
    esac
    lima_url="https://github.com/lima-vm/lima/releases/download/v$LIMA_VERSION/lima-$LIMA_VERSION-Darwin-$lima_arch.tar.gz"
    docker_url="https://download.docker.com/mac/static/stable/$docker_arch/docker-$DOCKER_VERSION.tgz"
    # MEDIAGG_ENGINE_MIRROR is for test.sh: the same files, from a folder.
    if [ -n "${MEDIAGG_ENGINE_MIRROR:-}" ]; then
        lima_url="$MEDIAGG_ENGINE_MIRROR/${lima_url##*/}"
        docker_url="$MEDIAGG_ENGINE_MIRROR/${docker_url##*/}"
    fi
    have_lima="$(sed -n 's/^lima=//p' "$ENGINE_DIR/versions" 2>/dev/null || true)"
    have_docker="$(sed -n 's/^docker=//p' "$ENGINE_DIR/versions" 2>/dev/null || true)"
    if [ ! -x "$ENGINE_DIR/bin/limactl" ]; then have_lima=""; fi
    if [ ! -x "$ENGINE_DIR/bin/docker" ]; then have_docker=""; fi
    engine_restart=false
    if [ "$have_lima" = "$LIMA_VERSION" ] && [ "$have_docker" = "$DOCKER_VERSION" ]; then return 0; fi
    if [ "$dry_run" = true ]; then
        if [ "$have_lima" != "$LIMA_VERSION" ]; then say "Would download Lima $LIMA_VERSION into $ENGINE_DIR: $lima_url, checked against SHA-256 $lima_sha."; fi
        if [ "$have_docker" != "$DOCKER_VERSION" ]; then say "Would download the Docker CLI $DOCKER_VERSION into $ENGINE_DIR: $docker_url, checked against SHA-256 $docker_sha."; fi
        return 0
    fi
    work="$(mktemp -d)"
    fetch_checked() { # url sha256 file
        curl -fsSL "$1" -o "$work/$3" || { rm -rf "$work"; fail "Could not download $1. Check this Mac is online, then run this again."; }
        got="$(shasum -a 256 "$work/$3" | cut -d' ' -f1)"
        if [ "$got" != "$2" ]; then
            rm -rf "$work"
            fail "Checksum mismatch: $1 is $got, not the $2 this installer was made with. Nothing was installed."
        fi
    }
    if [ "$have_lima" != "$LIMA_VERSION" ]; then
        fetch_checked "$lima_url" "$lima_sha" lima.tar.gz
    fi
    if [ "$have_docker" != "$DOCKER_VERSION" ]; then fetch_checked "$docker_url" "$docker_sha" docker.tgz; fi
    mkdir -p "$ENGINE_DIR/bin"
    if [ -f "$work/lima.tar.gz" ]; then
        mkdir -p "$work/lima"
        tar -xzf "$work/lima.tar.gz" -C "$work/lima"
        # A VM started by the Lima being replaced is stopped by it, and started again by the new one.
        if [ -n "$have_lima" ] && [ "$(engine_status)" = Running ]; then
            lima stop engine >/dev/null 2>&1 || true
            engine_restart=true
        fi
        # Only what the engine uses, as the app carries it: limactl, the Linux guest agent, the templates engine.yaml builds on.
        rm -rf "$ENGINE_DIR/share"
        mkdir -p "$ENGINE_DIR/share/lima/templates/_images" "$ENGINE_DIR/share/lima/templates/_default"
        cp "$work/lima/share/lima/lima-guestagent.Linux-$guest.gz" "$ENGINE_DIR/share/lima/"
        cp "$work/lima/share/lima/templates/_images/alpine-3.23.yaml" "$ENGINE_DIR/share/lima/templates/_images/"
        cp "$work/lima/share/lima/templates/_default/"*.yaml "$ENGINE_DIR/share/lima/templates/_default/"
        cp "$work/lima/bin/limactl" "$ENGINE_DIR/bin/limactl.new" && mv -f "$ENGINE_DIR/bin/limactl.new" "$ENGINE_DIR/bin/limactl"
        have_lima="$LIMA_VERSION"
    fi
    if [ -f "$work/docker.tgz" ]; then
        mkdir -p "$work/docker"
        tar -xzf "$work/docker.tgz" -C "$work/docker"
        cp "$work/docker/docker/docker" "$ENGINE_DIR/bin/docker.new" && mv -f "$ENGINE_DIR/bin/docker.new" "$ENGINE_DIR/bin/docker"
        have_docker="$DOCKER_VERSION"
    fi
    printf 'lima=%s\ndocker=%s\n' "$have_lima" "$have_docker" >"$ENGINE_DIR/versions"
    rm -rf "$work"
}
# The script that starts the engine and waits until its Docker answers: run by this installer, by --start,
# and at login by the LaunchAgent (with "login": not when --stop stopped it, or "Start with this Mac" is off).
# Lima 2.2.1 can lose the Mac's end of Docker's socket while the VM starts (engine.rs, reforward_socket),
# or keep a dead one: on its first start Lima's Alpine image reboots once (it removes the image's own user)
# after Lima calls it ready, and the forward goes with the ssh connection it was made on. Asking ssh
# again, through the connection Lima keeps open, puts it back: at once when the socket is gone, every
# ten seconds while one is there and Docker does not answer through it.
engine_start_script() {
    mkdir -p "$ENGINE_DIR" "$ENGINE_HOME/_docker"
    [ -f "$ENGINE_HOME/_docker/config.json" ] || printf '{}\n' >"$ENGINE_HOME/_docker/config.json"
    cat >"$ENGINE_DIR/start.sh" <<SCRIPT
#!/bin/sh
# Written by install.sh: starts Mediagg's engine and waits until its Docker answers.
limactl=$(quoted "$LIMACTL")
socket=$(quoted "$ENGINE_SOCKET")
if [ "\${1:-}" = login ]; then
    for flag in $(quoted "$ENGINE_STOPPED"); do
        if [ -e "\$flag" ]; then exit 0; fi
    done
fi
export LIMA_HOME=$(quoted "$ENGINE_HOME")
"\$limactl" start engine --tty=false || exit 1
i=0
while [ "\$i" -lt 60 ]; do
    if DOCKER_HOST="unix://\$socket" DOCKER_CONFIG="\$LIMA_HOME/_docker" "\$(dirname "\$limactl")/docker" version --format '{{.Server.Version}}' >/dev/null 2>&1; then exit 0; fi
    if [ "\$i" -ge 2 ] && { [ ! -S "\$socket" ] || [ \$((i % 5)) -eq 0 ]; }; then
        rm -f "\$socket"
        for verb in cancel forward; do
            /usr/bin/ssh -F "\$LIMA_HOME/engine/ssh.config" -O "\$verb" -L "\$socket:/var/run/docker.sock" lima-engine >/dev/null 2>&1 || true
        done
    fi
    sleep 2
    i=\$((i + 1))
done
exit 1
SCRIPT
}
engine_start_now() {
    # One made by another installer keeps its own way of starting.
    if [ ! -f "$ENGINE_DIR/start.sh" ]; then engine_start_script; fi
    rm -f "$ENGINE_STOPPED"
    sh "$ENGINE_DIR/start.sh" >"$ENGINE_HOME/start.log" 2>&1 </dev/null ||
        fail "Mediagg's engine did not start: $(tail -1 "$ENGINE_HOME/start.log" 2>/dev/null | sed 's/.*msg="\([^"]*\)".*/\1/') Run this again; all of it is in $ENGINE_HOME/start.log."
}
engine_here() { [ -f "$ENGINE_HOME/engine/lima.yaml" ] && [ -x "$LIMACTL" ]; }
engine_ready() {
    if engine_here; then
        if docker version >/dev/null 2>&1; then return 0; fi
        step "Starting Mediagg's engine…" "Mediagg's engine is running"
        engine_start_now
        step_done
        return 0
    fi
    step "Setting up Mediagg's engine (about a minute, only this once)…" "Mediagg's engine is ready"
    mkdir -p "$ENGINE_HOME"
    engine_fetch
    engine_yaml >"$ENGINE_DIR/engine.yaml"
    printf '%s\n' "$NAME" >"$ENGINE_MADE_BY"
    lima create --name=engine --tty=false --cpus="$ENGINE_CPUS" --memory="$ENGINE_MEMORY" --disk="$ENGINE_DISK" "$ENGINE_DIR/engine.yaml" \
        >"$ENGINE_HOME/create.log" 2>&1 </dev/null ||
        fail "Mediagg's engine could not be made. Run this again; if it fails again, what Lima said is in $ENGINE_HOME/create.log."
    engine_start_script
    engine_start_now
    background_app "$ENGINE_DIR" "Mediagg Engine" app.mediagg.engine /bin/sh "$ENGINE_DIR/start.sh"
    launch_agent app.mediagg.engine false "$(background_app_program "$ENGINE_DIR" "Mediagg Engine")" login
    step_done
}
# An engine that is here with less than this server needs, given it: restarted once, and what runs on it comes back.
# ENGINE_MEMORY must be whole. Its disk is left as it is.
engine_raise() {
    if [ "$RUNTIME" != mediagg ] || ! engine_here; then return 0; fi
    size="$(lima list engine --format '{{.CPUs}} {{.Memory}}' 2>/dev/null </dev/null || true)"
    case "$size" in "" | *[!0-9\ ]* | *\ *\ * | \ * | *\ ) return 0 ;; *\ *) ;; *) return 0 ;; esac
    set --
    if [ "${size% *}" -lt "$ENGINE_CPUS" ]; then set -- "$@" --cpus="$ENGINE_CPUS"; fi
    if [ "${size#* }" -lt $((ENGINE_MEMORY * 1073741824)) ]; then set -- "$@" --memory="$ENGINE_MEMORY"; fi
    if [ "$#" = 0 ]; then return 0; fi
    if [ "$dry_run" = true ]; then
        say "Would raise Mediagg's engine to $ENGINE_CPUS CPUs and $ENGINE_MEMORY GB of memory where it has less, and restart it."
        return 0
    fi
    step "Raising the memory of Mediagg's engine, which restarts it…" "Raised the memory of Mediagg's engine"
    if [ "$(engine_status)" = Running ]; then lima stop engine >/dev/null 2>&1 </dev/null || true; fi
    if ! lima edit --tty=false "$@" engine >"$ENGINE_HOME/edit.log" 2>&1 </dev/null; then
        engine_start_now
        fail "Mediagg's engine could not be given $ENGINE_MEMORY GB of memory. What Lima said is in $ENGINE_HOME/edit.log."
    fi
    engine_start_now
    step_done
}
# Removed with the server that made it, unless another server is in it by now.
engine_gone() {
    if [ "$(cat "$ENGINE_MADE_BY" 2>/dev/null || true)" != "$NAME" ]; then return 0; fi
    left="$(docker ps -aq 2>/dev/null)" || return 0
    if [ -n "$left" ]; then return 0; fi
    launch_agent_gone app.mediagg.engine
    lima stop engine >/dev/null 2>&1 </dev/null || true
    lima delete --force engine >/dev/null 2>&1 </dev/null || fail "Mediagg's engine could not be removed: $ENGINE_HOME."
    rm -rf "$ENGINE_HOME"
    say "Removed Mediagg's engine."
}

# ---------------------------------------------------------------- announcing on the network
# DNS-SD, so the apps find the server at once on any port: `_mediagg._tcp` and `_servable._tcp`, the instance named as
# /api/hello says, TXT id= and edition=. It must come from the computer itself: a container's multicast stays inside.
#   macOS: a LaunchAgent runs announce.sh, which reads /api/hello every 30 seconds, so a server renamed later is
#          announced under its new name, and one that is stopped is not announced.
#   Linux: a file for Avahi, written with sudo. Avahi does not read /api/hello: a rename shows after an update.
AVAHI_SERVICES="${MEDIAGG_AVAHI_SERVICES:-/etc/avahi/services}"
hello_field() { # field: from /api/hello on standard input
    sed -En "s/.*\"$1\": *\"(([^\"\\\\]|\\\\.)*)\".*/\\1/p" | head -1 | sed -E 's/\\(["\\])/\1/g'
}
hello() { curl -fs --max-time 3 "http://127.0.0.1:$1/api/hello" 2>/dev/null || true; } # port
announce() { # port
    if [ "$OS" = macos ]; then announce_macos "$1"; else announce_linux "$1"; fi
}
announce_macos() {
    cat >"$HERE/announce.sh" <<'ANNOUNCE'
#!/bin/sh
# Written by the installer: announces this server on the network with macOS's own dns-sd.
#   announce.sh PORT EDITION STATE-FILE
port="$1" edition="$2" state="$3"
children=""
quiet() {
    for child in $children; do kill "$child" 2>/dev/null; wait "$child" 2>/dev/null; done
    children=""
}
trap 'quiet; exit 0' TERM INT HUP
field() { sed -En "s/.*\"$1\": *\"(([^\"\\\\]|\\\\.)*)\".*/\\1/p" | head -1 | sed -E 's/\\(["\\])/\1/g'; }
alive() { for child in $children; do kill -0 "$child" 2>/dev/null || return 1; done; [ -n "$children" ]; }
current=""
while :; do
    body="$(curl -fs --max-time 3 "http://127.0.0.1:$port/api/hello" 2>/dev/null)"
    id="$(printf '%s' "$body" | field id)"
    name="$(printf '%s' "$body" | field name)"
    if [ -z "$id" ] || [ -z "$name" ]; then
        quiet
        current=""
        echo "no, the server is not answering on port $port" >"$state"
        sleep 15 &
    else
        if [ "$name|$id" != "$current" ] || ! alive; then
            quiet
            for type in _mediagg._tcp _servable._tcp; do
                /usr/bin/dns-sd -R "$name" "$type" local "$port" "id=$id" "edition=$edition" >/dev/null 2>&1 &
                children="$children $!"
            done
            current="$name|$id"
            echo "yes, as $name" >"$state"
        fi
        sleep 30 &
    fi
    wait $!
done
ANNOUNCE
    background_app "$HERE" "$PRODUCT Bonjour" "app.mediagg.$NAME.announce" /bin/sh "$HERE/announce.sh"
    launch_agent "app.mediagg.$NAME.announce" true "$(background_app_program "$HERE" "$PRODUCT Bonjour")" "$1" "$EDITION" "$HERE/announce.state"
}
announce_linux() {
    if [ ! -d "$(dirname "$AVAHI_SERVICES")" ]; then
        echo "no, Avahi is not on this computer" >"$HERE/announce.state"
        return 0
    fi
    body="$(hello "$1")"
    id="$(printf '%s' "$body" | hello_field id)"
    name="$(printf '%s' "$body" | hello_field name)"
    if {
        printf '%s\n' "<?xml version=\"1.0\" standalone='no'?>" '<!DOCTYPE service-group SYSTEM "avahi-service.dtd">' '<service-group>' \
            "  <name replace-wildcards=\"no\">$(xml "$name")</name>"
        for type in _mediagg._tcp _servable._tcp; do
            printf '  <service>\n    <type>%s</type>\n    <port>%s</port>\n    <txt-record>id=%s</txt-record>\n    <txt-record>edition=%s</txt-record>\n  </service>\n' \
                "$type" "$1" "$(xml "$id")" "$EDITION"
        done
        printf '</service-group>\n'
    } | $SUDO tee "$AVAHI_SERVICES/$NAME.service" >/dev/null 2>&1; then
        echo "yes, as $name" >"$HERE/announce.state"
    else
        echo "no, $AVAHI_SERVICES/$NAME.service could not be written" >"$HERE/announce.state"
    fi
}
announce_gone() {
    if [ "$OS" = macos ]; then
        launch_agent_gone "app.mediagg.$NAME.announce"
    elif [ -f "$AVAHI_SERVICES/$NAME.service" ]; then
        $SUDO rm -f "$AVAHI_SERVICES/$NAME.service"
    fi
}

# ---------------------------------------------------------------- folders
# ~/.mediagg/<name>/ holds what this server keeps: data/ (the server's own), install.conf (what was chosen here) and
# the helpers. Media is in a folder of its own ($FOLDER) in the location chosen, or in the home folder when
# there is none; a media folder of ours chosen as the location is used as it is. The rest of the location is not written to.
# A folder that was there already is written to only where it is ours: one with our mark whose server is gone is a
# reinstall's and is used again, and one of our name when the owner says so; otherwise the next free name is taken.
HERE="$HOME/.mediagg/$NAME"
DATA="$HERE/data"
CONF="$HERE/install.conf"
MARK=".mediagg/folder.json"
kept() { sed -n "s/^$1=//p" "$CONF" 2>/dev/null | head -1; } # key: what was chosen before
keep() { # everything this run settled
    {
        printf 'engine=%s\nport=%s\n' "$RUNTIME" "$port"
        server_keep
        printf 'media=%s\nlocation=%s\n' "$media" "$location"
    } >"$CONF.new"
    mv -f "$CONF.new" "$CONF"
}
set_up() { [ -f "$CONF" ]; }

# Why [1] cannot be the location, printed, where it cannot.
location_refused() {
    case "$1" in *[:\;]*) printf 'The name of that folder has a : or ; in it, which Docker cannot take.'; return 0 ;; esac
    if [ ! -d "$1" ]; then printf 'There is no folder %s.' "$1"; return 0; fi
    real="$(canonical "$1")"
    if [ "$real" = / ]; then printf 'That is the whole computer. Choose one folder or drive.'; return 0; fi
    if [ "$real" = "$(canonical "$HOME")" ]; then printf 'That is your whole home folder. Choose one folder in it, or a drive.'; return 0; fi
    return 1
}
# The location: given, kept, or asked for on a first install; empty for none.
choose_location() {
    location="$(kept location)"
    if [ -n "$location_given" ]; then
        location="$(absolute "$location_given")"
        if why="$(location_refused "$location")"; then fail "$why"; fi
    elif ! set_up && terminal; then
        while :; do
            question "Media location: a drive or folder $PRODUCT $LOCATION_USE. $FOLDER is made inside; one that is there can be chosen." >/dev/tty
            # A folder dragged into a Mac's terminal is typed with \ before each space, and a space after it.
            location="$(read_path "[$(tilde "$HOME/$FOLDER") only] " | sed 's/ *$//; s/\\\(.\)/\1/g')"
            location="$(absolute "$location")"
            if [ -z "$location" ] || ! why="$(location_refused "$location")"; then break; fi
            printf '%s\n' "$why" >/dev/tty
        done
    fi
    chosen=""
    if [ -n "$location" ] && media_folder "$location"; then
        chosen="$location" location=""
        if set_up && [ "$chosen" != "$(kept media)" ]; then fail "$PRODUCT keeps its media in $(kept media)."; fi
    fi
}
# Whether [1] is itself a media folder of ours: by its mark, or its name (MediaggServerLite, MediaggServerLite2).
media_folder() {
    if [ "$(mark_product "$1")" = "$PRODUCT" ]; then return 0; fi
    printf '%s\n' "${1##*/}" | grep -qE "^$FOLDER[0-9]*$"
}
mark_product() { sed -n 's/.*"product": *"\([^"]*\)".*/\1/p' "$1/$MARK" 2>/dev/null | head -1; }
# Whether another server set up here has [1] as its media folder: by the installers' records, and by Docker's.
media_taken() {
    if grep -qxF -e "media=$1" -e "media-lite=$1" "$HOME/.mediagg/installed" 2>/dev/null; then return 0; fi
    for other in "$HOME"/.mediagg/*/install.conf; do
        if [ "$other" != "$CONF" ] && grep -qxF "media=$1" "$other" 2>/dev/null; then return 0; fi
    done
    if [ "$dry_run" = true ]; then return 1; fi
    for container in $($DOCKER ps -aq </dev/null 2>/dev/null); do
        if $DOCKER inspect -f '{{.Name}}{{range .Mounts}}{{"\n"}}{{if .RW}}{{.Source}}{{end}}{{end}}' "$container" </dev/null 2>/dev/null |
            awk -v own="/$NAME" -v folder="$1" 'NR == 1 && $0 == own { exit } $0 == folder { found = 1 } END { exit !found }'; then return 0; fi
    done
    return 1
}
choose_media() {
    media="$(kept media)"
    if [ -n "$media" ]; then return 0; fi
    if [ -n "$chosen" ]; then
        media="$chosen"
        if media_taken "$media"; then fail "Another server on this computer uses $media."; fi
        return 0
    fi
    n=1
    while :; do
        media="${location:-$HOME}/$FOLDER"
        if [ "$n" -gt 1 ]; then media="$media$n"; fi
        if [ ! -e "$media" ]; then return 0; fi
        if ! media_taken "$media"; then
            if [ "$(mark_product "$media")" = "$PRODUCT" ]; then return 0; fi
            if [ "$dry_run" = false ] && [ -d "$media" ] && terminal; then
                ask_line "Use the $(tilde "$media") that is there? (yes or no)" yes
                case "$answer" in [Yy]*) return 0 ;; esac
            fi
        fi
        n=$((n + 1))
    done
}
make_folders() {
    mkdir -p "$DATA" || fail "Cannot make $DATA."
    chmod 700 "$HERE"
    if [ -f "$media/$MARK" ]; then return 0; fi
    if set_up && [ ! -d "$media" ]; then fail "$media is not here. If it is on a drive, connect it and run this again."; fi
    mkdir -p "$media/.mediagg" 2>/dev/null || fail "Cannot make $media. Choose a location you can write to with --location."
    printf '{\n  "createdAt": "%s",\n  "product": "%s"\n}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PRODUCT" >"$media/$MARK"
}

# ---------------------------------------------------------------- an earlier server here, replaced
# What replacing mediagg-arr-stack's Lite (65-earlier-lite.sh) and its Mediagg Server (65-earlier-full.sh) have in common.
# The earlier one is stopped, and only read, until this one answers; until then, whatever goes wrong starts it again and
# leaves nothing of this one (earlier_back). Then its container, helpers and command go; its settings folder stays, as it
# was. A server with a name of its own (MEDIAGG_NAME) runs beside it. MEDIAGG_EARLIER: its container's name.
EARLIER="${MEDIAGG_EARLIER:-$EARLIER_NAME}"
EARLIER_RECORD="$HOME/.mediagg/installed"
earlier="" earlier_known=false
earlier_recorded() { sed -n "s/^$1=//p" "$EARLIER_RECORD" 2>/dev/null | tail -1; }
earlier_wanted() { ! set_up && { [ "$NAME" = "$OWN_NAME" ] || [ -n "${MEDIAGG_EARLIER:-}" ]; }; }
# On a Mac it is replaced in the Docker it runs in.
earlier_runtime() {
    if [ "$OS" = macos ] && earlier_wanted && earlier_trace && [ "$(earlier_recorded engine)" = docker ]; then docker_wanted=true; fi
}
earlier_inspect() { $DOCKER inspect -f "$1" "$EARLIER" 2>/dev/null </dev/null || true; }
earlier_mount() { printf '%s\n' "$earlier_mounts" | sed -n "s#^$1=##p" | head -1; }
# Its port on this computer for [1] inside.
earlier_door() { earlier_inspect "{{range index .HostConfig.PortBindings \"$1/tcp\"}}{{println .HostPort}}{{end}}" | head -1; }
earlier_env() { earlier_inspect '{{range .Config.Env}}{{println .}}{{end}}' | sed -n "s/^$1=//p" | head -1; }
# Its folders on a drive that is not connected would be replaced by empty ones: [1] is one of them.
earlier_there() { if [ -n "$1" ] && [ ! -d "$1" ]; then fail "$1 is not here. If it is on a drive, connect it and run this again. Nothing was changed."; fi; }
# The folders it reads, mounted under [1], that have been deleted: left out. One that is not in the home folder may be on a drive.
earlier_lost=""
earlier_reads_there() {
    present=""
    while IFS= read -r folder; do
        case "$folder" in
            "$1"*)
                if [ ! -d "${folder#*=}" ]; then
                    case "${folder#*=}" in "$HOME"/*) ;; *) earlier_there "${folder#*=}" ;; esac
                    earlier_lost="$earlier_lost${folder#*=}
"
                    continue
                fi ;;
        esac
        present="$present$folder
"
    done <<MOUNTS
$earlier_mounts
MOUNTS
    earlier_mounts="$present"
}
# What is settled once its folders and port are known: where it is, and whether it has an owner. One without has nothing to bring over.
earlier_settled() {
    if [ -z "$earlier_home" ] || [ -z "$earlier_port" ]; then
        fail "The $PRODUCT here from before cannot be replaced: its settings folder or port is not known. Nothing was changed."
    fi
    earlier="$EARLIER"
    if [ -n "$location_given" ] && [ "$(canonical "$(absolute "$location_given")")" != "$(canonical "$earlier_place")" ]; then
        fail "This replaces the $PRODUCT here from before, which keeps its folders. Run this again without --location."
    fi
    earlier_state="$earlier_home/manager/state.json"
    if [ -e "$earlier_state" ] && [ ! -r "$earlier_state" ] && [ "$dry_run" = false ]; then
        if $SUDO grep -q '"dashboardPasswordHash": *"[^"]' "$earlier_state"; then earlier_known=true; fi
    elif grep -q '"dashboardPasswordHash": *"[^"]' "$earlier_state" 2>/dev/null; then
        earlier_known=true
    fi
    say "This replaces the $PRODUCT here from before (version $(hello "$earlier_port" | hello_field version | grep . || echo unknown)): same address, folders, accounts and paired devices."
    if [ -n "$earlier_lost" ]; then
        say "Left out, as they are no longer there:"
        printf '%s' "$earlier_lost" | sed 's/^/    /'
    fi
}
earlier_failed() { fail "What the $PRODUCT from before has could not be brought over. $(grep -m1 'was not brought over' "$HERE/import.log" || true)"; }
# This one taken away, and the earlier one started: on any way out before it is replaced.
earlier_back() {
    $DOCKER rm -fv "$NAME-import" "$NAME" >/dev/null 2>&1 </dev/null || true
    # What the container wrote can be root's.
    $DOCKER run --rm --network none --entrypoint rm -v "$HERE:/new" "$IMAGE" -rf /new/data >/dev/null 2>&1 </dev/null || true
    # In a shell of its own: a failure in it must not keep the earlier one from starting.
    (server_removed) || true
    rm -rf "$HERE" 2>/dev/null || true
    # shellcheck disable=SC2086 # container names, a word each
    if $DOCKER start $earlier_ran >/dev/null 2>&1 </dev/null; then
        printf 'The %s from before is running again, as it was.\n' "$PRODUCT" >&2
    else
        printf 'The %s from before could not be started. Start it with: %s start %s\n' "$PRODUCT" "$DOCKER" "$earlier_ran" >&2
    fi
}
# Its command, which would bring it back, and the installer kept for it.
earlier_command_gone() {
    command_file="${MEDIAGG_COMMAND_BIN:-/usr/local/bin}/$1"
    if grep -q '^# MediaggCommand' "$command_file" 2>/dev/null; then
        rm -f "$command_file" 2>/dev/null || sudo rm -f "$command_file" 2>/dev/null || true
        if [ -e "$command_file" ]; then say "The command $command_file is the earlier server's: remove it."; fi
    fi
    rm -rf "$HOME/.mediagg/commands/$1"
    rmdir "$HOME/.mediagg/commands" 2>/dev/null || true
}
# Its lines in the record, which its installer and this one read: those that match [1], and its folders'.
earlier_record_gone() {
    if [ -f "$EARLIER_RECORD" ]; then
        EARLIER_LINES="$1" EARLIER_HOME="$earlier_home" EARLIER_MEDIA="$media" awk '
            $0 ~ ENVIRON["EARLIER_LINES"] || $0 == "home=" ENVIRON["EARLIER_HOME"] || $0 == "media=" ENVIRON["EARLIER_MEDIA"] { next }
            { print }' "$EARLIER_RECORD" >"$EARLIER_RECORD.new" && mv -f "$EARLIER_RECORD.new" "$EARLIER_RECORD"
    fi
    say "Replaced the $PRODUCT from before. Its settings stay in $earlier_home, no longer used."
    # What it brought over that needs the owner.
    sed -n 's/^[0-9:]* *Note: //p' "$HERE/import.log" 2>/dev/null || true
}
# ---------------------------------------------------------------- an earlier Mediagg Server
# mediagg-arr-stack's (its install.sh: the manager's container mediagg-manager and each service's, settings in
# ~/.mediagg/server, or ~/MediaggStack before its 0.26) is replaced by a first install of this one: the same address, media
# folder and folders read, and the owner's sign-in, people, paired devices, and every service with its own settings, library,
# users, what was watched, requests, search sites and torrents (EarlierFull). Not brought over: sharing outside the network.
earlier_trace() {
    for folder in "$(earlier_recorded home-full)" "$HOME/.mediagg/server" "$HOME/MediaggStack"; do
        if [ -n "$folder" ] && [ -f "$folder/manager/state.json" ]; then return 0; fi
    done
    return 1
}
# Its services' containers, and what shares outside the network for it: all it labels but Lite's, and the manager.
earlier_services() {
    $DOCKER ps "$@" --filter label=app.mediagg.stack --format '{{.Names}} {{.Label "app.mediagg.stack"}}' 2>/dev/null </dev/null |
        awk '$2 != "lite" && $2 != "manager" { print $1 }' || true
}
earlier_find() {
    if ! earlier_wanted; then return 0; fi
    if [ "$dry_run" = false ] && earlier_trace; then docker_ready; fi
    if [ "$(earlier_inspect '{{index .Config.Labels "app.mediagg.stack"}}')" != manager ]; then return 0; fi
    earlier_home="$(earlier_env STACK_HOME)"
    earlier_port="$(earlier_door 7979)"
    earlier_name="$(earlier_env HOST_NAME)"
    earlier_media="$(earlier_env MEDIA_FOLDER)"
    earlier_place="$(earlier_env MOUNT_LOCATION)"
    # Before it had a location, its media folder was wherever its owner said: as its services have it. So are the folders it reads.
    earlier_mounts="$(for service in $(earlier_services -a); do
        $DOCKER inspect -f '{{range .Mounts}}{{.Destination}}={{.Source}}{{"\n"}}{{end}}' "$service" 2>/dev/null </dev/null || true
    done | grep -E '^/(data|existing/[^=]*)=' | sort -u || true)"
    if [ -n "$(earlier_mount /data)" ]; then earlier_media="$(earlier_mount /data)"; fi
    if [ -z "$earlier_media" ]; then fail "The $PRODUCT here from before cannot be replaced: its media folder is not known. Nothing was changed."; fi
    earlier_there "$earlier_media"
    earlier_there "$earlier_place"
    earlier_reads_there /existing/
    earlier_settled
    # The ports its containers let go of, which this one's may take.
    earlier_ports=" $(for service in "$earlier" $(earlier_services); do
        $DOCKER inspect -f '{{range $inside, $all := .HostConfig.PortBindings}}{{range $all}}{{println .HostPort}}{{end}}{{end}}' "$service" 2>/dev/null </dev/null || true
    done | tr '\n' ' ') "
}
earlier_bring() {
    earlier_ran="$earlier $(earlier_services | tr '\n' ' ')"
    undo=earlier_back
    # The manager first, which would start the others again.
    $DOCKER stop --time 60 "$earlier" >/dev/null 2>&1 </dev/null || fail "The $PRODUCT here from before could not be stopped."
    # shellcheck disable=SC2086 # container names, a word each
    if [ "$earlier_ran" != "$earlier " ]; then $DOCKER stop --time 60 ${earlier_ran#"$earlier "} >/dev/null 2>&1 </dev/null || fail "The services of the $PRODUCT here from before could not be stopped."; fi
    if [ "$earlier_known" = false ]; then return 0; fi
    $DOCKER volume rm "$NAME-services" >/dev/null 2>&1 </dev/null || true
    # shellcheck disable=SC2016 # for the container's shell
    $DOCKER run --rm --name "$NAME-import" --network none --entrypoint sh \
        -v "$HERE:/new" -v "$media:/data/media:ro" -v "$NAME-services:/services" -v "$earlier_home:/before:ro" \
        -e KIT_DATA=/new/data -e KIT_NAME="${earlier_name:-$(default_server_name "$computer" "$PRODUCT")}" \
        -e KIT_HOST_PATHS="$(server_paths)" -e FULL_UID="$(id -u)" -e FULL_GID="$(id -g)" -e FULL_GONE="$earlier_lost" "$IMAGE" -c '
            set -e
            rm -rf /new/data
            mediagg-server-full import /before
            chown -R "$FULL_UID:$FULL_GID" /new/data 2>/dev/null || true
        ' >"$HERE/import.log" 2>&1 </dev/null || earlier_failed
}
# Replaced: its containers and network, what announced it, started it and kept the computer awake, and its command.
earlier_gone() {
    undo=""
    # shellcheck disable=SC2046 # container names, a word each
    $DOCKER rm "$earlier" $(earlier_services -a) >/dev/null 2>&1 </dev/null || true
    $DOCKER network rm mediagg >/dev/null 2>&1 </dev/null || true
    if [ "$OS" = macos ]; then
        for label in bonjour arrstack arrstack.awake; do launch_agent_gone "app.mediagg.$label"; done
        for app in "Mediagg Bonjour" "Mediagg Server Bonjour"; do rm -rf "$HOME/.mediagg/$app.app"; done
        # The announcing script is Lite's too.
        if [ ! -f "$HOME/Library/LaunchAgents/app.mediagg.server-lite.bonjour.plist" ] && [ ! -f "$HOME/Library/LaunchAgents/app.mediagg.bonjour-lite.plist" ]; then
            rm -f "$HOME/.mediagg/announce.sh"
        fi
        shortcut="$HOME/Applications/Mediagg Server.app"
        if grep -qF "shortcut=$shortcut" "$EARLIER_RECORD" 2>/dev/null; then rm -rf "$shortcut"; fi
    else
        if [ -f "$AVAHI_SERVICES/mediagg.service" ]; then $SUDO rm -f "$AVAHI_SERVICES/mediagg.service" 2>/dev/null </dev/null || true; fi
        for unit in mediagg-awake.path mediagg-awake.service; do
            if [ -f "$SYSTEMD_UNITS/$unit" ]; then
                $SUDO systemctl disable --now "$unit" >/dev/null 2>&1 </dev/null || true
                $SUDO rm -f "$SYSTEMD_UNITS/$unit" 2>/dev/null </dev/null || true
            fi
        done
    fi
    earlier_command_gone mediagg-server
    rm -f "$HOME/.mediagg/announce.state"
    earlier_record_gone '^((home|media|mount|layout|command)-full=|systemd=mediagg-awake[.]|launchagent=app[.]mediagg[.](bonjour|arrstack|arrstack[.]awake)$|avahi-service=.*/mediagg[.]service$|announce-state=.*/announce[.]state$|shortcut=.*/Mediagg Server[.]app$)'
}
SYSTEMD_UNITS="${MEDIAGG_SYSTEMD_UNITS:-/etc/systemd/system}"

# ---------------------------------------------------------------- Mediagg Server's container, and its services'
# The server in a container (mediagg-server-full's full-server/Dockerfile), which makes the services' containers beside it through Docker's
# socket: named <name>-<service>, labelled app.mediagg.full=<name>, on the network <name>, their settings in the volume
# <name>-services. The socket's path is the one where Docker runs: on a Mac, inside the engine's virtual machine.
server_engine() { engine_raise; }
server_docker() {
    version="$($DOCKER version --format '{{.Server.Version}}' 2>/dev/null </dev/null || true)"
    major="${version%%.*}"
    case "$major" in "" | *[!0-9]*) return 0 ;; esac
    if [ "$major" -lt "$DOCKER_OLDEST" ]; then
        fail "Docker $version is too old: $PRODUCT needs version $DOCKER_OLDEST or later. Update Docker, then run this again."
    fi
}
# The folders an earlier server read outside the location, as this one is given them.
earlier_reads() {
    printf '%s\n' "$earlier_mounts" | sed -n 's#^/existing/#/data/library/#p' | while IFS= read -r folder; do
        if [ -n "$location" ]; then case "${folder#*=}/" in "$location"/*) continue ;; esac; fi
        printf '%s\n' "$folder"
    done
}
# The doors: Docker fixes a container's ports when it is made, so every service with a website is given one now.
server_ports() {
    had=",$(kept doors),"
    # Folders of an earlier server's outside the location, where this one has them: /data/library/films-1a2b3c4d=/its/folder, a line each.
    reads="$(sed -n 's/^read=//p' "$CONF" 2>/dev/null || true)"
    if [ -n "$earlier" ]; then
        reads="$(earlier_reads)"
    fi
    case "$had" in *"=$port,"*) fail "Port $port is in use by one of $PRODUCT's services." ;; esac
    # Those kept first: a service new in an update must not take one of theirs.
    used=" $port $SERVICE_PORTS $(printf '%s' "$had" | sed 's/[^,=]*=/ /g; s/,/ /g') "
    doors=""
    for door in $DOORS; do
        service="${door%=*}"
        case "$had" in
            *",$service="*) p="${had#*",$service="}" p="${p%%,*}" ;;
            *)
                p="$(free_port "${door#*=}")"
                while :; do case "$used" in *" $p "*) p="$(free_port $((p + 1)))" ;; *) break ;; esac; done
                used="$used$p "
                ;;
        esac
        doors="${doors:+$doors,}$service=$p"
    done
}
server_keep() {
    printf 'doors=%s\n' "$doors"
    if [ -n "$reads" ]; then printf '%s\n' "$reads" | sed 's/^/read=/'; fi
}
# Where the container's folders are on this computer.
server_paths() {
    printf '/data/kit=%s;/data/media=%s' "$DATA" "$media"
    if [ -n "$location" ]; then printf ';/data/library/place=%s' "$location"; fi
    if [ -n "$reads" ]; then printf '%s\n' "$reads" | while IFS= read -r folder; do printf ';%s' "$folder"; done; fi
}
server_network() {
    if [ "$dry_run" = true ]; then say "Would make the Docker network $NAME, for the services."; return 0; fi
    if $DOCKER network inspect "$NAME" >/dev/null 2>&1 </dev/null; then return 0; fi
    $DOCKER network create "$NAME" >/dev/null </dev/null || fail "Docker could not make the network $NAME."
}
server_run() { # what runs it: docker, or show for --dry-run
    set -- "$@" -d --name "$NAME" --restart unless-stopped --network "$NAME" -p "$port:$port"
    for door in $(printf '%s' "$doors" | tr , ' '); do set -- "$@" -p "${door#*=}:${door#*=}"; done
    set -- "$@" -v "$DATA:/data/kit" -v "$media:/data/media" -v "$NAME-services:/services" \
        -v /var/run/docker.sock:/var/run/docker.sock
    if [ -n "$location" ]; then
        # Writable, for the media folder to be moved there. rslave: a drive mounted in it later is seen.
        if [ "$OS" = linux ]; then mode=":rslave"; else mode=""; fi
        set -- "$@" -v "$location:/data/library/place$mode"
    fi
    if [ -n "$reads" ]; then
        volumes=""
        if [ -n "$location" ]; then volumes=/data/library/place; fi
        while IFS= read -r folder; do
            set -- "$@" -v "${folder#*=}:${folder%%=*}:ro"
            volumes="${volumes:+$volumes:}${folder%%=*}"
        done <<READS
$reads
READS
        set -- "$@" -e KIT_VOLUMES="$volumes"
    fi
    "$@" -e FULL_NAME="$NAME" -e FULL_UID="$(id -u)" -e FULL_GID="$(id -g)" -e FULL_DOORS="$doors" \
        -e KIT_PORT="$port" -e KIT_NAME="$(default_server_name "$computer" "$PRODUCT")" \
        -e KIT_ADDRESSES="$addresses" -e KIT_HOST_PATHS="$(server_paths)" -e TZ="${zone:-Etc/UTC}" "$IMAGE"
}
# The services' containers, by the label the server gives them: another install's have another name in it.
services() { $DOCKER ps "$@" --filter "label=app.mediagg.full=$NAME" --format '{{.Names}}' 2>/dev/null </dev/null; }
server_status() {
    if all="$(services -a)"; then
        printf '  Services: %s of %s running\n' "$(services | grep -c . || true)" "$(printf '%s' "$all" | grep -c . || true)"
    fi
}
# After the server, which would start them again; at its own start it does.
server_stopped() {
    left="$(services)" || fail "Docker did not say which services are running."
    if [ -z "$left" ]; then return 0; fi
    $DOCKER stop --time 60 $left >/dev/null 2>&1 </dev/null || fail "The services could not all be stopped."
}
server_removed() {
    left="$(services -a)" || fail "Docker did not say which services there are."
    if [ -n "$left" ]; then $DOCKER rm -fv $left >/dev/null </dev/null || fail "The services could not all be removed. Run this again."; fi
    if $DOCKER volume inspect "$NAME-services" >/dev/null 2>&1 </dev/null; then
        $DOCKER volume rm "$NAME-services" >/dev/null </dev/null || fail "The services' settings could not be removed: the Docker volume $NAME-services."
    fi
    if $DOCKER network inspect "$NAME" >/dev/null 2>&1 </dev/null; then
        $DOCKER network rm "$NAME" >/dev/null 2>&1 </dev/null || say "The Docker network $NAME is in use by another container, and was kept."
    fi
}
# ---------------------------------------------------------------- installing, or updating
# The owner's account, asked for before anything is downloaded; kept in memory only, and given on standard input.
choose_owner() {
    owner="" password=""
    if [ -f "$DATA/owner.json" ] || [ "${earlier_known:-false}" = true ] || ! terminal; then return 0; fi
    question "The owner's account, for signing in to $PRODUCT" >/dev/tty
    ask_line "Username" "$(id -un)"
    owner="$answer"
    while :; do
        ask_secret "Password (at least 8 characters)"
        password="$answer"
        if [ "${#password}" -lt 8 ]; then printf 'At least 8 characters.\n' >/dev/tty; continue; fi
        ask_secret "Password again"
        if [ "$answer" = "$password" ]; then break; fi
        printf 'They are not the same.\n' >/dev/tty
    done
}
install() {
    facts
    updating=false
    if set_up; then updating=true; fi
    earlier_find
    if [ -n "$earlier" ]; then location="$earlier_place"; else choose_location; fi
    if [ "$dry_run" = false ]; then choose_owner; fi
    server_engine
    if [ "$dry_run" = false ]; then docker_ready; server_docker; fi
    if [ -n "$earlier" ]; then media="$earlier_media" port="$earlier_port"; else choose_media; port="$(kept port)"; fi
    if [ -n "$port_given" ]; then
        if [ "$port_given" != "$port" ] && "port_taken_$OS" "$port_given"; then fail "Port $port_given is in use on this computer."; fi
        port="$port_given"
    elif [ -z "$port" ]; then
        port="$(free_port 7979)"
    fi
    server_ports

    if [ "$dry_run" = true ]; then
        say "Would run on: $(runtime_name)"
        if [ "$RUNTIME" = mediagg ] && ! engine_here; then say "Would set up Mediagg's engine in $ENGINE_HOME."; fi
        say "Would keep the server's files in $HERE, and media in $media."
        server_network
        server_run show "docker run"
        say "Would announce the server on the network."
        return 0
    fi

    make_folders
    if [ "$updating" = true ]; then step "Updating ${PRODUCT}…" "$PRODUCT is up to date"; else step "Installing ${PRODUCT}…" "Installed $PRODUCT"; fi
    if [ -z "${MEDIAGG_NO_PULL:-}" ]; then
        $DOCKER pull --quiet "$IMAGE" >/dev/null 2>&1 </dev/null || fail "$PRODUCT could not be downloaded. Check this computer is online, then run this again."
    fi
    if [ -n "$earlier" ]; then earlier_bring; fi
    # Kept before it starts: a run after a failure is for the same folders and ports. -v: only the image's unnamed volume.
    keep
    server_network
    $DOCKER rm -fv "$NAME" >/dev/null 2>&1 </dev/null || true
    server_run $DOCKER run >/dev/null </dev/null || fail "$PRODUCT did not start."
    if [ -n "$owner" ]; then
        printf '%s\n%s\n' "$owner" "$password" | $DOCKER exec -i "$NAME" $OWNER_COMMAND >/dev/null ||
            fail "The owner's account was not set. Run this again."
        password=""
    fi
    if [ -f "$DATA/owner.json" ]; then
        i=0
        until [ -n "$(hello "$port")" ]; do
            i=$((i + 1))
            if [ "$i" -gt 60 ]; then
                log="$DOCKER logs $NAME"
                # Its container goes when an earlier server is started again.
                if [ -n "$earlier" ]; then
                    log="$HOME/.mediagg/$NAME.log"
                    $DOCKER logs "$NAME" >"$log" 2>&1 </dev/null || true
                fi
                fail "$PRODUCT started but does not answer. Its log: $log"
            fi
            sleep 1
        done
    fi
    step_done
    if [ -n "$earlier" ]; then earlier_gone; fi
    docker_desktop_login
    if [ ! -f "$DATA/owner.json" ]; then
        say "$PRODUCT waits for its owner's account. Set it with:"
        # Mediagg's engine is not the Docker a terminal knows, if it knows one.
        if [ "$RUNTIME" = mediagg ]; then docker_typed="DOCKER_HOST=$(quoted "unix://$ENGINE_SOCKET") $(quoted "$ENGINE_DIR/bin/docker")"; else docker_typed="$DOCKER"; fi
        printf '\n    %s exec -it %s %s\n\n' "$docker_typed" "$NAME" "$OWNER_COMMAND"
        printf 'Then run this again, to announce it on the network.\n'
        return 0
    fi
    announce "$port"
    url="$(address)"
    printf '\n%s is running:\n\n    %s\n\n' "$PRODUCT" "$url"
    if [ "$updating" = true ]; then return 0; fi
    if [ "${earlier_known:-false}" = true ]; then
        printf 'Sign in as before. Phones and TVs paired with it still are.\n'
        return 0
    fi
    printf 'Sign in there, and open Devices for a code to pair a phone or TV.\n'
    if [ "$headless" = true ] || ! terminal; then return 0; fi
    if [ "$OS" = macos ]; then open "$url" 2>/dev/null || true; elif command -v xdg-open >/dev/null 2>&1; then xdg-open "$url" >/dev/null 2>&1 || true; fi
}
# Where a browser opens it: its address on the network, on this computer too. A browser's sign-in is for the address it was
# made at, and the server's own links (Open in Mediagg) are to that one, not to localhost.
address() {
    if [ -n "$addresses" ]; then printf 'http://%s:%s/' "${addresses%%,*}" "$port"; else printf 'http://localhost:%s/' "$port"; fi
}
runtime_name() {
    case "$OS:$RUNTIME" in macos:mediagg) printf "Mediagg's engine" ;; macos:*) printf 'Docker on this Mac' ;; *) printf 'Docker Engine' ;; esac
}

# ---------------------------------------------------------------- --status, --stop, --start, --uninstall
need_set_up() { set_up || fail "$PRODUCT is not set up here."; }
status() {
    need_set_up
    facts
    port="$(kept port)"
    state="$($DOCKER inspect -f '{{.State.Status}}' "$NAME" 2>/dev/null </dev/null || true)"
    say "$PRODUCT: ${state:-not running}"
    body="$(hello "$port")"
    if [ -n "$body" ]; then
        printf '  Address: %s\n  Version: %s\n' "$(address)" "$(printf '%s' "$body" | hello_field version)"
    fi
    printf '  Runs on: %s\n  Media: %s\n' "$(runtime_name)" "$(kept media)"
    if [ -n "$(kept location)" ]; then printf '  %s: %s\n' "$LOCATION_LABEL" "$(kept location)"; fi
    printf '  Announced on the network: %s\n' "$(cat "$HERE/announce.state" 2>/dev/null || echo no)"
    server_status
}
stop() {
    need_set_up
    $DOCKER stop "$NAME" >/dev/null 2>&1 </dev/null || fail "$PRODUCT could not be stopped, or is not running."
    server_stopped
    say "Stopped $PRODUCT. It stays stopped until: --start"
}
start() {
    need_set_up
    docker_ready
    $DOCKER start "$NAME" >/dev/null 2>&1 </dev/null || fail "$PRODUCT could not be started. Run the installer again to set it right."
    say "Started $PRODUCT."
}
uninstall() {
    need_set_up
    media="$(kept media)"
    say "This removes $PRODUCT, $REMOVED_WITH_IT. Your media stays in $media."
    if [ "$dry_run" = true ]; then return 0; fi
    if [ "$yes" = false ]; then
        terminal || fail "Add --yes to remove it without being asked."
        ask "Remove it?" || { say "Nothing was removed."; return 0; }
    fi
    docker_ready
    announce_gone
    if [ "$OS" = macos ]; then launch_agent_gone "app.mediagg.$NAME.login"; fi
    if $DOCKER inspect "$NAME" >/dev/null 2>&1 </dev/null; then
        $DOCKER rm -fv "$NAME" >/dev/null </dev/null || fail "$PRODUCT's container could not be removed."
    fi
    server_removed
    # On Linux what the container wrote is root's.
    $SUDO rm -rf "$HERE" || fail "Could not remove $HERE."
    say "Removed $PRODUCT."
    if [ "$OS:$RUNTIME" = macos:mediagg ]; then engine_gone; fi
}

# ---------------------------------------------------------------- what was asked
main() {
    command=install
    dry_run=false yes=false docker_wanted=false location_given="" port_given=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --status | --stop | --start | --uninstall) command="${1#--}" ;;
            --dry-run) dry_run=true ;;
            --yes) yes=true ;;
            --docker) docker_wanted=true ;;
            --location | --port)
                [ "$#" -gt 1 ] || fail "$1 needs a value after it."
                if [ "$1" = --location ]; then location_given="$2"; else port_given="$2"; fi
                shift
                ;;
            *) fail "Unknown option: $1. There are --location, --port, --docker, --dry-run, --status, --stop, --start and --uninstall (with --yes)." ;;
        esac
        shift
    done
    case "$NAME" in "" | *[!a-z0-9-]* | -*) fail "MEDIAGG_NAME takes small letters, digits and hyphens." ;; esac
    case "$port_given" in
        "") ;;
        *[!0-9]* | ??????*) fail "--port takes a number from 1024 to 65535." ;;
        *) if [ "$port_given" -lt 1024 ] || [ "$port_given" -gt 65535 ]; then fail "--port takes a number from 1024 to 65535."; fi ;;
    esac
    computer_os
    if [ "$command" = install ]; then earlier_runtime; fi
    docker_which
    "$command"
}
main "$@"
