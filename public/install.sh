#!/bin/sh
# Mediagg Server — installs Docker if it is missing, then starts the manager, which does the rest
# in your browser.
#
#   curl -fsSL https://mediagg.app/install.sh | sh
#   curl -fsSL https://mediagg.app/install.sh | sh -s -- --lite          Mediagg Server Lite, unasked
#   curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall    removes everything it put here, both editions
#   sh install.sh --dry-run                                               prints the `docker run`, changes nothing
#
# Its first question is which: Mediagg Server, or Mediagg Server Lite — one container, the bible's
# docs/11-lite-server.md. MEDIAGG_EDITION (full or lite) or --lite answers it ahead; once one is set
# up here, a run again is for that one and asks nothing.
#
# Running it again is safe: it restarts the manager on the newest version and keeps everything.
# macOS and Linux; Windows follows. What differs between them is in the functions below, named by
# platform — the manager itself is the same container on both.
set -eu

IMAGE="${MEDIAGG_IMAGE:-ghcr.io/m3ugoat/mediagg-arr-stack:latest}"
STACK_HOME="${MEDIAGG_STACK_HOME:-$HOME/MediaggStack}"
NAME="mediagg-manager"
NETWORK="mediagg"
# Mediagg Server Lite: one container, its folder at /data. MEDIAGG_IMAGE replaces its image too.
LITE_IMAGE="${MEDIAGG_IMAGE:-ghcr.io/m3ugoat/mediagg-arr-stack-lite:latest}"
LITE_HOME="${MEDIAGG_LITE_HOME:-$HOME/MediaggLite}"
LITE_NAME="${MEDIAGG_LITE_NAME:-mediagg-lite}"

say() { printf '\033[1m%s\033[0m\n' "$*"; }
fail() { printf '\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
ask() { printf '%s [y/N] ' "$1"; read -r answer </dev/tty 2>/dev/null || answer=""; [ "$answer" = "y" ] || [ "$answer" = "Y" ]; }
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

EDITION="${MEDIAGG_EDITION:-}"
uninstall=false
dry_run=false
yes=false
delete_media_flag=false
for option in "$@"; do
    case "$option" in
        --uninstall) uninstall=true ;;
        --lite) EDITION=lite ;;
        --dry-run) dry_run=true ;;
        --yes) yes=true ;;
        --delete-media) delete_media_flag=true ;;
        *) fail "Unknown option: $option. There are --lite, --dry-run and --uninstall (with --yes and --delete-media)." ;;
    esac
done

case "$(uname -s)" in
    Darwin) OS=macos ;;
    Linux) OS=linux ;;
    *) fail "Mediagg Server installs on macOS and Linux for now." ;;
esac

# On Linux, Docker is the system's: the script asks sudo for what needs it, and runs `docker` itself
# through sudo until the user's new docker group takes effect at their next sign-in.
SUDO=""
DOCKER="docker"
if [ "$OS" = linux ]; then
    if [ "$(id -u)" = 0 ]; then
        if [ -n "${SUDO_USER:-}" ]; then
            fail "Run this as yourself, without sudo — it asks for sudo when it needs it, and your films should be yours, not root's."
        fi
    else
        SUDO="sudo"
    fi
    if ! docker info >/dev/null 2>&1 && command -v docker >/dev/null 2>&1 && [ -n "$SUDO" ]; then
        DOCKER="sudo docker"
    fi
else
    PATH="$PATH:/Applications/Docker.app/Contents/Resources/bin"
fi

# ---------------------------------------------------------------- uninstalling
# One uninstall, whichever is here — never a question of which: Mediagg Server and Mediagg Server Lite,
# found by their containers' label (app.mediagg.stack) and their folders, default, given (MEDIAGG_STACK_HOME,
# MEDIAGG_LITE_HOME) or recorded in ~/.mediagg/installed. `--lite` beside `--uninstall` changes nothing: an
# old command copied from somewhere still works, and means the same.
#
# In this order, each step fine with what is gone already, so a run again finishes what one left:
#   1. what starts it with the computer or keeps it awake: login items, systemd units;
#   2. containers, their volumes, the network, and the images Mediagg pulled — Docker's, and the engine's
#      through the engine's own socket, never Docker Desktop's;
#   3. the settings folders (~/MediaggStack, ~/MediaggLite), and the media too if you said so;
#   4. on a Mac, Mediagg's engine: its VM, stopped and deleted, and ~/.mediagg-engine with every image;
#      the Mac app's own data; then ~/.mediagg/installed, last;
#   5. what was removed and what was kept, with full paths.
#
# Questions, all asked before anything is removed, and only in a terminal that can answer (/dev/tty):
#   - "Delete your films, series and music in <paths> too?" — No unless you answer y;
#   - on Linux, only when the record says Mediagg installed Docker: "Docker was installed by Mediagg.
#     Remove it too?" — No unless you answer y. Docker Desktop, or a Docker you installed, is never touched.
# No terminal (a pipe without /dev/tty, a script, the Mac app) or --yes: no questions, their defaults —
# everything removed, media kept. --delete-media deletes the media Mediagg made too. Folders you already
# had and added — Lite's films, series and music folders, a media folder a change left behind
# (/data/library/previous), the full stack's existing folders — are never deleted, whatever the answers.
# On Linux sudo is asked once, only when something needs it; without it, what can be is removed and the
# rest named. --dry-run prints all of it, asks nothing and changes nothing.
manifest="$HOME/.mediagg/installed"
# record KEY VALUE: one line of what this installer put on the computer, for --uninstall to find.
record() {
    [ "$dry_run" = false ] || return 0
    mkdir -p "$(dirname "$manifest")" 2>/dev/null || return 0
    grep -qxF "$1=$2" "$manifest" 2>/dev/null || printf '%s=%s\n' "$1" "$2" >>"$manifest"
}
recorded() { sed -n "s/^$1=//p" "$manifest" 2>/dev/null || true; }
# Each line of every argument, once, without a trailing slash.
lines() { printf '%s\n' "$@" | grep . | sed 's#\(.\)/*$#\1#' | awk '!seen[$0]++' || true; }
# The real path of a folder, its links followed; one not there stays as given.
canonical() {
    if [ -d "$1" ]; then (cd "$1" 2>/dev/null && pwd -P) || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi
}
# keep_list: folders never deleted, as given and as real paths. is_kept: one of them; inside_kept: in
# one; holds_kept: one is in it.
is_kept() { printf '%s\n' "$keep_list" | grep -qxF "$1"; }
inside_kept() {
    P="$1" awk '$0 != "" && index(ENVIRON["P"], $0 "/") == 1 { n = 1 } END { exit !n }' <<EOF
$keep_list
EOF
}
holds_kept() {
    P="$1/" awk 'index($0, ENVIRON["P"]) == 1 { n = 1 } END { exit !n }' <<EOF
$keep_list
EOF
}
# Never the root, the home folder, or a folder that holds the home folder.
safe_target() {
    case "$1" in "" | / | "$HOME") return 1 ;; esac
    case "$HOME/" in "$1"/*) return 1 ;; esac
    return 0
}
deletable() { safe_target "$1" && ! is_kept "$1" && ! inside_kept "$1"; }
# Deletes [1], all but the kept folders in it: what holds one is gone into, and left if not empty.
delete_tree() {
    if is_kept "$1"; then return 0; fi
    if [ -L "$1" ] || [ ! -d "$1" ] || ! holds_kept "$1"; then
        $rm_ -rf "$1" 2>/dev/null || true
        return 0
    fi
    for entry in "$1"/* "$1"/.[!.]* "$1"/..?*; do
        if [ -e "$entry" ] || [ -L "$entry" ]; then delete_tree "$entry"; fi
    done
    $rmdir_ "$1" 2>/dev/null || true
}
# The paths of the existing folders in a state file ("existing": [{"path": …}]), one per line.
existing_in() {
    [ -r "$1" ] || return 0
    awk '
        !on && /"existing": \[/ && !/\]/ { on = 1; match($0, /^ */); indent = RLENGTH; next }
        on { match($0, /^ */); if (RLENGTH == indent && $0 ~ /^ *\]/) { on = 0; next } }
        on && /"path": "/ { sub(/^[^"]*"path": "/, ""); sub(/",? *$/, ""); gsub(/\\"/, "\""); gsub(/\\\\/, "\\"); print }
    ' "$1"
}
json_string() { sed -n "s/^ *\"$1\": \"\\(.*\\)\",\\{0,1\\} *\$/\\1/p" | head -1; }
# Downloads in progress in qBittorrent, asked inside its container with the stack's login: a number, or
# nothing when it cannot be asked.
downloading() {
    U="$3" P="$4" && export U P && "$1" exec -e U -e P "$2" sh -c '
        conf="$(find /config /data/manager/qbittorrent -name qBittorrent.conf 2>/dev/null | head -1)"
        port="$(sed -n "s/^WebUI\\\\Port=//p" "$conf" 2>/dev/null | head -1)"
        b="http://127.0.0.1:${port:-8080}"
        if command -v curl >/dev/null 2>&1; then
            jar="$(mktemp)"
            curl -fsS -c "$jar" -H "Referer: $b" --data-urlencode "username=$U" --data-urlencode "password=$P" "$b/api/v2/auth/login" >/dev/null &&
                curl -fsS -b "$jar" "$b/api/v2/torrents/info?filter=downloading"
            rm -f "$jar"
        else
            sid="$(wget -S -q -O /dev/null --header "Referer: $b" --post-data "username=$U&password=$P" "$b/api/v2/auth/login" 2>&1 |
                sed -n "s/.*[Ss]et-[Cc]ookie: *\(SID=[^;]*\).*/\1/p" | head -1)"
            [ -n "$sid" ] && wget -q -O - --header "Cookie: $sid" "$b/api/v2/torrents/info?filter=downloading"
        fi' 2>/dev/null | grep -o '"hash"' | wc -l | tr -d ' '
}
# Mediagg Server for macOS runs tailcat on the Mac itself, by a runner that outlives the app (tailcat.rs):
# runner.stop asks it to stop its servers and go; one that does not is stopped by its pid.
stop_tailcat_runner() {
    [ -d "$1" ] || return 0
    : >"$1/runner.stop" 2>/dev/null || return 0
    i=0
    while [ -f "$1/runner.json" ] && [ "$i" -lt 10 ]; do
        i=$((i + 1))
        sleep 1
    done
    for pid in $(tr -c '0-9' ' ' <"$1/runner.json" 2>/dev/null || true); do
        case "$(ps -p "$pid" -o comm= 2>/dev/null || true)" in
            *tailcat* | *mediagg-server* | *"Mediagg Server"*) kill "$pid" 2>/dev/null || true ;;
        esac
    done
}
# Docker as get.docker.com installed it, when Mediagg ran that: its packages, repository and data.
remove_docker_linux() {
    $SUDO systemctl disable --now docker.service docker.socket containerd.service >/dev/null 2>&1 || true
    packages="docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras docker-model-plugin"
    if command -v apt-get >/dev/null 2>&1; then
        # shellcheck disable=SC2086
        $SUDO apt-get purge -y -qq $packages >/dev/null 2>&1 || true
        $SUDO rm -f /etc/apt/sources.list.d/docker.list /etc/apt/sources.list.d/docker.sources /etc/apt/keyrings/docker.asc /etc/apt/keyrings/docker.gpg
    elif command -v dnf >/dev/null 2>&1; then
        # shellcheck disable=SC2086
        $SUDO dnf remove -y -q $packages >/dev/null 2>&1 || true
        $SUDO rm -f /etc/yum.repos.d/docker-ce.repo
    fi
    $SUDO rm -rf /var/lib/docker /var/lib/containerd
    for user in $(recorded docker-group); do $SUDO gpasswd -d "$user" docker >/dev/null 2>&1 || true; done
}

uninstall_everything() {
    interactive=false
    if [ "$dry_run" = false ] && [ "$yes" = false ] && { : </dev/tty; } 2>/dev/null; then interactive=true; fi
    rm_="rm"
    rmdir_="rmdir"
    left=""

    # Linux: sudo once, up front, only when something needs it — a Docker reached only through sudo, the
    # systemd units, or files root owns in a folder (Lite runs as root in its container).
    if [ "$OS" = linux ] && [ -n "$SUDO" ] && [ "$dry_run" = false ]; then
        need_sudo=false
        if [ "$DOCKER" = "sudo docker" ] || [ -f /etc/systemd/system/mediagg-awake.path ]; then need_sudo=true; fi
        if lines "$STACK_HOME" "$LITE_HOME" "$(recorded home)" | while IFS= read -r home; do
            [ -d "$home" ] && [ -n "$(find "$home" ! -user "$(id -u)" -print 2>/dev/null | head -1)" ] && echo root
        done | grep -q root; then need_sudo=true; fi
        if [ -n "$(recorded docker)" ]; then need_sudo=true; fi
        if [ "$need_sudo" = true ]; then
            if [ "$interactive" = true ] && say "Removing Mediagg Server needs sudo for some of it." && sudo -v </dev/tty; then
                :
            elif ! sudo -n true 2>/dev/null; then
                say "Without sudo: what can be removed without it is, and the rest is named at the end."
                SUDO=""
                DOCKER="docker"
            fi
        fi
        rm_="$SUDO rm"
        rmdir_="$SUDO rmdir"
    fi

    # ---- what is here
    engine_home="${MEDIAGG_ENGINE_HOME:-$(recorded engine | tail -1)}"
    engine_home="${engine_home:-$HOME/.mediagg-engine}"
    engine_socket="$engine_home/engine/sock/docker.sock"
    engine_limactl=""
    for candidate in "${MEDIAGG_ENGINE_LIMACTL:-}" "/Applications/Mediagg Server.app/Contents/Resources/engine/bin/limactl" \
        "$HOME/Applications/Mediagg Server.app/Contents/Resources/engine/bin/limactl"; do
        if [ -n "$candidate" ] && [ -x "$candidate" ]; then engine_limactl="$candidate" && break; fi
    done
    engine_there=false
    if [ "$OS" = macos ] && [ -d "$engine_home" ]; then engine_there=true; fi
    # The engine's own docker, beside its limactl, for a Mac without Docker Desktop.
    if [ -n "$engine_limactl" ]; then PATH="$PATH:$(dirname "$engine_limactl")"; fi
    app_data="$HOME/Library/Application Support/app.mediagg.server"
    agents="$HOME/Library/LaunchAgents"

    # Docker as this computer has it — Docker Desktop or a system Docker — and the engine: each by its own
    # socket, so the Mac app's DOCKER_HOST (the engine's) never sends Docker Desktop's work to it.
    own_docker() {
        if [ "${DOCKER_HOST:-}" = "unix://$engine_socket" ]; then
            env -u DOCKER_HOST -u DOCKER_CONFIG $DOCKER "$@"
        else
            $DOCKER "$@"
        fi
    }
    engine_docker() { DOCKER_HOST="unix://$engine_socket" DOCKER_CONFIG="$engine_home/_docker" docker "$@"; }
    answers() { "$1" version --format '{{.Server.Version}}' >/dev/null 2>&1; }

    homes="$(lines "$STACK_HOME" "$LITE_HOME" "$(recorded home)")"
    homes_here="$(printf '%s\n' "$homes" | while IFS= read -r h; do if [ -n "$h" ] && [ -d "$h" ]; then printf '%s\n' "$h"; fi; done)"
    added=""
    if [ "$OS" = macos ]; then
        for item in app.mediagg.arrstack app.mediagg.arrstack.awake app.mediagg.lite $(recorded launchagent); do
            if [ -f "$agents/$item.plist" ]; then added="$added $item"; fi
        done
        added="$(lines $added | tr '\n' ' ')"
    fi
    units=""
    if [ "$OS" = linux ]; then
        for unit in mediagg-awake.path mediagg-awake.service $(recorded systemd); do
            if [ -f "/etc/systemd/system/$unit" ]; then units="$units $unit"; fi
        done
        units="$(lines $units | tr '\n' ' ')"
    fi

    # Docker Desktop not running, when it may hold Mediagg's containers: they would come back the next time
    # it starts, their folders gone. So it is started to remove them, and quit again after.
    started_desktop=false
    if [ "$OS" = macos ] && [ -d /Applications/Docker.app ] && ! answers own_docker; then
        desktop_used=false
        if [ -f "$agents/app.mediagg.lite.plist" ] || grep -q "Docker" "$agents/app.mediagg.arrstack.plist" 2>/dev/null ||
            grep -qx desktop "$app_data/engine" 2>/dev/null || { [ "$engine_there" = false ] && [ -n "$homes_here" ]; }; then
            desktop_used=true
        fi
        if [ "$desktop_used" = true ]; then
            if [ "$dry_run" = true ]; then
                say "Would start Docker Desktop, to remove Mediagg's containers in it, and quit it after."
            else
                say "Starting Docker Desktop, to remove Mediagg's containers in it…"
                open -g -j -a Docker 2>/dev/null || true
                i=0
                until answers own_docker || [ "$i" -gt 60 ]; do
                    i=$((i + 1))
                    sleep 2
                done
                if answers own_docker; then started_desktop=true; fi
            fi
        fi
    elif [ "$OS" = linux ] && [ "$dry_run" = false ] && command -v docker >/dev/null 2>&1 && ! answers own_docker; then
        $SUDO systemctl start docker >/dev/null 2>&1 || true
    fi
    # The engine's VM stopped: its containers go with it, and nothing in it is read.
    dockers=""
    if answers own_docker; then dockers="own"; fi
    if [ "$engine_there" = true ] && [ -S "$engine_socket" ] && answers engine_docker; then dockers="$dockers engine"; fi

    media_list="$(recorded media)"
    keep_list="$(recorded existing)"
    own_containers=""
    engine_containers=""
    own_images=""
    in_progress=0
    for d in $dockers; do
        dk="${d}_docker"
        names="$($dk ps -a --filter label=app.mediagg.stack --format '{{.Names}}' 2>/dev/null || true)"
        for name in "$NAME" "$LITE_NAME"; do
            if $dk inspect -f '{{.Id}}' "$name" >/dev/null 2>&1; then names="$names
$name"; fi
        done
        names="$(lines $names)"
        [ -n "$names" ] || continue
        images=""
        for name in $names; do
            images="$images
$($dk inspect -f '{{.Config.Image}}' "$name" 2>/dev/null || true)"
        done
        if [ "$d" = own ]; then own_containers="$names" && own_images="$(lines "$images" "$IMAGE" "$LITE_IMAGE")"; else engine_containers="$names"; fi
        # Lite's folders, as its container has them: the media folder at /data/media; folders of yours
        # under /data/library — films, series, music, a media folder a change left behind — and in HOST_PATHS.
        mounts="$($dk inspect -f '{{range .Mounts}}{{.Destination}}={{.Source}}{{"\n"}}{{end}}' "$LITE_NAME" 2>/dev/null || true)"
        host_paths="$($dk inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$LITE_NAME" 2>/dev/null | sed -n 's/^HOST_PATHS=//p' | tr ';' '\n' || true)"
        media_list="$media_list
$(printf '%s\n%s\n' "$mounts" "$host_paths" | sed -n 's#^/data/media=##p')"
        keep_list="$keep_list
$(printf '%s\n%s\n' "$mounts" "$host_paths" | sed -n 's#^/data/library/[^=]*=##p')"
        # Downloads under way, from qBittorrent itself, when it can be asked.
        if printf '%s\n' "$names" | grep -qxF "$LITE_NAME"; then
            state_text="$($dk exec "$LITE_NAME" cat /data/manager/state.json 2>/dev/null || true)"
            qbit="$LITE_NAME"
        else
            state_text="$(cat "$STACK_HOME/manager/state.json" 2>/dev/null || true)"
            qbit="$(printf '%s\n' "$names" | grep qbittorrent | head -1 || true)"
        fi
        if [ -n "$qbit" ] && [ -n "$state_text" ]; then
            user="$(printf '%s\n' "$state_text" | json_string username)"
            pass="$(printf '%s\n' "$state_text" | json_string qbittorrentPassword)"
            if [ -z "$pass" ]; then pass="$(printf '%s\n' "$state_text" | json_string password)"; fi
            n="$(downloading "$dk" "$qbit" "$user" "$pass" || true)"
            in_progress=$((in_progress + ${n:-0}))
        fi
    done
    while IFS= read -r home; do
        [ -n "$home" ] || continue
        if [ -d "$home/media" ]; then media_list="$media_list
$home/media"; fi
        if [ -f "$home/manager/state.json" ]; then
            media_list="$media_list
$(sed -n 's/.*"mediaFolder": "\(.*\)".*/\1/p' "$home/manager/state.json" 2>/dev/null | head -1)"
            keep_list="$keep_list
$(existing_in "$home/manager/state.json")"
        fi
    done <<EOF
$homes_here
EOF
    keep_list="$(lines "$(printf '%s\n' "$keep_list" | grep . | while IFS= read -r k; do printf '%s\n' "$k"; canonical "$k"; done)")"
    # A media folder is one Mediagg made: never your home folder, never one of yours, never inside one.
    media_list="$(printf '%s\n' "$media_list" | grep . | while IFS= read -r m; do
        c="$(canonical "$m")"
        if [ -d "$c" ] && deletable "$c"; then printf '%s\n' "$c"; fi
    done | awk '!seen[$0]++')"

    if [ -z "$homes_here$own_containers$engine_containers$added$units" ] && [ "$engine_there" = false ] &&
        [ ! -d "$app_data" ] && [ ! -f "$manifest" ]; then
        say "Nothing of Mediagg Server's is on this computer."
        exit 0
    fi

    # ---- the plan, and the questions, before anything is removed
    say "Uninstalling Mediagg Server — everything it put on this computer:"
    if [ -n "$homes_here" ]; then printf '%s\n' "$homes_here" | while IFS= read -r home; do printf '  Found: %s\n' "$home"; done; fi
    if [ -n "$own_containers$engine_containers" ]; then
        printf '  Found: containers %s\n' "$(lines $own_containers $engine_containers | paste -sd, - | sed 's/,/, /g')"
    fi
    if [ "$engine_there" = true ]; then printf "  Found: Mediagg's engine, in %s\n" "$engine_home"; fi
    if [ "$in_progress" -gt 0 ]; then say "$in_progress downloads in progress will stop."; fi
    if [ -n "$media_list" ]; then printf '%s\n' "$media_list" | while IFS= read -r m; do printf '  Media folder: %s\n' "$m"; done; fi

    delete_media="$delete_media_flag"
    if [ -n "$media_list" ] && [ "$delete_media" = false ] && [ "$interactive" = true ] &&
        ask "Delete your films, series and music in $(printf '%s\n' "$media_list" | paste -sd, - | sed 's/,/, /g') too?"; then
        delete_media=true
    fi
    remove_docker=false
    docker_by_mediagg=false
    if [ "$OS" = linux ] && [ "$(recorded docker | tail -1)" = installed-by-mediagg ] && command -v docker >/dev/null 2>&1; then
        docker_by_mediagg=true
        if [ "$interactive" = true ] && ask "Docker was installed by Mediagg. Remove it too?"; then remove_docker=true; fi
    fi
    if [ "$delete_media" = false ] && [ -n "$media_list" ]; then keep_list="$(lines "$keep_list" "$media_list")"; fi
    targets="$(lines "$(printf '%s\n' "$homes_here" | grep . | while IFS= read -r h; do canonical "$h"; done)" "$(if [ "$delete_media" = true ]; then printf '%s\n' "$media_list"; fi)")"
    targets="$(printf '%s\n' "$targets" | grep . | while IFS= read -r t; do if deletable "$t"; then printf '%s\n' "$t"; fi; done)"

    for item in $added; do printf '  Removes: %s\n' "$agents/$item.plist"; done
    for unit in $units; do printf '  Removes: /etc/systemd/system/%s\n' "$unit"; done
    if [ -n "$own_containers" ]; then
        printf '  Removes: containers %s, their volumes, the network %s, and the images Mediagg pulled\n' "$(printf '%s\n' "$own_containers" | paste -sd, - | sed 's/,/, /g')" "$NETWORK"
    fi
    if [ -n "$engine_containers" ]; then
        printf "  Removes: in Mediagg's engine, containers %s\n" "$(printf '%s\n' "$engine_containers" | paste -sd, - | sed 's/,/, /g')"
    fi
    if [ -n "$targets" ]; then printf '%s\n' "$targets" | while IFS= read -r t; do printf '  Deletes: %s\n' "$t"; done; fi
    if [ "$engine_there" = true ]; then printf "  Stops and deletes Mediagg's engine: its VM, every image in it, and %s\n" "$engine_home"; fi
    if [ "$OS" = macos ] && [ -d "$app_data" ]; then printf "  Deletes: %s\n" "$app_data"; fi
    if [ "$remove_docker" = true ]; then printf '  Removes: Docker, which Mediagg installed, with its images and containers (/var/lib/docker)\n'; fi
    if [ -n "$keep_list" ]; then printf '%s\n' "$keep_list" | while IFS= read -r k; do
        if printf '%s\n' "$media_list" | grep -qxF "$k"; then
            printf '  Keeps: %s — your films, series and music\n' "$k"
        elif [ -e "$k" ] && [ "$(canonical "$k")" = "$k" ]; then
            printf '  Keeps: %s — a folder you already had\n' "$k"
        fi
    done; fi
    if [ "$dry_run" = true ]; then
        if [ "$docker_by_mediagg" = true ]; then say "Docker was installed by Mediagg: a terminal would ask whether to remove it too (No unless y)."; fi
        say "Dry run: nothing was changed."
        exit 0
    fi

    # ---- 1. starting with the computer, keeping it awake
    for item in $added; do
        launchctl bootout "gui/$(id -u)" "$agents/$item.plist" 2>/dev/null || true
        rm -f "$agents/$item.plist"
    done
    if [ -n "$units" ]; then
        # shellcheck disable=SC2086
        $SUDO systemctl disable --now $units >/dev/null 2>&1 || true
        for unit in $units; do $SUDO rm -f "/etc/systemd/system/$unit" 2>/dev/null || true; done
        $SUDO systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    if [ "$OS" = macos ]; then stop_tailcat_runner "$app_data/tailcat"; fi
    # ---- 2. containers, volumes, network, images
    for d in $dockers; do
        dk="${d}_docker"
        if [ "$d" = own ]; then names="$own_containers"; else names="$engine_containers"; fi
        [ -n "$names" ] || continue
        say "Removing the containers…"
        # shellcheck disable=SC2086
        $dk rm -f -v $names >/dev/null 2>&1 || true
        $dk volume rm "$LITE_NAME-qbittorrent" >/dev/null 2>&1 || true
        volumes="$($dk volume ls -q --filter label=app.mediagg.stack 2>/dev/null || true)"
        # shellcheck disable=SC2086
        if [ -n "$volumes" ]; then $dk volume rm $volumes >/dev/null 2>&1 || true; fi
        $dk network rm "$NETWORK" >/dev/null 2>&1 || true
        # An image another container of yours still uses is not removed. The engine's go with it.
        if [ "$d" = own ]; then for image in $own_images; do own_docker rmi "$image" >/dev/null 2>&1 || true; done; fi
        left_over="$($dk ps -aq --filter label=app.mediagg.stack 2>/dev/null || true)"
        if [ -n "$left_over" ]; then left="$left
containers labelled app.mediagg.stack ($d Docker)"; fi
    done
    if [ "$started_desktop" = true ]; then osascript -e 'quit app "Docker"' >/dev/null 2>&1 || true; fi
    # ---- 3. the settings folders, and the media if asked
    if [ -n "$targets" ]; then
        say "Deleting the settings folders…"
        printf '%s\n' "$targets" | while IFS= read -r t; do delete_tree "$t"; done
        left="$left
$(printf '%s\n' "$targets" | while IFS= read -r t; do if [ -e "$t" ] && ! holds_kept "$t"; then printf '%s\n' "$t"; fi; done)"
    fi
    # ---- 4. Mediagg's engine, the Mac app's data, the record
    if [ "$engine_there" = true ]; then
        say "Stopping and deleting Mediagg's engine…"
        if [ -n "$engine_limactl" ]; then
            for instance in $(LIMA_HOME="$engine_home" "$engine_limactl" list -q 2>/dev/null || echo engine); do
                LIMA_HOME="$engine_home" "$engine_limactl" stop -f "$instance" >/dev/null 2>&1 || true
                LIMA_HOME="$engine_home" "$engine_limactl" delete -f "$instance" >/dev/null 2>&1 || true
            done
        fi
        # The app gone already, or a VM that would not stop: its processes, by the folder they run from.
        pids="$(pgrep -f "$engine_home" 2>/dev/null || true)"
        if [ -n "$pids" ]; then
            # shellcheck disable=SC2086
            kill $pids 2>/dev/null || true
            sleep 3
            # shellcheck disable=SC2086
            kill -9 $(pgrep -f "$engine_home" 2>/dev/null || true) 2>/dev/null || true
        fi
        rm -rf "$engine_home" 2>/dev/null || true
        if [ -e "$engine_home" ]; then left="$left
$engine_home"; fi
    fi
    if [ "$OS" = macos ]; then
        rm -rf "$app_data" "$HOME/Library/Caches/app.mediagg.server" "$HOME/Library/WebKit/app.mediagg.server" \
            "$HOME/Library/HTTPStorages/app.mediagg.server" "$HOME/Library/Saved Application State/app.mediagg.server.savedState" 2>/dev/null || true
    fi
    if [ "$remove_docker" = true ]; then
        if [ -n "$SUDO" ] || [ "$(id -u)" = 0 ]; then
            say "Removing Docker…"
            remove_docker_linux
        else
            left="$left
Docker (removing it needs sudo)"
        fi
    fi
    # The record goes last, so a run that stopped part way still finds the rest. When media was kept, it
    # keeps only that and the folders of yours: a run again with --delete-media still never deletes them.
    left="$(printf '%s\n' "$left" | grep . || true)"
    if [ -z "$left" ]; then
        kept_record="$(
            printf '%s\n' "$keep_list" | while IFS= read -r k; do
                if [ -e "$k" ] && ! printf '%s\n' "$media_list" | grep -qxF "$k"; then printf 'existing=%s\n' "$k"; fi
            done
            printf '%s\n' "$media_list" | while IFS= read -r m; do if [ -n "$m" ] && [ -e "$m" ]; then printf 'media=%s\n' "$m"; fi; done
        )"
        if printf '%s\n' "$kept_record" | grep -q '^media='; then
            mkdir -p "$(dirname "$manifest")" 2>/dev/null && printf '%s\n' "$kept_record" >"$manifest" 2>/dev/null || true
        else
            rm -f "$manifest"
            rmdir "$(dirname "$manifest")" 2>/dev/null || true
        fi
    fi

    # ---- 5. what was removed, and what was kept
    say "Mediagg Server is uninstalled."
    if [ -n "$targets" ]; then printf '%s\n' "$targets" | while IFS= read -r t; do
        if [ ! -e "$t" ]; then
            printf '  Deleted: %s\n' "$t"
        elif holds_kept "$t"; then
            printf '  Deleted: %s, all but the folders kept in it\n' "$t"
        fi
    done; fi
    if [ "$engine_there" = true ] && [ ! -e "$engine_home" ]; then printf "  Deleted: Mediagg's engine, %s\n" "$engine_home"; fi
    if [ -n "$keep_list" ]; then
        say "Kept:"
        printf '%s\n' "$keep_list" | while IFS= read -r k; do
            if [ -e "$k" ] && [ "$(canonical "$k")" = "$k" ]; then printf '  %s\n' "$k"; fi
        done
    fi
    if [ -n "$left" ]; then
        say "Not removed (run this again, with sudo where it needs it):"
        printf '%s\n' "$left" | grep . | while IFS= read -r l; do printf '  %s\n' "$l"; done
    fi
    if [ "$OS" = macos ]; then
        if [ -d /Applications/Docker.app ]; then say "Docker Desktop stays; remove it from Applications if nothing else uses it."; fi
        if [ -d "/Applications/Mediagg Server.app" ]; then say "Move Mediagg Server from Applications to the Bin."; fi
    elif [ "$remove_docker" = false ] && command -v docker >/dev/null 2>&1; then
        say "Docker stays installed; other things may use it."
    fi
    exit 0
}
if [ "$uninstall" = true ]; then uninstall_everything; fi

# ---------------------------------------------------------------- which Mediagg Server
# The first question — unless one of them is set up here already and the other is not: then this run
# is for that one. Without a terminal to ask in, the full stack, as before Lite; so too for Mediagg Server
# for macOS (MEDIAGG_ENGINE_LIMACTL), which is the full stack's.
if [ -z "$EDITION" ] && [ -n "${MEDIAGG_ENGINE_LIMACTL:-}" ]; then EDITION=full; fi
if [ -z "$EDITION" ]; then
    full_there=false
    lite_there=false
    if [ -f "$STACK_HOME/manager/state.json" ]; then full_there=true; fi
    if [ -f "$LITE_HOME/manager/state.json" ] || [ -d "$LITE_HOME/manager" ]; then lite_there=true; fi
    EDITION=full
    if [ "$lite_there" = true ] && [ "$full_there" = false ]; then
        EDITION=lite
    elif [ "$full_there" = "$lite_there" ] &&
        printf '\033[1m%s\033[0m\n  1  %s\n  2  %s\n' "Which Mediagg Server?" "Mediagg Server" "Mediagg Server Lite" 2>/dev/null >/dev/tty; then
        while :; do
            printf '1 or 2 (Enter for 1): ' >/dev/tty
            read -r answer </dev/tty 2>/dev/null || answer=""
            case "$answer" in
                "" | 1) break ;;
                2) EDITION=lite && break ;;
            esac
        done
    fi
fi
case "$EDITION" in
    full) ;;
    lite) IMAGE="$LITE_IMAGE" ;;
    *) fail "MEDIAGG_EDITION is \"$EDITION\": it must be full or lite." ;;
esac

# Is Lite set up already, and is there a state file? On Linux Lite runs as root, so its state file may be
# unreadable here: then the container is asked (it is root inside), a stopped one through a throw-away
# `docker run` of the image if that is on this computer. A stopped container whose answer cannot be had
# counts as set up: a wrong "running" line harms less than a wrong "set it up" link and token.
lite_probe() {
    lite_claimed=false
    lite_has_state=false
    lite_decided="the state file"
    check='f=/data/manager/state.json; [ -f "$f" ] || exit 2; grep -q "\"dashboardPasswordHash\": \"[^\"]" "$f"'
    if [ -r "$state" ]; then
        lite_has_state=true
        if grep -q '"dashboardPasswordHash": "[^"]' "$state" 2>/dev/null; then lite_claimed=true; fi
        return 0
    fi
    running="$($DOCKER inspect -f '{{.State.Running}}' "$LITE_NAME" 2>/dev/null || true)"
    code=""
    case "$running" in
        true)
            lite_decided="the running container"
            $DOCKER exec "$LITE_NAME" sh -c "$check" >/dev/null 2>&1 && code=0 || code=$?
            ;;
        false)
            lite_decided="the stopped container"
            code=0
            if $DOCKER image inspect "$IMAGE" >/dev/null 2>&1; then
                lite_decided="the stopped container's folder, read through its image"
                $DOCKER run --rm --entrypoint sh -v "$LITE_HOME:/data:ro" "$IMAGE" -c "$check" >/dev/null 2>&1 && code=0 || code=$?
            fi
            ;;
    esac
    case "$code" in
        0) lite_has_state=true; lite_claimed=true ;;
        1) lite_has_state=true ;;
        2 | "") ;;
        *) if [ "$running" = false ]; then lite_has_state=true; lite_claimed=true; fi ;;
    esac
}

# ---------------------------------------------------------------- can it run here
if [ "$OS" = linux ]; then
    # Every image the stack runs is published for 64-bit Intel/AMD and 64-bit ARM, nothing else. A
    # Raspberry Pi with a 64-bit kernel under a 32-bit system says aarch64 to uname, so ask dpkg.
    arch="$(dpkg --print-architecture 2>/dev/null || uname -m)"
    case "$arch" in
        amd64 | x86_64 | arm64 | aarch64) ;;
        *) fail "Mediagg Server needs a 64-bit system ($arch here). On a Raspberry Pi, that is the 64-bit Raspberry Pi OS." ;;
    esac
fi

# A computer set up from another one — over SSH, or with no screen — is reached by its address from
# the start: its page goes on the home network straight away, and the link printed is that address.
headless=false
if [ "$OS" = linux ]; then
    if [ -n "${SSH_CONNECTION:-}" ] || [ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then headless=true; fi
fi

# ---------------------------------------------------------------- where the media goes
# Asked first, so the manager is only ever given this folder and its own — never the whole home
# folder, which made macOS ask about Dropbox, Desktop and drives the user never pointed it at. Kept
# from the last run once the stack is set up.
QUESTION="Which drive or folder may Mediagg Server use? Your media goes in it, or already is. It will only ever see this folder."
pick_folder_macos() {
    if [ -n "${SSH_CONNECTION:-}" ] || ! command -v osascript >/dev/null 2>&1; then ask_folder; return 0; fi
    say "Choose the drive or folder Mediagg Server may use — your media goes in it, or already is. It will only ever see that one." >&2
    osascript -e "POSIX path of (choose folder with prompt \"$QUESTION\" default location (path to movies folder))" 2>/dev/null || true
}
pick_folder_linux() {
    if [ "$headless" = false ] && command -v zenity >/dev/null 2>&1; then
        say "Choose the drive or folder Mediagg Server may use — your media goes in it, or already is. It will only ever see that one." >&2
        zenity --file-selection --directory --title="$QUESTION" --filename="$HOME/Videos/" 2>/dev/null || true
        return 0
    fi
    ask_folder
}
# Asked in the terminal. Under `curl | sh` the script is stdin, so the answer comes from the terminal
# itself. bash's own line editor where there is bash: Tab completes a path, as at a prompt; the
# answer goes through a file, since its editing is drawn on the terminal.
ask_folder() {
    { printf '\033[1m%s\033[0m\n' "$QUESTION"; } >/dev/tty 2>/dev/null || return 0
    read_path "A folder (Tab completes), or Enter for $STACK_HOME/media: "
}
read_path() {
    if command -v bash >/dev/null 2>&1; then
        answer_file="$(mktemp)"
        bash -c 'read -e -r -p "$1" a && printf %s "$a" >"$2"' _ "$1" "$answer_file" </dev/tty >/dev/tty 2>/dev/tty || true
        answer="$(cat "$answer_file" 2>/dev/null || true)"
        rm -f "$answer_file"
    else
        printf '%s' "$1" >/dev/tty
        read -r answer </dev/tty 2>/dev/null || answer=""
    fi
    printf '%s' "$answer"
}
# A path as typed — ~, or relative to here — made absolute, without its last /.
absolute() {
    case "$1" in
        "~") path="$HOME" ;;
        "~/"*) path="$HOME/${1#"~/"}" ;;
        "" | /*) path="$1" ;;
        *) path="$PWD/$1" ;;
    esac
    printf '%s' "${path%/}"
}
# Lite: folders of films, series and music already on this computer, mounted read-only at
# /data/library/<kind>, where the wizard's boxes for them name them. Mediagg never writes into a folder
# that was already there. Asked only at the first install, in the terminal; MEDIAGG_FILMS, MEDIAGG_SERIES
# and MEDIAGG_MUSIC give them ahead, or later.
ask_existing() {
    while :; do
        folder="$(absolute "$(read_path "$1 (Tab completes), or Enter for none: ")")"
        if [ -z "$folder" ] || [ -d "$folder" ]; then
            printf '%s' "$folder"
            return 0
        fi
        printf '%s is not a folder.\n' "$folder" >/dev/tty
    done
}
# Mediagg only writes into a folder that is new or empty, or holds nothing but what Mediagg made there
# itself — or is the one this install already uses ($2). One of yours, with files in it, is refused.
check_media_folder() {
    [ "$1" != "$2" ] && [ -d "$1" ] || return 0
    foreign="$(ls -A "$1" 2>/dev/null | grep -v -x -e movies -e tv -e music -e audiobooks -e podcasts -e downloads -e torrents -e media -e .DS_Store || true)"
    [ -z "$foreign" ] || fail "$1 already has files in it, and Mediagg never writes into a folder that was already there. Choose a new folder, for example $1/mediagg."
}
# The folder this one replaces, when it has anything in it: kept, and read, as a folder you already have.
has_files() { [ -d "$1" ] && [ -n "$(ls -A "$1" 2>/dev/null || true)" ]; }
previous_media=""
if [ "$EDITION" = full ]; then
    state="$STACK_HOME/manager/state.json"
    media="${MEDIAGG_MEDIA:-}"
    old_media=""
    if [ -f "$state" ]; then
        old_media="$(sed -n 's/.*"mediaFolder": "\(.*\)".*/\1/p' "$state" | head -1)"
    fi
    if [ -z "$media" ]; then media="$old_media"; fi
    if [ -z "$media" ]; then media="$("pick_folder_$OS")"; fi
    media="$(absolute "$media")"
    if [ -z "$media" ]; then
        media="$STACK_HOME/media"
        say "Using $media for your films and series."
    fi
    # Once set up, the folder is the one the server was set up with: moving everything is not offered yet.
    if [ -n "$old_media" ] && [ "$media" != "$old_media" ]; then
        fail "Mediagg Server is set up with $old_media, and changing that folder is not offered yet. Run this again without MEDIAGG_MEDIA."
    fi
    check_media_folder "$media" "$old_media"
    if [ "$dry_run" = false ]; then
        mkdir -p "$media" 2>/dev/null || fail "Cannot create $media. Choose a folder you can write to — for a drive, its folder under /media or /mnt."
        [ -w "$media" ] || fail "Cannot write to $media. Choose a folder you can write to."
    fi
    case "$media" in
        /Volumes/*) say "macOS may ask once whether Docker can use that drive — it is the folder you just chose." ;;
    esac
else
    state="$LITE_HOME/manager/state.json"
    lite_probe
    if [ "$dry_run" = true ]; then
        if [ "$lite_claimed" = true ]; then
            say "Mediagg Server Lite is set up already (from $lite_decided): no setup token."
        else
            say "Mediagg Server Lite is not set up yet (from $lite_decided): a setup token."
        fi
    fi
    # The folder new files go in: kept from the container that runs now, else asked once, else Lite's own.
    old_media=""
    if [ "$lite_has_state" = true ] || [ -n "$($DOCKER inspect -f '{{.Id}}' "$LITE_NAME" 2>/dev/null || true)" ]; then
        old_media="$($DOCKER inspect -f '{{range .Mounts}}{{if eq .Destination "/data/media"}}{{.Source}}{{end}}{{end}}' "$LITE_NAME" 2>/dev/null || true)"
        if [ -z "$old_media" ]; then old_media="$LITE_HOME/media"; fi
    fi
    media="$(absolute "${MEDIAGG_MEDIA:-}")"
    if [ -z "$media" ] && [ -n "$old_media" ]; then media="$old_media"; fi
    if [ -z "$media" ] && [ "$lite_has_state" = false ] &&
        { printf '\033[1m%s\033[0m\n' "Where new films, series and music go, and downloads (a new or empty folder):"; } 2>/dev/null >/dev/tty; then
        media="$(absolute "$(read_path "A folder (Tab completes), or Enter for $LITE_HOME/media: ")")"
    fi
    if [ -z "$media" ]; then media="$LITE_HOME/media"; fi
    check_media_folder "$media" "$old_media"
    if [ -n "$old_media" ] && [ "$media" != "$old_media" ] && has_files "$old_media"; then previous_media="$old_media"; fi
    lite_films="$(absolute "${MEDIAGG_FILMS:-}")"
    lite_series="$(absolute "${MEDIAGG_SERIES:-}")"
    lite_music="$(absolute "${MEDIAGG_MUSIC:-}")"
    lite_asked=false
    if [ "$lite_has_state" = false ] && [ -z "$lite_films$lite_series$lite_music" ] &&
        { printf '\033[1m%s\033[0m\n' "Folders you already have, which Mediagg Server Lite only reads:"; } 2>/dev/null >/dev/tty; then
        lite_asked=true
        lite_films="$(ask_existing Films)"
        lite_series="$(ask_existing Series)"
        lite_music="$(ask_existing Music)"
    fi
    for folder in "$lite_films" "$lite_series" "$lite_music"; do
        if [ -n "$folder" ] && [ ! -d "$folder" ]; then fail "$folder is not a folder."; fi
        case "$folder" in
            /Volumes/*) say "macOS may ask once whether Docker can use that drive — it is the folder you just chose." ;;
        esac
    done
fi

# ---------------------------------------------------------------- Docker
install_docker_macos() {
    if command -v docker >/dev/null 2>&1 || [ -d /Applications/Docker.app ]; then return 0; fi
    case "$(uname -m)" in arm64) arch=arm64 ;; *) arch=amd64 ;; esac
    say "Mediagg Server runs on Docker Desktop, which is not installed. Installing it now."
    say "Your Mac will ask for your password once."
    dmg="$(mktemp -d)/Docker.dmg"
    curl -fL --progress-bar "https://desktop.docker.com/mac/main/$arch/Docker.dmg" -o "$dmg"
    sudo hdiutil attach -nobrowse -quiet "$dmg"
    sudo /Volumes/Docker/Docker.app/Contents/MacOS/install --accept-license --user="$(id -un)" </dev/tty
    sudo hdiutil detach -quiet /Volumes/Docker
    # Recorded, not removed by --uninstall: Docker Desktop is an app of its own, which other things use.
    record docker-desktop installed-by-mediagg
    rm -f "$dmg"
}
start_docker_macos() {
    if docker info >/dev/null 2>&1; then return 0; fi
    # Mediagg's own engine (the desktop app's choice): start its VM, not Docker Desktop.
    if [ -n "${MEDIAGG_ENGINE_LIMACTL:-}" ]; then
        say "Starting Mediagg's engine…"
        LIMA_HOME="${MEDIAGG_ENGINE_HOME:?}" "$MEDIAGG_ENGINE_LIMACTL" start engine --tty=false >/dev/null 2>&1 ||
            fail "Mediagg's engine did not start. Open Mediagg Server, or choose Docker Desktop in it."
        return 0
    fi
    say "Starting Docker Desktop…"
    open -a Docker
    i=0
    until docker info >/dev/null 2>&1; do
        i=$((i + 1))
        [ "$i" -gt 90 ] && fail "Docker Desktop did not start. Open it once from Applications, then run this again."
        sleep 2
    done
}
# Docker Engine, from Docker's own install script — it knows Debian, Ubuntu, Raspberry Pi OS, Fedora
# and the rest. Started with the computer by systemd, so the stack is back after a restart with
# nobody signed in.
install_docker_linux() {
    if command -v docker >/dev/null 2>&1; then return 0; fi
    say "Mediagg Server runs on Docker, which is not installed. Installing it now with Docker's own install script."
    if [ -n "$SUDO" ]; then say "It needs your password for sudo."; fi
    # Its own output is pages of versions and advice; kept, and shown only if it fails.
    log="$(mktemp)"
    if ! curl -fsSL https://get.docker.com | $SUDO sh >"$log" 2>&1; then
        tail -20 "$log" >&2
        fail "Docker's install script failed (all of its output: $log)."
    fi
    rm -f "$log"
    record docker installed-by-mediagg
    if [ -n "$SUDO" ]; then
        $SUDO usermod -aG docker "$(id -un)"
        record docker-group "$(id -un)"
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
    # The manager drives Docker through its socket, where a system Docker keeps it. Rootless Docker
    # and Docker Desktop for Linux keep theirs elsewhere.
    [ -S /var/run/docker.sock ] || fail "Mediagg Server needs Docker Engine's socket at /var/run/docker.sock. Rootless Docker and Docker Desktop for Linux are not supported yet."
}
if [ "$dry_run" = false ]; then
    "install_docker_$OS"
    "start_docker_$OS"
fi

# ---------------------------------------------------------------- after a restart, and staying awake
# The dashboard's "Keep this computer awake" switch: the manager is in a container and cannot ask
# the computer for anything, so it only creates or deletes a file, and what is added here keeps the
# computer awake while that file exists.
awake_flag="$STACK_HOME/manager/keep-awake"
# Stopped in the Mediagg Server app: nothing starts it at login until it is started again. Running this
# script starts it, so the file goes.
stopped_flag="$STACK_HOME/stopped"
no_start_flag="$STACK_HOME/manager/no-start-at-login"
if [ "$EDITION" = full ] && [ "$dry_run" = false ]; then rm -f "$stopped_flag"; fi
add_items_macos() {
    # Docker Desktop does not start at sign-in unless told to, and its own setting lives in a file
    # macOS will not let a script touch. So a login item of ours opens it, hidden; every container is
    # `restart: unless-stopped`, so once Docker is up the whole stack is back without anyone asking.
    # With Mediagg's own engine (the desktop app passes MEDIAGG_ENGINE_LIMACTL and MEDIAGG_ENGINE_HOME),
    # the login item starts that engine instead.
    # Not when the server was stopped in the Mediagg Server app (until it is started there), nor when
    # "Start with this Mac" is off — the app's menu and the stack's Settings make or remove that file.
    agent="$HOME/Library/LaunchAgents/app.mediagg.arrstack.plist"
    mkdir -p "$HOME/Library/LaunchAgents"
    stopped_xml="$(printf '%s' "$stopped_flag" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
    no_start_xml="$(printf '%s' "$no_start_flag" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
    if [ -n "${MEDIAGG_ENGINE_LIMACTL:-}" ]; then
        engine_xml="$(printf '%s' "$MEDIAGG_ENGINE_LIMACTL" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
        home_xml="$(printf '%s' "${MEDIAGG_ENGINE_HOME:?}" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
        cat >"$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>app.mediagg.arrstack</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/sh</string>
        <string>-c</string>
        <string>[ -e "\$0" ] || [ -e "\$1" ] || exec "\$2" start engine --tty=false</string>
        <string>$stopped_xml</string>
        <string>$no_start_xml</string>
        <string>$engine_xml</string>
    </array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>LIMA_HOME</key>
        <string>$home_xml</string>
    </dict>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
PLIST
    else
        cat >"$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>app.mediagg.arrstack</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/sh</string>
        <string>-c</string>
        <string>[ -e "\$0" ] || [ -e "\$1" ] || exec /usr/bin/open -g -j -a Docker</string>
        <string>$stopped_xml</string>
        <string>$no_start_xml</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
PLIST
    fi
    launchctl bootout "gui/$(id -u)" "$agent" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$agent" 2>/dev/null || true
    record launchagent app.mediagg.arrstack

    # macOS's own caffeinate while the file exists — launchd starts it when the file appears, and it
    # ends within 20 seconds of the file going. -i stops idle sleep; -s system sleep, on mains power.
    awake_agent="$HOME/Library/LaunchAgents/app.mediagg.arrstack.awake.plist"
    awake_xml="$(printf '%s' "$awake_flag" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
    cat >"$awake_agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>app.mediagg.arrstack.awake</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/caffeinate</string>
        <string>-i</string>
        <string>-s</string>
        <string>/bin/sh</string>
        <string>-c</string>
        <string>while [ -e "\$0" ]; do sleep 20; done</string>
        <string>$awake_xml</string>
    </array>
    <key>KeepAlive</key>
    <dict>
        <key>PathState</key>
        <dict>
            <key>$awake_xml</key>
            <true/>
        </dict>
    </dict>
</dict>
</plist>
PLIST
    launchctl bootout "gui/$(id -u)" "$awake_agent" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$awake_agent" 2>/dev/null || true
    record launchagent app.mediagg.arrstack.awake
}
add_items_linux() {
    # Docker already starts with the computer (above). Staying awake is a path unit watching the
    # file and a service holding systemd's sleep inhibitor while it exists. A system unit, not a
    # user one, so it works with nobody signed in — which is how a home server usually is.
    inhibit="$(command -v systemd-inhibit || true)"
    if [ -z "$inhibit" ] || ! command -v systemctl >/dev/null 2>&1 || [ ! -d /run/systemd/system ]; then
        say "This computer does not run systemd, so Keep this computer awake will do nothing here."
        return 0
    fi
    # systemd reads \ and % in a unit file, and quotes with "; a path with those is left unwatched.
    case "$awake_flag" in
        *[\\%\"]*)
            say "Keep this computer awake cannot watch a folder named like $STACK_HOME."
            return 0
            ;;
    esac
    $SUDO tee /etc/systemd/system/mediagg-awake.path >/dev/null <<UNIT
[Unit]
Description=Mediagg Server: keep this computer awake while its page asks

[Path]
PathExists=$awake_flag
Unit=mediagg-awake.service

[Install]
WantedBy=multi-user.target
UNIT
    $SUDO tee /etc/systemd/system/mediagg-awake.service >/dev/null <<UNIT
[Unit]
Description=Mediagg Server: keeping this computer awake

[Service]
ExecStart=$inhibit --what=sleep:idle --who="Mediagg Server" --why="Serving films and series" --mode=block /bin/sh -c 'while [ -e "\$\$1" ]; do sleep 20; done' mediagg-awake "$awake_flag"
UNIT
    $SUDO systemctl daemon-reload
    $SUDO systemctl enable --now mediagg-awake.path >/dev/null 2>&1 || say "Could not start the keep-awake service; see: systemctl status mediagg-awake.path"
    record systemd mediagg-awake.path
    record systemd mediagg-awake.service
}
if [ "$EDITION" = full ] && [ "$dry_run" = false ]; then "add_items_$OS"; fi

# ---------------------------------------------------------------- what the manager is told
# A container cannot see the computer's own addresses, name or time zone, so they are found here
# and handed in.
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
# The ports a manager may take: the apps find a Mediagg Server by asking these three on the network
# (mediagg-kmp StackHello.PORTS, arr/stack/.../StackHandOff.kt) — the two lists must agree.
MANAGER_PORTS="7979 7980 7981"
# manager_port NAME: the manager's port, in MANAGER_PORTS. The one the container NAME already publishes
# stays, if it is in the list; otherwise the first free one. All taken by others: stops, nothing changed.
manager_port() {
    current="$($DOCKER port "$1" 7979/tcp 2>/dev/null | sed -n 's/.*:\([0-9][0-9]*\)$/\1/p' | head -1 || true)"
    for candidate in $MANAGER_PORTS; do
        if [ "$candidate" = "$current" ]; then echo "$candidate"; return 0; fi
    done
    for candidate in $MANAGER_PORTS; do
        if ! "port_taken_$OS" "$candidate" || $DOCKER port "$1" 2>/dev/null | grep -q ":$candidate\$"; then
            echo "$candidate"
            return 0
        fi
    done
    in_use=""
    for candidate in $MANAGER_PORTS; do in_use="$in_use $candidate"; done
    fail "Ports$in_use are all in use by other programs. The apps only look for Mediagg Server on these three, so it cannot be set up on another. Stop what uses one of them, then run this again."
}
"facts_$OS"
addresses="$(printf '%s\n' $addresses | awk '!seen[$0]++' | grep -E '^(192\.168|10\.|172\.(1[6-9]|2[0-9]|3[01])\.)' | paste -sd, - || true)"

# The page is up: wait for it, then print its link — a one-time setup link while it is unclaimed — and open it.
started() {
    i=0
    until curl -fs -o /dev/null "http://127.0.0.1:$port/login"; do
        i=$((i + 1))
        [ "$i" -gt 60 ] && fail "$not_started See: $DOCKER logs $container"
        sleep 1
    done

    host=localhost
    also=""
    if [ "$page_on_network" = true ]; then
        host="${addresses%%,*}"
        # A name reads better than a number, and survives the router handing out a new address; the
        # number is printed too, for a phone or network that does not resolve .local names.
        if [ -n "${local_name:-}" ]; then
            if [ -n "$host" ]; then also="$host"; fi
            host="$local_name"
        fi
        if [ -z "$host" ]; then host="$(hostname).local"; fi
    fi
    say ""
    if [ -n "$token" ]; then
        url="http://$host:$port/setup?token=$token"
        if [ "$headless" = true ]; then
            say "$title is running. On a computer or phone on the same network, open this link to set it up"
            say "(it works once, for 30 minutes):"
        else
            say "$title is running. Open this link to set it up (it works once, for 30 minutes):"
        fi
    else
        url="http://$host:$port/"
        say "$title is running:"
    fi
    printf '\n    %s\n' "$url"
    if [ -n "$also" ]; then printf '    (or %s)\n' "$(printf '%s' "$url" | sed "s#//$host:#//$also:#")"; fi
    printf '\n'
    say "Your films and series go in: $media"
    if [ -n "$kept" ]; then say "$kept"; fi
    if [ "$DOCKER" = "sudo docker" ]; then
        say "To use docker without sudo yourself, sign out and back in once. The stack does not need it."
    fi
    if [ -z "${MEDIAGG_NO_OPEN:-}" ]; then
        if [ "$OS" = macos ]; then
            open "$url" 2>/dev/null || true
        elif [ "$headless" = false ] && command -v xdg-open >/dev/null 2>&1; then
            xdg-open "$url" >/dev/null 2>&1 || true
        fi
    fi
}

# ---------------------------------------------------------------- Mediagg Server Lite
# One container (the bible's docs/11-lite-server.md): the manager, qBittorrent-nox, gonic and tailcat in it.
# No Docker socket, no network of its own, and no share port to publish: tailcat runs inside it. Its page
# is on the network from the start. qBittorrent's profile is in a volume, not the folder: on a folder
# Docker Desktop shares from the Mac, qBittorrent quits (open issue 126).
install_lite() {
    # The name it was given stays; at first, the computer's with Lite after it, apart from a full stack's here.
    lite_name="$($DOCKER inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$LITE_NAME" 2>/dev/null | sed -n 's/^HOST_NAME=//p' | head -1 || true)"
    if [ -z "$lite_name" ]; then lite_name="$computer Lite"; fi
    # The folders it read before stay, unless given anew.
    mounts="$($DOCKER inspect -f '{{range .Mounts}}{{.Destination}}={{.Source}}{{"\n"}}{{end}}' "$LITE_NAME" 2>/dev/null || true)"
    if [ -z "$lite_films" ]; then lite_films="$(printf '%s\n' "$mounts" | sed -n 's#^/data/library/films=##p')"; fi
    if [ -z "$lite_series" ]; then lite_series="$(printf '%s\n' "$mounts" | sed -n 's#^/data/library/series=##p')"; fi
    if [ -z "$lite_music" ]; then lite_music="$(printf '%s\n' "$mounts" | sed -n 's#^/data/library/music=##p')"; fi

    # Folders a change of the media folder left behind, kept read-only: /data/library/previous, previous-2…
    lite_previous="$(printf '%s\n' "$mounts" | sed -n 's#^\(/data/library/previous[^=]*\)=\(.*\)#\1=\2#p')"
    new_previous=""
    if [ -n "$previous_media" ]; then
        n=$(($(printf '%s' "$lite_previous" | grep -c . || true) + 1))
        new_previous="/data/library/previous"
        if [ "$n" -gt 1 ]; then new_previous="$new_previous-$n"; fi
        lite_previous="$(printf '%s\n%s=%s' "$lite_previous" "$new_previous" "$previous_media" | grep .)"
    fi

    port="$(manager_port "$LITE_NAME")" || exit 1
    # The peers' port for downloads, TCP and UDP.
    peer=6881
    while "port_taken_$OS" "$peer" && ! $DOCKER port "$LITE_NAME" 2>/dev/null | grep -q ":$peer\$"; do
        peer=$((peer + 1))
    done

    token=""
    if [ "$lite_claimed" = false ]; then
        token="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 20)"
        if [ "$dry_run" = true ]; then token="<one-time token>"; fi
    fi

    set -- -d --name "$LITE_NAME" --restart unless-stopped \
        -p "$port:7979" -p "$peer:6881" -p "$peer:6881/udp" \
        -v "$LITE_HOME:/data" \
        -v "$LITE_NAME-qbittorrent:/data/manager/qbittorrent"
    if [ "$media" != "$LITE_HOME/media" ]; then set -- "$@" -v "$media:/data/media"; fi
    for pair in $(printf '%s' "$lite_previous" | tr ' ' '\001'); do
        pair="$(printf '%s' "$pair" | tr '\001' ' ')"
        set -- "$@" -v "${pair#*=}:${pair%%=*}:ro"
    done
    if [ -n "$lite_films" ]; then set -- "$@" -v "$lite_films:/data/library/films:ro"; fi
    if [ -n "$lite_series" ]; then set -- "$@" -v "$lite_series:/data/library/series:ro"; fi
    if [ -n "$lite_music" ]; then set -- "$@" -v "$lite_music:/data/library/music:ro"; fi
    # Where the mounts are on this computer, so the page names a folder by its real path.
    host_paths="/data=$LITE_HOME"
    if [ "$media" != "$LITE_HOME/media" ]; then host_paths="$host_paths;/data/media=$media"; fi
    for pair in $(printf '%s' "$lite_previous" | tr ' ' '\001'); do
        pair="$(printf '%s' "$pair" | tr '\001' ' ')"
        host_paths="$host_paths;$pair"
    done
    if [ -n "$lite_films" ]; then host_paths="$host_paths;/data/library/films=$lite_films"; fi
    if [ -n "$lite_series" ]; then host_paths="$host_paths;/data/library/series=$lite_series"; fi
    if [ -n "$lite_music" ]; then host_paths="$host_paths;/data/library/music=$lite_music"; fi
    set -- "$@" \
        -e HOST_OS="$OS" \
        -e HOST_USER="$(id -un)" \
        -e HOST_PATHS="$host_paths" \
        -e TZ="${zone:-Etc/UTC}" \
        -e SETUP_TOKEN="$token" \
        -e HOST_ADDRESSES="$addresses" \
        -e HOST_NAME="$lite_name" \
        -e HOST_LOCAL_NAME="${local_name:-}" \
        -e MANAGER_PORT="$port" \
        ${new_previous:+-e PREVIOUS_MEDIA="$new_previous"} \
        "$IMAGE"
    if [ "$dry_run" = true ]; then
        show "docker run" "$@"
        return 0
    fi

    mkdir -p "$media" 2>/dev/null || fail "Cannot create $media. Choose a folder you can write to."
    mkdir -p "$LITE_HOME" 2>/dev/null || fail "Cannot create $LITE_HOME. Set MEDIAGG_LITE_HOME to a folder you can write to."
    if [ -z "${MEDIAGG_NO_PULL:-}" ]; then
        say "Downloading Mediagg Server Lite…"
        $DOCKER pull --quiet "$IMAGE" >/dev/null
    fi
    $DOCKER rm -f "$LITE_NAME" >/dev/null 2>&1 || true
    $DOCKER run "$@" >/dev/null
    if [ "$OS" = macos ]; then lite_login_item_macos; fi
    # For --uninstall: Lite's folder and media folder, and the folders of yours it reads, never deleted.
    record home "$LITE_HOME"
    record media "$media"
    printf '%s\n' "$lite_films" "$lite_series" "$lite_music" | grep . | while IFS= read -r folder; do record existing "$folder"; done
    printf '%s\n' "$lite_previous" | sed -n 's#^[^=]*=##p' | while IFS= read -r folder; do record existing "$folder"; done

    page_on_network="$headless"
    title="Mediagg Server Lite"
    container="$LITE_NAME"
    not_started="Mediagg Server Lite did not start."
    kept=""
    started
    if [ "$lite_asked" = false ] && [ -z "$lite_films$lite_series$lite_music" ]; then
        say "To add folders you already have, run this again with MEDIAGG_FILMS, MEDIAGG_SERIES or MEDIAGG_MUSIC set to them."
    fi
}
# Docker Desktop opened at sign-in, so the container is back after a restart (it is unless-stopped) — as the
# full stack's login item does. Not for another Docker (DOCKER_HOST) or Mediagg's engine, which start themselves.
lite_login_item_macos() {
    if [ -n "${DOCKER_HOST:-}" ] || [ -n "${MEDIAGG_ENGINE_LIMACTL:-}" ]; then return 0; fi
    agent="$HOME/Library/LaunchAgents/app.mediagg.lite.plist"
    mkdir -p "$HOME/Library/LaunchAgents"
    cat >"$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>app.mediagg.lite</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/open</string>
        <string>-g</string>
        <string>-j</string>
        <string>-a</string>
        <string>Docker</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
PLIST
    launchctl bootout "gui/$(id -u)" "$agent" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$agent" 2>/dev/null || true
    record launchagent app.mediagg.lite
}
if [ "$EDITION" = lite ]; then
    install_lite
    exit 0
fi

# ---------------------------------------------------------------- the manager
if [ "$dry_run" = false ]; then
    mkdir -p "$STACK_HOME/manager"
    $DOCKER network inspect "$NETWORK" >/dev/null 2>&1 || $DOCKER network create "$NETWORK" >/dev/null
    if [ -z "${MEDIAGG_NO_PULL:-}" ]; then
        say "Downloading Mediagg Server…"
        $DOCKER pull --quiet "$IMAGE" >/dev/null
    fi
fi

# A token only while the stack is unclaimed; afterwards the page asks for the login instead.
token=""
if ! grep -q '"dashboardPasswordHash": "[^"]' "$state" 2>/dev/null; then
    token="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 20)"
    if [ "$dry_run" = true ]; then token="<one-time token>"; fi
fi

# With Mediagg's own engine, ports other programs on this Mac listen on — Docker Desktop's, say: inside
# the engine's VM they look free, and a service put there would never be reached. Lima's own (limactl)
# are the stack's, and left out.
busy_ports=""
if [ "$OS" = macos ] && [ -n "${MEDIAGG_ENGINE_LIMACTL:-}" ]; then
    busy_ports="$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 && $1 != "limactl" { n = split($9, a, ":"); print a[n] }' | sort -un | paste -sd, - || true)"
fi

port="$(manager_port "$NAME")" || exit 1

# Sharing through tailcat (PROTOCOL.md): tailcat runs on the computer's own network, where it can ask
# the router for a port and use IPv6, rather than behind Docker's NAT (and on a Mac the VM's) — with
# Mediagg's own engine, Mediagg Server for macOS runs it; on Linux, the manager runs it in containers of
# its own on the host's network. Either way it reaches the manager's share port where Docker publishes
# it: on this computer's loopback only. Docker Desktop on a Mac keeps tailcat in the manager's container.
share_mode=""
if [ -n "${MEDIAGG_ENGINE_LIMACTL:-}" ]; then
    share_mode=TAILCAT_ON_HOST
elif [ "$OS" = linux ]; then
    share_mode=TAILCAT_SIDECAR
fi
if [ -n "$share_mode" ]; then
    # Outside MANAGER_PORTS: a share port there would take one from a Lite on this computer.
    share=7982
    while "port_taken_$OS" "$share" && ! $DOCKER port "$NAME" 2>/dev/null | grep -q ":$share\$"; do
        share=$((share + 1))
    done
fi

# Set up from another computer once, it stays reached that way, whichever session runs this again:
# its links are all at the network address.
page_on_network="$headless"
if grep -q '"pageOnNetwork": true' "$state" 2>/dev/null; then page_on_network=true; fi

# Phones and TVs keep reaching it after a re-run if they were let in before.
bind=127.0.0.1
if grep -q '"network": true' "$state" 2>/dev/null || [ "$page_on_network" = true ]; then bind=0.0.0.0; fi
set -- -d --name "$NAME" --restart unless-stopped \
    --network "$NETWORK" \
    --label app.mediagg.stack=manager \
    -p "$bind:$port:7979" \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -v "$STACK_HOME:$STACK_HOME" \
    -e STACK_HOME="$STACK_HOME" \
    -e HOST_OS="$OS" \
    -e HOST_USER="$(id -un)" \
    -e PUID="$(id -u)" -e PGID="$(id -g)" \
    -e TZ="${zone:-Etc/UTC}" \
    -e BROWSE_ROOTS="$media" \
    -e MEDIA_FOLDER="$media" \
    -e SETUP_TOKEN="$token" \
    -e HOST_ADDRESSES="$addresses" \
    -e HOST_NAME="$computer" \
    -e HOST_LOCAL_NAME="${local_name:-}" \
    -e MANAGER_PORT="$port" \
    -e PAGE_ON_NETWORK="$page_on_network" \
    -e HOST_BUSY_PORTS="$busy_ports"
if [ -n "$share_mode" ]; then set -- "$@" -p "127.0.0.1:$share:7980" -e "$share_mode=true" -e "SHARE_PORT=$share"; fi
set -- "$@" "$IMAGE"
if [ "$dry_run" = true ]; then
    show "docker run" "$@"
    exit 0
fi
$DOCKER rm -f "$NAME" >/dev/null 2>&1 || true
$DOCKER run "$@" >/dev/null
# For --uninstall: the stack's folder, its media folder, and Mediagg's engine when it runs on it.
record home "$STACK_HOME"
record media "$media"
if [ -n "${MEDIAGG_ENGINE_HOME:-}" ]; then record engine "$MEDIAGG_ENGINE_HOME"; fi

title="Mediagg Server"
container="$NAME"
not_started="The manager did not start."
kept="Your password and every service's API key are kept in: $state (only your account can read it)"
started
