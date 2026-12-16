#!/bin/sh
# Mediagg Server and Mediagg Server Lite — installs Docker if it is missing, then starts the manager, which
# does the rest in your browser.
#
#   curl -fsSL https://mediagg.app/install.sh | sh                       Mediagg Server Lite (recommended), or asks which
#   curl -fsSL https://mediagg.app/install.sh | sh -s -- --lite          Mediagg Server Lite, unasked
#   curl -fsSL https://mediagg.app/install.sh | sh -s -- --full          Mediagg Server (the full edition), unasked
#   curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall --lite    removes Mediagg Server Lite, and only it
#   curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall --full    removes Mediagg Server, and only it
#   curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall --all     removes both, and what they share
#   sh install.sh --dry-run                                               prints the `docker run`, changes nothing
#   … | sh -s -- --status                  each server here: running or not, its address, version, whether it is announced on the network, what it runs on
#   … | sh -s -- --stop / --start          stops or starts one edition (--lite, --full) or both (--all); Mediagg's
#                                          engine stops with the last edition running in it
#   … | sh -s -- --add-command             adds the edition's own command: mediagg-server-lite or mediagg-server,
#                                          with status, start, stop, update and uninstall (asks for sudo)
#
# On a Mac it runs on Mediagg's own engine: Docker Engine in a small Linux VM (Lima, Apple's Virtualization
# framework), in ~/.mediagg-engine, downloaded and checked by this script — nothing else to install. --docker
# runs it on Docker Desktop instead (installed if missing). A server already set up stays on what it runs
# on. --engine-cpus N and --engine-memory GiB size the engine's VM. On Linux it runs on Docker Engine.
#
# Its first question is which: Mediagg Server Lite (recommended, the default, one container, the bible's
# docs/11-lite-server.md), or Mediagg Server. Enter, or no terminal to ask in, means Mediagg Server Lite.
# MEDIAGG_EDITION (lite or full), --lite or --full answers it ahead; once one is set up here, a run again is
# for that one and asks nothing (both set up: Mediagg Server Lite).
#
# Running it again is the update, and safe: it says what it found ("Updating Mediagg Server Lite 0.22.1…"),
# asks nothing — the mount location before is kept, whatever it is, and none before stays none — restarts the
# server on the newest version and keeps everything. For Mediagg Server Lite it also sets up the helper behind
# its page's Update button (Lite's Update button, below).
#
# Folders (the bible's docs/13-server-folders.md). A new install, from 0.26 on: media in MediaggServer/ or
# MediaggServerLite/, in the mount location or the home folder when there is none, marked .mediagg/folder.json
# with the product's name; settings in ~/.mediagg/server or ~/.mediagg/server-lite (folder 700), passwords and keys
# apart in secrets.json there (600); the helpers named after the product. An install from before keeps everything
# it has — ~/MediaggStack, ~/MediaggLite, Mediagg/ or Mediagg Lite/, its helpers' names, its secrets in its settings
# file — for good: it is found by what is on record (~/.mediagg/installed, its containers' mounts), never assumed,
# and changes only when asked (MEDIAGG_MOUNT on a run again). Container, volume and image names never change.
# macOS and Linux; Windows follows. What differs between them is in the functions below, named by
# platform — the manager itself is the same container on both.
set -eu

IMAGE="${MEDIAGG_IMAGE:-ghcr.io/m3ugoat/mediagg-arr-stack:latest}"
# Each edition's settings folder: given (MEDIAGG_STACK_HOME, MEDIAGG_LITE_HOME), else found (home_of, below).
STACK_HOME_GIVEN="${MEDIAGG_STACK_HOME:-}"
STACK_HOME="$STACK_HOME_GIVEN"
NAME="mediagg-manager"
NETWORK="mediagg"
# Mediagg Server Lite: one container, its folder at /data. MEDIAGG_IMAGE replaces its image too.
LITE_IMAGE="${MEDIAGG_IMAGE:-ghcr.io/m3ugoat/mediagg-arr-stack-lite:latest}"
LITE_HOME_GIVEN="${MEDIAGG_LITE_HOME:-}"
LITE_HOME="$LITE_HOME_GIVEN"
LITE_NAME="${MEDIAGG_LITE_NAME:-mediagg-lite}"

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
# Never a spinner left running, nor the cursor hidden: on any way out.
trap 'ticker_stop' EXIT
trap 'ticker_stop; exit 130' INT
trap 'ticker_stop; exit 143' TERM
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
ask() {
    if [ "$fancy" = true ]; then printf '%s%s%s %s [y/N] ' "$c_bold$c_accent" "$g_ask" "$c_off" "$1"; else printf '%s [y/N] ' "$1"; fi
    read -r answer 2>/dev/null </dev/tty || answer=""; [ "$answer" = "y" ] || [ "$answer" = "Y" ]; }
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
# The edition --uninstall, --start, --stop and --add-command act on: lite, full, all (--all), or none given (the
# one here; with both here, a terminal is asked which).
uninstall_all=false
edition_flag=""
dry_run=false
yes=false
delete_media_flag=false
# What to do instead of installing: status, start or stop.
mode=""
# On a Mac: what it runs on, asked for (mediagg or docker; MEDIAGG_ENGINE says it ahead), and the engine's size.
engine_wanted="${MEDIAGG_ENGINE:-}"
engine_cpus=""
engine_memory=""
while [ "$#" -gt 0 ]; do
    option="$1"
    shift
    case "$option" in
        --uninstall) uninstall=true ;;
        --lite) EDITION=lite edition_flag=lite ;;
        --full) EDITION=full edition_flag=full ;;
        --all) uninstall_all=true ;;
        --dry-run) dry_run=true ;;
        --yes) yes=true ;;
        --delete-media) delete_media_flag=true ;;
        --status) mode=status ;;
        --add-command) mode=add-command ;;
        --start) mode=start ;;
        --stop) mode=stop ;;
        --engine) engine_wanted=mediagg ;;
        --docker) engine_wanted=docker ;;
        --engine-cpus=*) engine_cpus="${option#*=}" ;;
        --engine-memory=*) engine_memory="${option#*=}" ;;
        --engine-cpus | --engine-memory)
            [ "$#" -gt 0 ] || fail "$option needs a number after it."
            if [ "$option" = --engine-cpus ]; then engine_cpus="$1"; else engine_memory="$1"; fi
            shift
            ;;
        *) fail "Unknown option: $option. There are --lite, --full, --all, --dry-run, --status, --start, --stop, --uninstall (with --yes and --delete-media), --add-command, and on a Mac --engine, --docker, --engine-cpus and --engine-memory." ;;
    esac
done
if [ "$uninstall_all" = true ]; then
    if [ "$uninstall" = false ]; then
        case "$mode" in status | start | stop) ;; *) fail "--all goes with --uninstall, --start, --stop or --status: both editions." ;; esac
    fi
    [ -z "$edition_flag" ] || fail "--all removes both editions: give it without --lite or --full."
fi
# What this run was given that each edition's command passes on to its runs, as given — before this script sets
# any of it (DOCKER_HOST, for Mediagg's engine).
COMMAND_ENV="$(for var in MEDIAGG_IMAGE MEDIAGG_NO_PULL MEDIAGG_STACK_HOME MEDIAGG_LITE_HOME MEDIAGG_LITE_NAME MEDIAGG_ENGINE_HOME \
    MEDIAGG_ENGINE MEDIAGG_COMMAND_BIN DOCKER_HOST; do
    eval "value=\${$var:-}"
    if [ -n "$value" ]; then printf "export %s='%s'\n" "$var" "$(printf '%s' "$value" | sed "s/'/'\\\\''/g")"; fi
done)"
uninstall_edition=""
if [ "$uninstall_all" = true ]; then
    uninstall_edition=all
else
    case "$EDITION" in lite | full) uninstall_edition="$EDITION" ;; esac
fi
case "$engine_wanted" in
    "" | mediagg | docker) ;;
    *) fail "MEDIAGG_ENGINE is \"$engine_wanted\": it must be mediagg or docker." ;;
esac
case "$engine_cpus" in "" | [1-9] | [1-9][0-9]) ;; *) fail "--engine-cpus takes a whole number of CPUs, such as 4." ;; esac
case "$engine_memory" in
    "") ;;
    *[!0-9.]* | .* | *.*.* | *.) fail "--engine-memory takes GiB, such as 4 or 1.5." ;;
    *) awk -v m="$engine_memory" 'BEGIN { exit !(m >= 1) }' || fail "--engine-memory is in GiB, and 1 at least." ;;
esac

# MEDIAGG_OS is for test-install.sh: Linux's paths, run on a Mac.
case "${MEDIAGG_OS:-$(uname -s)}" in
    Darwin | macos) OS=macos ;;
    Linux | linux) OS=linux ;;
    *) fail "Mediagg Server installs on macOS and Linux for now." ;;
esac
if [ "$OS" = linux ] && { [ -n "$engine_wanted" ] || [ -n "$engine_cpus$engine_memory" ]; }; then
    fail "--engine, --docker, --engine-cpus and --engine-memory are for a Mac. On Linux, Mediagg Server runs on Docker Engine."
fi

# ---------------------------------------------------------------- Mediagg's engine, on a Mac
# Docker Engine in a small Linux VM — Lima, with Apple's Virtualization framework — the same engine
# Mediagg Server for macOS carries (desktop/scripts/fetch-engine.sh). Without the app, this script
# downloads it: Lima and Docker's command-line tool, from where the app's build gets them, pinned to the
# same versions and hashes. tailcat, which the app also carries, is not needed here: the manager runs it
# in its own container, as with Docker Desktop.
#
# The pins, word for word as engine.versions has them (test-install.sh fails when they differ):
# >>> engine.versions
# Mediagg's own engine: the Lima and Docker CLI it runs on, pinned. Read by desktop/scripts/fetch-engine.sh
# (the Mac app's build) and carried, word for word, in install.sh (the published script, which has no other
# file beside it); test-install.sh fails when the two differ. Change them here, then copy this block into
# install.sh between its "engine.versions" lines.
#
# Lima (Apache-2.0): each hash is the release's own SHA256SUMS line. Docker CLI (Apache-2.0):
# download.docker.com publishes no checksums for its static builds, so these are ours, taken when pinned
# (arm64 2026-10-12, x86_64 2026-12-05).
LIMA_VERSION=2.2.1
LIMA_SHA256_ARM64=9e9eacce88f37e185c346bad73aa6136f738d8cdf8c3bb23cd42b071824bc66e
LIMA_SHA256_X86_64=6b776e4bc41f358e6ee01fefcc78e2eb26f11635a0fcff632234af77a566c6c4
DOCKER_VERSION=29.8.2
DOCKER_SHA256_ARM64=5ffa2bafbabe073470f0333f4a129599230b73d1170bb61146b3d9b08e1d1325
DOCKER_SHA256_X86_64=384d9b259c1efd2265e6a0ff05512d5998035df0877053cb7763405caf17ca23
# <<< engine.versions
#
# The VM's definition: desktop/src-tauri/engine.yaml, word for word (test-install.sh fails when they
# differ). Carried here rather than fetched beside this script, so the one file served at
# mediagg.app/install.sh is the whole installer, and never pairs with a definition from another release.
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
# The engine this script downloads: laid out as the app's Resources/engine is (bin/limactl, bin/docker,
# share/lima, engine.yaml), in a folder Lima leaves alone (it skips names starting with _).
ENGINE_DIR="$ENGINE_HOME/_engine"
ENGINE_SOCKET="$ENGINE_HOME/engine/sock/docker.sock"
ENGINE_AGENT="$HOME/Library/LaunchAgents/app.mediagg.engine.plist"
# --stop's mark: the engine is not started at login until --start (or a run of this script).
ENGINE_STOPPED="$ENGINE_HOME/stopped"
APP_DATA="$HOME/Library/Application Support/app.mediagg.server"
# The VM's size for each edition: the full stack runs a dozen services; Lite, one container, peaks near
# 410 MB, and the VM's own Linux and dockerd take about 300 MB. Both editions on one Mac share the one
# engine, sized for the larger.
FULL_CPUS=4
FULL_MEMORY=4
FULL_DISK=100
LITE_CPUS=2
LITE_MEMORY=1.5
LITE_DISK=60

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
# Each edition's own: `--uninstall --lite` (or MEDIAGG_EDITION=lite) removes Mediagg Server Lite and nothing of
# Mediagg Server's; `--uninstall --full` removes Mediagg Server and nothing of Mediagg Server Lite's; `--all`
# removes both. Each is found by its containers (Mediagg Server's: the manager and every container labelled
# app.mediagg.stack; Mediagg Server Lite's: $LITE_NAME) and its settings folders, default, given
# (MEDIAGG_STACK_HOME, MEDIAGG_LITE_HOME), recorded in ~/.mediagg/installed (home-full=, home-lite=) or as its
# container has them. An edition's own: its containers, volumes and images (Mediagg Server's also the network),
# settings folders, login items, helpers, its command (mediagg-server, mediagg-server-lite; the wrapper with sudo
# where its folder needs it), Finder shortcut, systemd units (Mediagg Server's mediagg-awake),
# Avahi file and announce state, and its media. A settings folder or media folder on record without an edition
# (home=, media=) is either's: it goes only when both do.
#
# What the two share goes only when nothing of the other edition stays — its container in a Docker here, or
# its settings folder: on a Mac Mediagg's engine and the Mac app's data, the announce helper, ~/.mediagg/installed
# (kept as it is while the other stays), and on Linux the question about the Docker Mediagg installed. When the
# other edition is not here, what is left of it (a login item, a helper) goes too.
#
# --uninstall alone: the edition that is here; with both here, a terminal asks which (Mediagg Server Lite,
# Mediagg Server, or both); without one, or with --yes, it changes nothing and names --lite, --full and --all.
# --dry-run chooses the same way: it asks which in a terminal, and refuses without one.
#
# In this order, each step fine with what is gone already, so a run again finishes what one left:
#   1. what starts it with the computer or keeps it awake: login items, systemd units, helpers;
#   2. containers, their volumes, the network, and the images Mediagg pulled — Docker's, and the engine's
#      through the engine's own socket, never Docker Desktop's;
#   3. the settings folders (~/.mediagg/server, ~/.mediagg/server-lite; before 0.26 ~/MediaggStack, ~/MediaggLite;
#      or where the record or a container has them), with the passwords in them, and the media too if you said so;
#   4. with nothing of either edition left: on a Mac, Mediagg's engine — its VM, stopped and deleted, and
#      ~/.mediagg-engine with every image — and the Mac app's own data; then ~/.mediagg/installed, last;
#   5. what was removed and what was kept, with full paths, and the other edition when it stays.
#
# Questions, all asked before anything is removed, and only in a terminal that can answer (/dev/tty):
#   - with both editions here and none given: "Uninstall which?" — 1, 2 or 3, no default;
#   - "Delete your films, series and music in <paths> too?" (the edition's own media) — No unless you answer y;
#   - on Linux, only when the record says Mediagg installed Docker and nothing of either edition stays:
#     "Docker was installed by Mediagg, and nothing else uses it. Remove it too?" — No unless you answer y. Never asked
#     while Docker has any container that is not Mediagg's (they are named, and Docker kept). Docker Desktop, or a
#     Docker you installed, is never touched.
# No terminal (a pipe without /dev/tty, a script, the Mac app) or --yes: no questions, their defaults —
# the edition removed, media kept; with both here, an edition must be given. --delete-media deletes the media Mediagg made too. Folders you already
# had and added — Lite's films, series and music folders, a media folder a change left behind
# (/data/library/previous), the full stack's existing folders — are never deleted, whatever the answers; nor
# is anything of the edition that stays, or inside it.
# On Linux sudo is asked once, only when something needs it; without it, what can be is removed and the
# rest named. --dry-run prints all of it, asks nothing but which edition, and changes nothing.
manifest="$HOME/.mediagg/installed"
# record KEY VALUE: one line of what this installer put on the computer, for --uninstall to find.
record() {
    [ "$dry_run" = false ] || return 0
    mkdir -p "$(dirname "$manifest")" 2>/dev/null || return 0
    grep -qxF "$1=$2" "$manifest" 2>/dev/null || printf '%s=%s\n' "$1" "$2" >>"$manifest"
}
recorded() { sed -n "s/^$1=//p" "$manifest" 2>/dev/null || true; }
# record_only KEY VALUE: the one line for KEY, replacing any before it.
record_only() {
    [ "$dry_run" = false ] || return 0
    if [ -f "$manifest" ]; then
        grep -v "^$1=" "$manifest" >"$manifest.new" 2>/dev/null || true
        mv "$manifest.new" "$manifest"
    fi
    record "$1" "$2"
}
# What this Mac's servers run on, as recorded: mediagg (Mediagg's engine) or docker. engine= once held the
# engine's folder (engine-home= now), so only those two words count.
recorded_engine() { recorded engine | grep -x -e mediagg -e docker | tail -1 || true; }
# ---------------------------------------------------------------- where each edition's settings are
# Never assumed: given; else where an install here has them — the record (home-full=, home-lite=, from 0.26), the
# folder an install before 0.26 used (~/MediaggStack, ~/MediaggLite) when a server is set up in it; else, for a new install,
# 0.26's: ~/.mediagg/server and ~/.mediagg/server-lite. Once Docker answers, a container here says it for good
# (home_from_container): Lite's /data, the full stack's STACK_HOME.
STACK_HOME_OLD="$HOME/MediaggStack"
STACK_HOME_NEW="$HOME/.mediagg/server"
LITE_HOME_OLD="$HOME/MediaggLite"
LITE_HOME_NEW="$HOME/.mediagg/server-lite"
home_of() { # full|lite
    if [ "$1" = full ]; then
        set -- "$STACK_HOME_GIVEN" home-full "$STACK_HOME_OLD" "$STACK_HOME_NEW"
    else
        set -- "$LITE_HOME_GIVEN" home-lite "$LITE_HOME_OLD" "$LITE_HOME_NEW"
    fi
    if [ -n "$1" ]; then printf '%s' "$1" && return 0; fi
    # A folder on record, or from before 0.26, counts only while a server is set up in it (manager/): one an
    # uninstall left behind, holding only media it kept, is not an install, and a new one goes in 0.26's place.
    r="$(recorded "$2" | tail -1)"
    if [ -n "$r" ] && [ -d "$r/manager" ]; then printf '%s' "$r" && return 0; fi
    if [ -d "$3/manager" ]; then printf '%s' "$3" && return 0; fi
    printf '%s' "$4"
}
STACK_HOME="$(home_of full)"
LITE_HOME="$(home_of lite)"
# The settings folder a container here has: Lite's /data, the full stack's STACK_HOME; nothing without one.
home_from_container() { # full|lite
    if [ "$1" = full ]; then
        $DOCKER inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$NAME" 2>/dev/null | sed -n 's/^STACK_HOME=//p' | head -1 || true
    else
        $DOCKER inspect -f '{{range .Mounts}}{{.Destination}}={{.Source}}{{"\n"}}{{end}}' "$LITE_NAME" 2>/dev/null | sed -n 's#^/data=##p' | head -1 || true
    fi
}
# What the containers say, where nothing was given: an install here is where its container has it.
homes_from_containers() {
    if [ -z "$STACK_HOME_GIVEN" ]; then h="$(home_from_container full)" && if [ -n "$h" ]; then STACK_HOME="$h"; fi; fi
    if [ -z "$LITE_HOME_GIVEN" ]; then h="$(home_from_container lite)" && if [ -n "$h" ]; then LITE_HOME="$h"; fi; fi
}
# ---------------------------------------------------------------- the helpers' names
# A new install's (0.26: named after the product) and those before, which an install from before keeps for good
# (helper_names, once the run knows which it is). The .app folders keep their spaces: an app's file name is what
# Login Items shows, and app names keep their spaces. The full stack's labels and the engine's never changed.
FULL_BONJOUR_APP_OLD="Mediagg Bonjour" FULL_BONJOUR_APP_NEW="Mediagg Server Bonjour"
LITE_BONJOUR_APP_OLD="Mediagg Lite Bonjour" LITE_BONJOUR_APP_NEW="Mediagg Server Lite Bonjour"
LITE_BONJOUR_AGENT_OLD="app.mediagg.bonjour-lite" LITE_BONJOUR_AGENT_NEW="app.mediagg.server-lite.bonjour"
LITE_UPDATE_APP_OLD="Mediagg Lite Update" LITE_UPDATE_APP_NEW="Mediagg Server Lite Update"
LITE_UPDATE_AGENT_OLD="app.mediagg.lite.update" LITE_UPDATE_AGENT_NEW="app.mediagg.server-lite.update"
LITE_UPDATE_CRON_OLD="# mediagg-lite-update" LITE_UPDATE_CRON_NEW="# mediagg-server-lite-update"
LITE_UPDATE_SCRIPT_OLD="$HOME/.mediagg/lite-update.sh" LITE_UPDATE_SCRIPT_NEW="$HOME/.mediagg/server-lite-update.sh"
LITE_LOGIN_AGENT_OLD="app.mediagg.lite" LITE_LOGIN_AGENT_NEW="app.mediagg.server-lite"
helper_names() { # true for a new install's names, false for those before 0.26
    if [ "$1" = true ]; then
        FULL_BONJOUR_APP="$FULL_BONJOUR_APP_NEW" LITE_BONJOUR_APP="$LITE_BONJOUR_APP_NEW" LITE_BONJOUR_AGENT="$LITE_BONJOUR_AGENT_NEW"
        LITE_UPDATE_APP="$LITE_UPDATE_APP_NEW" LITE_UPDATE_AGENT="$LITE_UPDATE_AGENT_NEW" LITE_UPDATE_CRON="$LITE_UPDATE_CRON_NEW"
        LITE_UPDATE_SCRIPT="$LITE_UPDATE_SCRIPT_NEW" LITE_LOGIN_AGENT="$LITE_LOGIN_AGENT_NEW"
    else
        FULL_BONJOUR_APP="$FULL_BONJOUR_APP_OLD" LITE_BONJOUR_APP="$LITE_BONJOUR_APP_OLD" LITE_BONJOUR_AGENT="$LITE_BONJOUR_AGENT_OLD"
        LITE_UPDATE_APP="$LITE_UPDATE_APP_OLD" LITE_UPDATE_AGENT="$LITE_UPDATE_AGENT_OLD" LITE_UPDATE_CRON="$LITE_UPDATE_CRON_OLD"
        LITE_UPDATE_SCRIPT="$LITE_UPDATE_SCRIPT_OLD" LITE_LOGIN_AGENT="$LITE_LOGIN_AGENT_OLD"
    fi
}
helper_names false
# ---------------------------------------------------------------- each edition's own command
# mediagg-server (Mediagg Server only) and mediagg-server-lite (Mediagg Server Lite only), each with status, start,
# stop, update and uninstall, so one edition's command can never act on the other. In $COMMAND_BIN, a two-line
# wrapper, written with sudo where that folder needs it, which only runs command.sh in the user's own
# ~/.mediagg/commands/<name>/ — beside a copy of this script, kept there, so every run after (an update, Lite's
# Update button) refreshes both without sudo. Offered once, at the end of a first install in a terminal (Linux:
# added without asking); declined is on record (command-lite=declined) and not asked again. --add-command adds
# it later. On record as command-lite= / command-full=, for --uninstall. MEDIAGG_COMMAND_BIN is for test-install.sh.
COMMAND_BIN="${MEDIAGG_COMMAND_BIN:-/usr/local/bin}"
COMMAND_MARK=MediaggCommand
INSTALLER_URL="${MEDIAGG_INSTALLER_URL:-https://mediagg.app/install.sh}"
command_name() { if [ "$1" = lite ]; then printf mediagg-server-lite; else printf mediagg-server; fi; } # lite|full
command_dir() { printf '%s/.mediagg/commands/%s' "$HOME" "$(command_name "$1")"; }
command_path() { printf '%s/%s' "$COMMAND_BIN" "$(command_name "$1")"; }
product_of() { if [ "$1" = lite ]; then printf 'Mediagg Server Lite'; else printf 'Mediagg Server'; fi; }
flag_of() { if [ "$1" = lite ]; then printf -- --lite; else printf -- --full; fi; }
# The command on record and there, this script's: its path.
command_installed() {
    p="$(recorded "command-$1" | tail -1)"
    case "$p" in /*) ;; *) return 1 ;; esac
    grep -q "$COMMAND_MARK" "$p" 2>/dev/null && printf '%s' "$p"
}
# ---------------------------------------------------------------- announcing on the network
# DNS-SD, so the apps find the server at once on any port (PROTOCOL.md, Discovery): `_mediagg._tcp`, the
# manager's port, the instance named as /api/hello `name` says, TXT id= and edition=full|lite. Multicast
# must come from the computer itself — a container is on Docker's bridge, and on a Mac inside a VM.
#   macOS: a LaunchAgent (app.mediagg.bonjour; Lite's app.mediagg.server-lite.bonjour, before 0.26 app.mediagg.bonjour-lite) runs ~/.mediagg/announce.sh, which reads /api/hello
#          itself, so a server renamed later is announced under the new name within 30 seconds, and which
#          announces only while the port answers on this Mac's network address (the manager on this Mac
#          only, or not yet up, is not announced). macOS's own dns-sd does the announcing.
#   Linux: Avahi's /etc/avahi/services/mediagg[-lite].service, written with sudo when Avahi is here.
#          Avahi reads files, not /api/hello: a rename shows after the next run of the installer.
# Everything is recorded in ~/.mediagg/installed. The state (announced as…, or why not) is
# ~/.mediagg/announce[-lite].state, for --status.
AVAHI_SERVICES="${MEDIAGG_AVAHI_SERVICES:-/etc/avahi/services}"
announce_script="$HOME/.mediagg/announce.sh"
# EDITION is settled late (the run decides it), so these are read when used.
announce_vars() {
    announce_suffix=""
    announce_label="app.mediagg.bonjour"
    announce_app_name="$FULL_BONJOUR_APP"
    if [ "$EDITION" = lite ]; then announce_suffix="-lite" announce_label="$LITE_BONJOUR_AGENT" announce_app_name="$LITE_BONJOUR_APP"; fi
    announce_state="$HOME/.mediagg/announce$announce_suffix.state"
}
avahi_here() { [ -d "$(dirname "$AVAHI_SERVICES")" ]; }
announce_dry() { # port
    announce_vars
    if [ "$OS" = macos ]; then
        say "Would announce this server on the network (_mediagg._tcp, port $1), with $HOME/Library/LaunchAgents/$announce_label.plist, run by $HOME/.mediagg/$announce_app_name.app."
    elif avahi_here; then
        say "Would announce this server on the network (_mediagg._tcp, port $1), with $AVAHI_SERVICES/mediagg$announce_suffix.service (asks for sudo)."
    else
        say "Would not announce this server on the network: Avahi is not on this computer."
    fi
}
announce_note() { # state line
    announce_vars
    if [ "$dry_run" = true ]; then return 0; fi
    mkdir -p "$(dirname "$announce_state")" 2>/dev/null || return 0
    printf '%s\n' "$1" >"$announce_state" 2>/dev/null || true
    record announce-state "$announce_state"
}
# The JSON string FIELD of /api/hello on stdin, unescaped (\uXXXX is not read; an owner's name has none).
hello_field() {
    sed -En "s/.*\"$1\": *\"(([^\"\\\\]|\\\\.)*)\".*/\\1/p" | head -1 | sed -E 's/\\(["\\])/\1/g'
}
xml_escape() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
announce_helper_macos() {
    mkdir -p "$(dirname "$announce_script")"
    cat >"$announce_script" <<'ANNOUNCE'
#!/bin/sh
# Mediagg Server: announces this server on the network with macOS's own dns-sd, started by a LaunchAgent.
#   announce.sh PORT EDITION FALLBACK-NAME
# It reads the name and id from the server's /api/hello every 30 seconds and announces again when the
# name changes. Not announced while the server is not up, or answers on this Mac only.
port="$1" edition="$2" fallback="$3"
suffix=""
if [ "$edition" = lite ]; then suffix="-lite"; fi
state="$HOME/.mediagg/announce$suffix.state"
child=""
stop_child() { if [ -n "$child" ]; then kill "$child" 2>/dev/null || true; wait "$child" 2>/dev/null || true; fi; child=""; }
trap 'stop_child; exit 0' TERM INT HUP
field() { sed -En "s/.*\"$1\": *\"(([^\"\\\\]|\\\\.)*)\".*/\\1/p" | head -1 | sed -E 's/\\(["\\])/\1/g'; }
lan_ip() {
    i="$(route -n get default 2>/dev/null | awk '/interface:/ { print $2 }')"
    if [ -n "$i" ]; then ipconfig getifaddr "$i" 2>/dev/null || true; fi
}
current=""
while :; do
    body="$(curl -fs --max-time 3 "http://127.0.0.1:$port/api/hello" 2>/dev/null || true)"
    id="$(printf '%s' "$body" | field id)"
    name="$(printf '%s' "$body" | field name)"
    ip="$(lan_ip)"
    why=""
    if [ -z "$id" ]; then
        why="the server is not answering on port $port"
    elif [ -n "$ip" ] && ! curl -fs --max-time 3 -o /dev/null "http://$ip:$port/api/hello" 2>/dev/null; then
        why="the server is on this Mac only (port $port); allow phones and TVs in its Settings"
    fi
    if [ -n "$why" ]; then
        stop_child
        current=""
        mkdir -p "$(dirname "$state")"
        printf 'waiting %s\n' "$why" >"$state"
        sleep 15 &
        wait $!
        continue
    fi
    if [ -z "$name" ]; then name="$fallback"; fi
    if [ "$name|$id" != "$current" ] || { [ -n "$child" ] && ! kill -0 "$child" 2>/dev/null; }; then
        stop_child
        /usr/bin/dns-sd -R "$name" _mediagg._tcp local "$port" "id=$id" "edition=$edition" >/dev/null 2>&1 &
        child=$!
        current="$name|$id"
        mkdir -p "$(dirname "$state")"
        printf 'announced %s\n' "$name" >"$state"
    fi
    sleep 30 &
    wait $!
done
ANNOUNCE
    chmod +x "$announce_script"
    record announce-file "$announce_script"
}
announce_agent_macos() { # port fallback-name
    announce_vars
    agent="$HOME/Library/LaunchAgents/$announce_label.plist"
    mkdir -p "$HOME/Library/LaunchAgents"
    announce_helper_macos
    # Named in Login Items (not "sh"): Mediagg Server Bonjour, Mediagg Server Lite Bonjour (before 0.26: Mediagg
    # Bonjour, Mediagg Lite Bonjour, which an install from before keeps); see background_app.
    background_app "$HOME/.mediagg" "$announce_app_name" "$announce_label" /bin/sh "$announce_script"
    cat >"$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$announce_label</string>
    <key>ProgramArguments</key>
    <array>
        <string>$(xml_escape "$(background_app_program "$HOME/.mediagg" "$announce_app_name")")</string>
        <string>$1</string>
        <string>$EDITION</string>
        <string>$(xml_escape "$2")</string>
    </array>
$(background_app_plist_keys "$announce_label")
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
PLIST
    launchctl bootout "gui/$(id -u)" "$agent" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$agent" 2>/dev/null || true
    record launchagent "$announce_label"
    announce_note "waiting starting"
}
announce_avahi_linux() { # port fallback-name
    announce_vars
    if ! avahi_here; then
        announce_note "waiting Avahi is not on this computer"
        say "This server is not announced on the network: Avahi is not on this computer. The apps still find it by asking addresses."
        return 0
    fi
    # The name and id are Avahi's to know only through this file: read from the running server.
    body=""
    i=0
    while [ -z "$body" ] && [ "$i" -lt 10 ]; do
        body="$(curl -fs --max-time 3 "http://127.0.0.1:$1/api/hello" 2>/dev/null || true)"
        i=$((i + 1))
        [ -n "$body" ] || sleep 1
    done
    id="$(printf '%s' "$body" | hello_field id)"
    name="$(printf '%s' "$body" | hello_field name)"
    if [ -z "$name" ]; then name="$2"; fi
    if [ -z "$id" ]; then
        announce_note "waiting the server did not answer /api/hello"
        say "This server is not announced on the network: it did not answer. Run the install command again."
        return 0
    fi
    file="$AVAHI_SERVICES/mediagg$announce_suffix.service"
    if $SUDO tee "$file" >/dev/null 2>&1 <<SERVICE
<?xml version="1.0" standalone='no'?>
<!DOCTYPE service-group SYSTEM "avahi-service.dtd">
<service-group>
  <name replace-wildcards="no">$(xml_escape "$name")</name>
  <service>
    <type>_mediagg._tcp</type>
    <port>$1</port>
    <txt-record>id=$id</txt-record>
    <txt-record>edition=$EDITION</txt-record>
  </service>
</service-group>
SERVICE
    then
        record avahi-service "$file"
        announce_note "announced $name"
    else
        announce_note "waiting sudo was not available to write $file"
        say "This server is not announced on the network: writing $file needs sudo. Run the install command again."
    fi
}
announce_network() { # port fallback-name
    if [ "$OS" = macos ]; then announce_agent_macos "$1" "$2"; else announce_avahi_linux "$1" "$2"; fi
}
# What --status says: the state the installer or the helper wrote.
announce_status() { # edition
    s="$HOME/.mediagg/announce$([ "$1" = lite ] && echo -lite).state"
    line="$(cat "$s" 2>/dev/null || true)"
    case "$line" in
        "announced "*) printf '  Announced on the network as %s\n' "${line#announced }" ;;
        "waiting "*) printf '  Not announced on the network: %s\n' "${line#waiting }" ;;
        *) printf '  Not announced on the network: not set up (run the install command again)\n' ;;
    esac
}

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
# Never the root, the home folder, a folder that holds the home folder, or a Mediagg Mount Location.
mount_list=""
safe_target() {
    case "$1" in "" | / | "$HOME") return 1 ;; esac
    if [ -n "$mount_list" ] && printf '%s\n' "$mount_list" | grep -qxF "$1"; then return 1; fi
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

# With both editions here and none given: which one [1] (Uninstall, Stop, Start) — asked in a terminal, 1, 2 or
# 3, no default; sets chosen (lite, full or all). Returns 1 with no answer, 2 without a terminal or with --yes.
ask_which() {
    chosen=""
    if [ "$yes" = true ] || ! { : </dev/tty; } 2>/dev/null; then return 2; fi
    { question "Both Mediagg Server and Mediagg Server Lite are on this computer. $1 which?" &&
        printf '  1  %s\n  2  %s\n  3  %s\n' "Mediagg Server Lite" "Mediagg Server" "Both"; } 2>/dev/null >/dev/tty
    while [ -z "$chosen" ]; do
        printf '> ' 2>/dev/null >/dev/tty
        read -r answer 2>/dev/null </dev/tty || return 1
        case "$answer" in
            1) chosen=lite ;;
            2) chosen=full ;;
            3) chosen=all ;;
        esac
    done
}
both_here_refused() { # verb (uninstall, stop, start)
    fail "Both Mediagg Server and Mediagg Server Lite are on this computer. Give which to $1: --lite for Mediagg Server Lite, --full for Mediagg Server, or --all for both. Nothing was changed."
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
        for c in "$(command_path lite)" "$(command_path full)"; do
            if [ -e "$c" ] && [ ! -w "$(dirname "$c")" ]; then need_sudo=true; fi
        done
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
    engine_home="${MEDIAGG_ENGINE_HOME:-$(recorded engine-home | tail -1)}"
    if [ -z "$engine_home" ]; then engine_home="$(recorded engine | grep '^/' | tail -1 || true)"; fi
    engine_home="${engine_home:-$HOME/.mediagg-engine}"
    engine_socket="$engine_home/engine/sock/docker.sock"
    engine_limactl=""
    for candidate in "${MEDIAGG_ENGINE_LIMACTL:-}" "$engine_home/_engine/bin/limactl" "/Applications/Mediagg Server.app/Contents/Resources/engine/bin/limactl" \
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

    # Lines of stdin that are folders here; that are there at all.
    dirs_only() { while IFS= read -r h; do if [ -n "$h" ] && [ -d "$h" ]; then printf '%s\n' "$h"; fi; done; }
    exists_only() { while IFS= read -r f; do if [ -n "$f" ] && [ -e "$f" ]; then printf '%s\n' "$f"; fi; done; }
    # Lines of stdin as real paths, once each; and the lines of [1] that are not in [2], real paths compared.
    canon_lines() { grep . | while IFS= read -r p; do canonical "$p"; done | awk '!seen[$0]++' || true; }
    without() {
        others="$(printf '%s\n' "$2" | canon_lines)"
        printf '%s\n' "$1" | grep . | while IFS= read -r p; do
            if [ -z "$others" ] || ! printf '%s\n' "$others" | grep -qxF "$(canonical "$p")"; then printf '%s\n' "$p"; fi
        done || true
    }
    # [2] when [1] is true: what goes, by edition.
    if_go() { if [ "$1" = true ]; then printf '%s\n' "$2"; fi; }

    # Each edition's settings folders: by name, given, on record (home-full=, home-lite=) or as its container has
    # them (below). One on record without an edition (home=, before 0.26) is either's.
    full_homes="$(lines "$STACK_HOME" "$(recorded home-full)" "$STACK_HOME_OLD" "$STACK_HOME_NEW")"
    lite_homes="$(lines "$LITE_HOME" "$(recorded home-lite)" "$LITE_HOME_OLD" "$LITE_HOME_NEW")"
    homes_here="$(lines "$full_homes" "$lite_homes" "$(recorded home)" | dirs_only)"
    full_added="" lite_added="" shared_added=""
    if [ "$OS" = macos ]; then
        for item in app.mediagg.arrstack app.mediagg.arrstack.awake app.mediagg.bonjour; do
            if [ -f "$agents/$item.plist" ]; then full_added="$full_added $item"; fi
        done
        for item in "$LITE_LOGIN_AGENT_OLD" "$LITE_LOGIN_AGENT_NEW" "$LITE_UPDATE_AGENT_OLD" "$LITE_UPDATE_AGENT_NEW" "$LITE_BONJOUR_AGENT_OLD" "$LITE_BONJOUR_AGENT_NEW"; do
            if [ -f "$agents/$item.plist" ]; then lite_added="$lite_added $item"; fi
        done
        # Mediagg's engine's, and any other on record: the two editions'.
        for item in app.mediagg.engine $(recorded launchagent); do
            case " $full_added $lite_added " in *" $item "*) continue ;; esac
            if [ -f "$agents/$item.plist" ]; then shared_added="$shared_added $item"; fi
        done
    fi
    # The shortcuts that open the dashboard (~/Applications/Mediagg Server.app, Mediagg Server Lite.app), only
    # those this script made.
    ours() {
        while IFS= read -r app; do
            if [ "$OS" = macos ] && [ -n "$app" ] && grep -q "<key>MediaggShortcut</key>" "$app/Contents/Info.plist" 2>/dev/null; then printf '%s\n' "$app"; fi
        done
    }
    full_shortcuts="$(lines "$HOME/Applications/Mediagg Server.app" "$(recorded shortcut | grep '/Mediagg Server\.app$' || true)" | ours)"
    lite_shortcuts="$(lines "$HOME/Applications/Mediagg Server Lite.app" "$(recorded shortcut | grep '/Mediagg Server Lite\.app$' || true)" | ours)"
    shared_shortcuts="$(recorded shortcut | grep -v -e '/Mediagg Server\.app$' -e '/Mediagg Server Lite\.app$' | ours || true)"
    # What announces on the network: each edition's helper app and state, the script both run, Avahi's files.
    full_announce="$(lines "$HOME/.mediagg/$FULL_BONJOUR_APP_OLD.app" "$HOME/.mediagg/$FULL_BONJOUR_APP_NEW.app" "$HOME/.mediagg/announce.state" \
        "$(recorded announce-state | grep -v -- '-lite\.state$' || true)" | exists_only)"
    lite_announce="$(lines "$HOME/.mediagg/$LITE_BONJOUR_APP_OLD.app" "$HOME/.mediagg/$LITE_BONJOUR_APP_NEW.app" "$HOME/.mediagg/announce-lite.state" \
        "$(recorded announce-state | grep -- '-lite\.state$' || true)" | exists_only)"
    shared_announce="$(lines "$HOME/.mediagg/announce.sh" "$(recorded announce-file)" | exists_only)"
    avahi_ours() { while IFS= read -r f; do if [ -n "$f" ] && [ -e "$f" ] && grep -q '_mediagg._tcp' "$f" 2>/dev/null; then printf '%s\n' "$f"; fi; done; }
    full_avahi="$(lines "$AVAHI_SERVICES/mediagg.service" "$(recorded avahi-service | grep -v -- '-lite\.service$' || true)" | avahi_ours)"
    lite_avahi="$(lines "$AVAHI_SERVICES/mediagg-lite.service" "$(recorded avahi-service | grep -- '-lite\.service$' || true)" | avahi_ours)"
    # Mediagg Server Lite's update from its page: the helper, its app on a Mac, and on Linux its crontab line.
    lite_update="$(lines "$LITE_UPDATE_SCRIPT_OLD" "$LITE_UPDATE_SCRIPT_NEW" "$HOME/.mediagg/$LITE_UPDATE_APP_OLD.app" "$HOME/.mediagg/$LITE_UPDATE_APP_NEW.app" "$(recorded lite-update-script)" | exists_only)"
    lite_cron=false
    if command -v crontab >/dev/null 2>&1 && crontab -l 2>/dev/null | grep -qF -e "$LITE_UPDATE_CRON_OLD" -e "$LITE_UPDATE_CRON_NEW"; then lite_cron=true; fi
    # Each edition's command (mediagg-server-lite, mediagg-server): the wrapper, only one this script wrote, and
    # its folder in ~/.mediagg/commands with the kept install script.
    ours_command() { while IFS= read -r f; do if [ -n "$f" ] && grep -q "$COMMAND_MARK" "$f" 2>/dev/null; then printf '%s\n' "$f"; fi; done; }
    full_command="$(lines "$(recorded command-full | grep '^/' || true)" "$(command_path full)" | ours_command)"
    lite_command="$(lines "$(recorded command-lite | grep '^/' || true)" "$(command_path lite)" | ours_command)"
    full_command_dir="$(printf '%s\n' "$(command_dir full)" | dirs_only)"
    lite_command_dir="$(printf '%s\n' "$(command_dir lite)" | dirs_only)"
    # Mediagg Server's: keeping the computer awake.
    full_units=""
    if [ "$OS" = linux ]; then
        for unit in mediagg-awake.path mediagg-awake.service $(recorded systemd); do
            if [ -f "/etc/systemd/system/$unit" ]; then full_units="$full_units $unit"; fi
        done
        full_units="$(lines $full_units | tr '\n' ' ')"
    fi

    # Docker Desktop not running, when it may hold Mediagg's containers: they would come back the next time
    # it starts, their folders gone. So it is started to remove them, and quit again after.
    started_desktop=false
    if [ "$OS" = macos ] && [ -d /Applications/Docker.app ] && ! answers own_docker; then
        desktop_used=false
        if [ -f "$agents/$LITE_LOGIN_AGENT_OLD.plist" ] || [ -f "$agents/$LITE_LOGIN_AGENT_NEW.plist" ] || grep -q "Docker" "$agents/app.mediagg.arrstack.plist" 2>/dev/null ||
            grep -qx desktop "$app_data/engine" 2>/dev/null || [ "$(recorded_engine)" = docker ] ||
            { [ "$engine_there" = false ] && [ -n "$homes_here" ]; }; then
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
    quit_desktop() { if [ "$started_desktop" = true ]; then osascript -e 'quit app "Docker"' >/dev/null 2>&1 || true; fi; }
    # The engine's VM stopped: its containers go with it, and nothing in it is read.
    dockers=""
    if answers own_docker; then dockers="own"; fi
    if [ "$engine_there" = true ] && [ -S "$engine_socket" ] && answers engine_docker; then dockers="$dockers engine"; fi

    keep_list="$(recorded existing)"
    mount_list="$(recorded mount-lite; recorded mount-full)"
    lite_media="$(recorded media-lite)"
    full_media="$(recorded media-full)"
    own_full="" own_lite="" engine_full="" engine_lite="" own_full_images="" own_lite_images=""
    lite_container_homes="" full_container_homes=""
    in_progress_all=0 in_progress_lite=0 in_progress_full=0
    for d in $dockers; do
        dk="${d}_docker"
        # Mediagg Server's: the manager and every container labelled app.mediagg.stack; Mediagg Server Lite's: its one.
        full_names="$($dk ps -a --filter label=app.mediagg.stack --format '{{.Names}}' 2>/dev/null || true)"
        if $dk inspect -f '{{.Id}}' "$NAME" >/dev/null 2>&1; then full_names="$full_names
$NAME"; fi
        full_names="$(lines $full_names | grep -vxF "$LITE_NAME" || true)"
        lite_names=""
        if $dk inspect -f '{{.Id}}' "$LITE_NAME" >/dev/null 2>&1; then lite_names="$LITE_NAME"; fi
        [ -n "$full_names$lite_names" ] || continue
        full_images=""
        for name in $full_names; do
            full_images="$full_images
$($dk inspect -f '{{.Config.Image}}' "$name" 2>/dev/null || true)"
        done
        lite_images=""
        if [ -n "$lite_names" ]; then lite_images="$($dk inspect -f '{{.Config.Image}}' "$LITE_NAME" 2>/dev/null || true)"; fi
        if [ "$d" = own ]; then
            own_full="$full_names" own_lite="$lite_names"
            own_full_images="$(lines "$full_images" "$IMAGE")" own_lite_images="$(lines "$lite_images" "$LITE_IMAGE")"
        else
            engine_full="$full_names" engine_lite="$lite_names"
        fi
        # Lite's folders, as its container has them: the media folder at /data/media; folders of yours
        # under /data/library — films, series, music, a media folder a change left behind — and in HOST_PATHS.
        mounts="$($dk inspect -f '{{range .Mounts}}{{.Destination}}={{.Source}}{{"\n"}}{{end}}' "$LITE_NAME" 2>/dev/null || true)"
        # Each server's settings folder, as its container has it: Lite's /data, the full stack's STACK_HOME.
        lite_container_homes="$lite_container_homes
$(printf '%s\n' "$mounts" | sed -n 's#^/data=##p')"
        full_container_homes="$full_container_homes
$($dk inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$NAME" 2>/dev/null | sed -n 's/^STACK_HOME=//p' || true)"
        host_paths="$($dk inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$LITE_NAME" 2>/dev/null | sed -n 's/^HOST_PATHS=//p' | tr ';' '\n' || true)"
        lite_media="$lite_media
$(printf '%s\n%s\n' "$mounts" "$host_paths" | sed -n 's#^/data/media=##p')"
        keep_list="$keep_list
$(printf '%s\n%s\n' "$mounts" "$host_paths" | sed -n '/^\/data\/library\/place=/d; /^\/data\/library\/other=/d; s#^/data/library/[^=]*=##p')"
        # The Mediagg Mount Location: never deleted; Mediagg's folder inside it is media, like any other.
        mount_list="$mount_list
$(printf '%s\n%s\n' "$mounts" "$host_paths" | sed -n 's#^/data/library/place=##p')
$($dk inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$NAME" 2>/dev/null | sed -n 's/^MOUNT_LOCATION=//p' || true)"
        # Downloads under way, from qBittorrent itself, when it can be asked.
        # The passwords: in secrets.json for an install from 0.26 on, in the settings file before.
        n_lite=0 n_full=0
        if [ -n "$lite_names" ]; then
            state_text="$($dk exec "$LITE_NAME" cat /data/manager/state.json /data/secrets.json 2>/dev/null || true)"
            if [ -n "$state_text" ]; then
                user="$(printf '%s\n' "$state_text" | json_string username)"
                pass="$(printf '%s\n' "$state_text" | json_string qbittorrentPassword)"
                if [ -z "$pass" ]; then pass="$(printf '%s\n' "$state_text" | json_string password)"; fi
                n_lite="$(downloading "$dk" "$LITE_NAME" "$user" "$pass" || true)"
            fi
        fi
        qbit="$(printf '%s\n' "$full_names" | grep qbittorrent | head -1 || true)"
        if [ -n "$qbit" ]; then
            state_text="$(cat "$STACK_HOME/manager/state.json" "$STACK_HOME/secrets.json" 2>/dev/null || true)"
            if [ -n "$state_text" ]; then
                user="$(printf '%s\n' "$state_text" | json_string username)"
                pass="$(printf '%s\n' "$state_text" | json_string qbittorrentPassword)"
                if [ -z "$pass" ]; then pass="$(printf '%s\n' "$state_text" | json_string password)"; fi
                n_full="$(downloading "$dk" "$qbit" "$user" "$pass" || true)"
            fi
        fi
        in_progress_lite=$((in_progress_lite + ${n_lite:-0}))
        in_progress_full=$((in_progress_full + ${n_full:-0}))
        # Both editions together, as one: one qBittorrent asked in each Docker.
        if [ -n "$lite_names" ]; then in_progress_all=$((in_progress_all + ${n_lite:-0})); else in_progress_all=$((in_progress_all + ${n_full:-0})); fi
    done
    # Each edition's settings folders here, the containers' beside those found by name; and those either's.
    lite_homes_here="$(lines "$lite_homes" "$lite_container_homes" | dirs_only)"
    full_homes_here="$(lines "$full_homes" "$full_container_homes" | dirs_only)"
    either_homes_here="$(lines "$(recorded home)" | dirs_only)"
    either_homes_here="$(without "$(without "$either_homes_here" "$lite_homes_here")" "$full_homes_here")"
    # Each one's media folders: in its settings folders, and as their settings say; those on record without an
    # edition (media=) are either's.
    media_in() {
        while IFS= read -r home; do
            [ -n "$home" ] || continue
            if [ -d "$home/media" ]; then printf '%s\n' "$home/media"; fi
            if [ -f "$home/manager/state.json" ]; then sed -n 's/.*"mediaFolder": "\(.*\)".*/\1/p' "$home/manager/state.json" 2>/dev/null | head -1; fi
        done
    }
    lite_media="$(lines "$lite_media" "$(printf '%s\n' "$lite_homes_here" | media_in)" | canon_lines)"
    full_media="$(lines "$full_media" "$(printf '%s\n' "$full_homes_here" | media_in)" | canon_lines)"
    either_media="$(lines "$(recorded media)" "$(printf '%s\n' "$either_homes_here" | media_in)" | canon_lines)"
    either_media="$(without "$(without "$either_media" "$lite_media")" "$full_media")"

    # ---- which: the edition given, or the one here; both here, a terminal asks
    lite_here=false
    full_here=false
    # A settings folder counts once it is one: the manager's folder in it (an empty folder of that name does not).
    set_up_in() { printf '%s\n' "$1" | while IFS= read -r h; do if [ -n "$h" ] && [ -d "$h/manager" ]; then echo "$h"; fi; done; }
    if [ -n "$own_lite$engine_lite$(set_up_in "$lite_homes_here")" ]; then lite_here=true; fi
    if [ -n "$own_full$engine_full$(set_up_in "$full_homes_here")" ]; then full_here=true; fi
    chosen="$uninstall_edition"
    if [ -z "$chosen" ]; then
        if [ "$lite_here" = true ] && [ "$full_here" = true ]; then
            asked=0
            ask_which Uninstall || asked=$?
            if [ "$asked" = 1 ]; then quit_desktop && fail "No answer: nothing was changed."; fi
            if [ "$asked" = 2 ]; then quit_desktop && both_here_refused uninstall; fi
        elif [ "$lite_here" = true ]; then
            chosen=lite
        elif [ "$full_here" = true ]; then
            chosen=full
        else
            chosen=all
        fi
    fi
    go_lite=false
    go_full=false
    case "$chosen" in
        lite) go_lite=true ;;
        full) go_full=true ;;
        *) go_lite=true go_full=true ;;
    esac
    # The other edition not here: what is left of it goes too, and what the two share.
    if [ "$go_lite" = true ] && [ "$full_here" = false ]; then go_full=true; fi
    if [ "$go_full" = true ] && [ "$lite_here" = false ]; then go_lite=true; fi
    shared_go=false
    if [ "$go_lite" = true ] && [ "$go_full" = true ]; then shared_go=true; fi
    case "$chosen" in
        lite) title="Mediagg Server Lite" ;;
        full) title="Mediagg Server" ;;
        *)
            if [ "$lite_here" = true ] && [ "$full_here" = true ]; then
                title="Mediagg Server and Mediagg Server Lite"
            elif [ "$lite_here" = true ]; then
                title="Mediagg Server Lite"
            else
                title="Mediagg Server"
            fi
            ;;
    esac
    # The edition that stays, and its folders and media: never touched, nor anything inside them.
    stays_name=""
    stays=""
    if [ "$go_full" = false ]; then
        stays_name="Mediagg Server"
        stays="$(lines "$full_homes_here" "$full_media" "$either_homes_here" "$either_media")"
    elif [ "$go_lite" = false ]; then
        stays_name="Mediagg Server Lite"
        stays="$(lines "$lite_homes_here" "$lite_media" "$either_homes_here" "$either_media")"
    fi
    stays="$(printf '%s\n' "$stays" | grep . | while IFS= read -r k; do printf '%s\n' "$k"; canonical "$k"; done | awk '!seen[$0]++' || true)"
    in_stays() { [ -n "$stays" ] && printf '%s\n' "$stays" | grep -qxF "$1"; }

    # What goes: the edition's own, and what the two share when both go.
    added="$(lines $(if_go "$go_full" "$full_added") $(if_go "$go_lite" "$lite_added") $(if_go "$shared_go" "$shared_added") | tr '\n' ' ')"
    shortcuts="$(lines "$(if_go "$go_full" "$full_shortcuts")" "$(if_go "$go_lite" "$lite_shortcuts")" "$(if_go "$shared_go" "$shared_shortcuts")")"
    announce_gone="$(lines "$(if_go "$go_full" "$full_announce")" "$(if_go "$go_lite" "$lite_announce")" "$(if_go "$shared_go" "$shared_announce")")"
    avahi_gone="$(lines "$(if_go "$go_full" "$full_avahi")" "$(if_go "$go_lite" "$lite_avahi")")"
    update_gone="$(lines "$(if_go "$go_lite" "$lite_update")" "$(if_go "$go_lite" "$lite_command_dir")" "$(if_go "$go_full" "$full_command_dir")")"
    commands_gone="$(lines "$(if_go "$go_lite" "$lite_command")" "$(if_go "$go_full" "$full_command")")"
    cron_gone=false
    if [ "$go_lite" = true ]; then cron_gone="$lite_cron"; fi
    units=""
    if [ "$go_full" = true ]; then units="$full_units"; fi
    homes_here="$(lines "$(if_go "$go_full" "$full_homes_here")" "$(if_go "$go_lite" "$lite_homes_here")" "$(if_go "$shared_go" "$either_homes_here")")"
    own_containers="$(lines $(if_go "$go_full" "$own_full") $(if_go "$go_lite" "$own_lite"))"
    engine_containers="$(lines $(if_go "$go_full" "$engine_full") $(if_go "$go_lite" "$engine_lite"))"
    own_images="$(lines $(if_go "$go_full" "$own_full_images") $(if_go "$go_lite" "$own_lite_images"))"
    if [ "$shared_go" = true ]; then
        in_progress="$in_progress_all"
    elif [ "$go_lite" = true ]; then
        in_progress="$in_progress_lite"
    else
        in_progress="$in_progress_full"
    fi
    media_list="$(lines "$(if_go "$go_full" "$full_media")" "$(if_go "$go_lite" "$lite_media")" "$(if_go "$shared_go" "$either_media")")"
    engine_go=false
    if [ "$engine_there" = true ] && [ "$shared_go" = true ]; then engine_go=true; fi

    while IFS= read -r home; do
        [ -n "$home" ] || continue
        if [ -f "$home/manager/state.json" ]; then
            keep_list="$keep_list
$(existing_in "$home/manager/state.json")"
        fi
    done <<EOF
$homes_here
EOF
    keep_list="$(lines "$(printf '%s\n%s\n' "$keep_list" "$stays" | grep . | while IFS= read -r k; do printf '%s\n' "$k"; canonical "$k"; done)")"
    mount_list="$(lines "$(printf '%s\n' "$mount_list" | grep . | while IFS= read -r k; do printf '%s\n' "$k"; canonical "$k"; done)")"
    # A media folder is one Mediagg made: never your home folder, never one of yours, never inside one.
    media_list="$(printf '%s\n' "$media_list" | grep . | while IFS= read -r m; do
        c="$(canonical "$m")"
        if [ -d "$c" ] && deletable "$c"; then printf '%s\n' "$c"; fi
    done | awk '!seen[$0]++')"

    if [ -z "$homes_here$own_containers$engine_containers$added$units$shortcuts$commands_gone" ] && [ "$engine_go" = false ] &&
        { [ "$shared_go" = false ] || { [ ! -d "$app_data" ] && [ ! -f "$manifest" ]; }; }; then
        quit_desktop
        say "Nothing of $title's is on this computer."
        exit 0
    fi

    # ---- the plan, and the questions, before anything is removed
    if [ "$go_lite" = true ] && [ "$go_full" = true ] && [ "$lite_here" = true ] && [ "$full_here" = true ]; then
        say "Uninstalling $title — everything they put on this computer:"
    else
        say "Uninstalling $title — everything it put on this computer:"
    fi
    if [ -n "$homes_here" ]; then printf '%s\n' "$homes_here" | while IFS= read -r home; do
        printf '  Found: %s\n' "$home"
        # Where its passwords are, whole: secrets.json (0.26 on), or the settings file.
        if [ -f "$home/secrets.json" ]; then
            printf '  Settings and passwords: %s, %s\n' "$home/manager/state.json" "$home/secrets.json"
        elif [ -f "$home/manager/state.json" ]; then
            printf '  Settings and passwords: %s\n' "$home/manager/state.json"
        fi
    done; fi
    if [ -n "$own_containers$engine_containers" ]; then
        printf '  Found: containers %s\n' "$(lines $own_containers $engine_containers | paste -sd, - | sed 's/,/, /g')"
    fi
    if [ "$engine_go" = true ]; then printf "  Found: Mediagg's engine, in %s\n" "$engine_home"; fi
    if [ "$in_progress" -gt 0 ]; then say "$in_progress downloads in progress will stop."; fi
    if [ -n "$media_list" ]; then printf '%s\n' "$media_list" | while IFS= read -r m; do printf '  Media folder: %s\n' "$m"; done; fi

    delete_media="$delete_media_flag"
    if [ -n "$media_list" ] && [ "$delete_media" = false ] && [ "$interactive" = true ] &&
        ask "Delete your films, series and music in $(printf '%s\n' "$media_list" | paste -sd, - | sed 's/,/, /g') too?"; then
        delete_media=true
    fi
    remove_docker=false
    docker_by_mediagg=false
    if [ "$OS" = linux ] && [ "$shared_go" = true ] && [ "$(recorded docker | tail -1)" = installed-by-mediagg ] && command -v docker >/dev/null 2>&1; then
        docker_by_mediagg=true
        # Removing Docker removes every container and image in it. With anything not Mediagg's in it — a monitor,
        # another app — it is never offered: what else uses it is named instead.
        docker_others="$(own_docker ps -a --format '{{.Names}}' 2>/dev/null | grep -vxF "$(lines $own_containers "$NAME" "$LITE_NAME")" | paste -sd, - | sed 's/,/, /g' || true)"
        if [ -n "$docker_others" ]; then
            printf '  Keeps: Docker — other containers use it: %s\n' "$docker_others"
        elif [ "$interactive" = true ] && ask "Docker was installed by Mediagg, and nothing else uses it. Remove it too?"; then
            remove_docker=true
        fi
    fi
    if [ "$delete_media" = false ] && [ -n "$media_list" ]; then keep_list="$(lines "$keep_list" "$media_list")"; fi
    targets="$(lines "$(printf '%s\n' "$homes_here" | grep . | while IFS= read -r h; do canonical "$h"; done)" "$(if [ "$delete_media" = true ]; then printf '%s\n' "$media_list"; fi)")"
    targets="$(printf '%s\n' "$targets" | grep . | while IFS= read -r t; do if deletable "$t"; then printf '%s\n' "$t"; fi; done)"

    for item in $added; do printf '  Removes: %s\n' "$agents/$item.plist"; done
    for f in $commands_gone; do printf '  Removes: %s\n' "$f"; done
    if [ -n "$shortcuts" ]; then printf '%s\n' "$shortcuts" | while IFS= read -r app; do printf '  Removes: %s\n' "$app"; done; fi
    for unit in $units; do printf '  Removes: /etc/systemd/system/%s\n' "$unit"; done
    # One path a line, and names with spaces (Mediagg Server Lite Bonjour.app) kept whole.
    if [ -n "$announce_gone$avahi_gone" ]; then printf '%s\n%s\n' "$announce_gone" "$avahi_gone" | while IFS= read -r f; do if [ -n "$f" ]; then printf '  Removes: %s\n' "$f"; fi; done; fi
    if [ -n "$update_gone" ]; then printf '%s\n' "$update_gone" | while IFS= read -r f; do printf '  Removes: %s\n' "$f"; done; fi
    if [ "$cron_gone" = true ]; then printf "  Removes: the crontab line that updates Mediagg Server Lite from its page (%s)\n" "$(crontab -l 2>/dev/null | grep -oF -e "$LITE_UPDATE_CRON_NEW" -e "$LITE_UPDATE_CRON_OLD" | head -1)"; fi
    if [ -n "$own_containers" ]; then
        if [ "$go_full" = true ]; then
            printf '  Removes: containers %s, their volumes, the network %s, and the images Mediagg pulled\n' "$(printf '%s\n' "$own_containers" | paste -sd, - | sed 's/,/, /g')" "$NETWORK"
        else
            printf '  Removes: containers %s, their volumes, and the images Mediagg pulled\n' "$(printf '%s\n' "$own_containers" | paste -sd, - | sed 's/,/, /g')"
        fi
    fi
    if [ -n "$engine_containers" ]; then
        printf "  Removes: in Mediagg's engine, containers %s\n" "$(printf '%s\n' "$engine_containers" | paste -sd, - | sed 's/,/, /g')"
    fi
    if [ -n "$targets" ]; then printf '%s\n' "$targets" | while IFS= read -r t; do printf '  Deletes: %s\n' "$t"; done; fi
    if [ "$engine_go" = true ]; then printf "  Stops and deletes Mediagg's engine: its VM, every image in it, and %s\n" "$engine_home"; fi
    if [ "$OS" = macos ] && [ "$shared_go" = true ] && [ -d "$app_data" ]; then printf "  Deletes: %s\n" "$app_data"; fi
    if [ "$remove_docker" = true ]; then printf '  Removes: Docker, which Mediagg installed, with its images and containers (/var/lib/docker)\n'; fi
    if [ -n "$mount_list" ]; then printf '%s\n' "$mount_list" | while IFS= read -r k; do
        if [ -d "$k" ] && [ "$(canonical "$k")" = "$k" ]; then printf '  Keeps: %s — Mediagg Mount Location\n' "$k"; fi
    done; fi
    if [ -n "$keep_list" ]; then printf '%s\n' "$keep_list" | while IFS= read -r k; do
        if in_stays "$k"; then
            :
        elif printf '%s\n' "$media_list" | grep -qxF "$k"; then
            printf '  Keeps: %s — your films, series and music\n' "$k"
        elif [ -e "$k" ] && [ "$(canonical "$k")" = "$k" ]; then
            printf '  Keeps: %s — a folder you already had\n' "$k"
        fi
    done; fi
    if [ -n "$stays_name" ]; then printf '  Keeps: %s — its settings, containers and media\n' "$stays_name"; fi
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
    if [ -n "$shortcuts" ]; then printf '%s\n' "$shortcuts" | while IFS= read -r app; do rm -rf "$app"; done; fi
    if [ -n "$announce_gone" ]; then printf '%s\n' "$announce_gone" | while IFS= read -r f; do if [ -n "$f" ]; then rm -rf "$f"; fi; done; fi
    if [ -n "$update_gone" ]; then printf '%s\n' "$update_gone" | while IFS= read -r f; do rm -rf "$f"; done; fi
    rmdir "$HOME/.mediagg/commands" 2>/dev/null || true
    # The command in $COMMAND_BIN: with sudo where that folder needs it.
    for f in $commands_gone; do
        rm -f "$f" 2>/dev/null || true
        if [ -e "$f" ]; then
            if [ -n "$SUDO" ]; then
                $SUDO rm -f "$f" 2>/dev/null || true
            elif [ "$OS" = macos ] && [ "$interactive" = true ]; then
                sudo rm -f "$f" </dev/tty 2>/dev/null || true
            fi
        fi
        if [ -e "$f" ]; then left="$left
$f (removing it needs sudo: sudo rm $f)"; fi
    done
    if [ "$cron_gone" = true ]; then
        { crontab -l 2>/dev/null | grep -vF -e "$LITE_UPDATE_CRON_OLD" -e "$LITE_UPDATE_CRON_NEW" || true; } | crontab - 2>/dev/null || left="$left
the crontab line marked $LITE_UPDATE_CRON_NEW or $LITE_UPDATE_CRON_OLD (crontab -e)"
    fi
    for f in $avahi_gone; do $SUDO rm -f "$f" 2>/dev/null || left="$left
$f (removing it needs sudo)"; done
    if [ -n "$units" ]; then
        # shellcheck disable=SC2086
        $SUDO systemctl disable --now $units >/dev/null 2>&1 || true
        for unit in $units; do $SUDO rm -f "/etc/systemd/system/$unit" 2>/dev/null || true; done
        $SUDO systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    if [ "$OS" = macos ] && [ "$shared_go" = true ]; then stop_tailcat_runner "$app_data/tailcat"; fi
    # ---- 2. containers, volumes, network, images
    for d in $dockers; do
        dk="${d}_docker"
        if [ "$d" = own ]; then names="$own_containers"; else names="$engine_containers"; fi
        [ -n "$names" ] || continue
        say "Removing the containers…"
        # Media kept: the manager stopped first, not killed, so it writes Mediagg/.mediagg/restore.json as it stops.
        if [ "$delete_media" = false ]; then
            for name in "$NAME" "$LITE_NAME"; do
                if printf '%s\n' "$names" | grep -qxF "$name"; then $dk stop -t 30 "$name" >/dev/null 2>&1 || true; fi
            done
        fi
        # shellcheck disable=SC2086
        $dk rm -f -v $names >/dev/null 2>&1 || true
        if [ "$go_lite" = true ]; then $dk volume rm "$LITE_NAME-qbittorrent" >/dev/null 2>&1 || true; fi
        if [ "$go_full" = true ]; then
            volumes="$($dk volume ls -q --filter label=app.mediagg.stack 2>/dev/null || true)"
            # shellcheck disable=SC2086
            if [ -n "$volumes" ]; then $dk volume rm $volumes >/dev/null 2>&1 || true; fi
            $dk network rm "$NETWORK" >/dev/null 2>&1 || true
        fi
        # An image another container of yours still uses is not removed. The engine's go with it.
        if [ "$d" = own ]; then for image in $own_images; do own_docker rmi "$image" >/dev/null 2>&1 || true; done; fi
        left_over=""
        if [ "$go_full" = true ]; then left_over="$($dk ps -a --filter label=app.mediagg.stack --format '{{.Names}}' 2>/dev/null | grep -vxF "$LITE_NAME" || true)"; fi
        if [ "$go_lite" = true ] && $dk inspect -f '{{.Id}}' "$LITE_NAME" >/dev/null 2>&1; then left_over="$left_over $LITE_NAME"; fi
        if [ -n "$left_over" ]; then left="$left
containers $(lines $left_over | paste -sd, - | sed 's/,/, /g') ($d Docker)"; fi
    done
    quit_desktop
    # ---- 3. the settings folders, and the media if asked
    if [ -n "$targets" ]; then
        say "Deleting the settings folders…"
        printf '%s\n' "$targets" | while IFS= read -r t; do delete_tree "$t"; done
        left="$left
$(printf '%s\n' "$targets" | while IFS= read -r t; do if [ -e "$t" ] && ! holds_kept "$t"; then printf '%s\n' "$t"; fi; done)"
    fi
    # ---- 4. with both editions gone: Mediagg's engine, the Mac app's data, the record
    if [ "$engine_go" = true ]; then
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
    if [ "$OS" = macos ] && [ "$shared_go" = true ]; then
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
    # With the other edition staying, the record stays as it is: that edition's lines are in it.
    left="$(printf '%s\n' "$left" | grep . || true)"
    if [ -z "$left" ] && [ "$shared_go" = true ]; then
        kept_record="$(
            printf '%s\n' "$keep_list" | while IFS= read -r k; do
                if [ -e "$k" ] && ! printf '%s\n' "$media_list" | grep -qxF "$k"; then printf 'existing=%s\n' "$k"; fi
            done
            printf '%s\n' "$media_list" | while IFS= read -r m; do if [ -n "$m" ] && [ -e "$m" ]; then printf 'media=%s\n' "$m"; fi; done
            # The mount location before, offered again on a reinstall.
            recorded mount-lite | tail -1 | sed 's/^./mount-lite=&/'
            recorded mount-full | tail -1 | sed 's/^./mount-full=&/'
        )"
        if printf '%s\n' "$kept_record" | grep -q '^media='; then
            mkdir -p "$(dirname "$manifest")" 2>/dev/null && printf '%s\n' "$kept_record" >"$manifest" 2>/dev/null || true
        else
            rm -f "$manifest"
            rmdir "$(dirname "$manifest")" 2>/dev/null || true
        fi
    fi

    # ---- 5. what was removed, and what was kept
    if [ "$go_lite" = true ] && [ "$go_full" = true ] && [ "$lite_here" = true ] && [ "$full_here" = true ]; then
        say "$title are uninstalled."
    else
        say "$title is uninstalled."
    fi
    if [ -n "$targets" ]; then printf '%s\n' "$targets" | while IFS= read -r t; do
        if [ ! -e "$t" ]; then
            printf '  Deleted: %s\n' "$t"
        elif holds_kept "$t"; then
            printf '  Deleted: %s, all but the folders kept in it\n' "$t"
        fi
    done; fi
    if [ "$engine_go" = true ] && [ ! -e "$engine_home" ]; then printf "  Deleted: Mediagg's engine, %s\n" "$engine_home"; fi
    if [ -n "$keep_list" ] || [ -n "$stays_name" ]; then
        say "Kept:"
        printf '%s\n' "$keep_list" | while IFS= read -r k; do
            if [ -n "$k" ] && ! in_stays "$k" && [ -e "$k" ] && [ "$(canonical "$k")" = "$k" ]; then printf '  %s\n' "$k"; fi
        done
        if [ -n "$stays_name" ]; then printf '  %s — its settings, containers and media\n' "$stays_name"; fi
    fi
    if [ -n "$left" ]; then
        say "Not removed (run this again, with sudo where it needs it):"
        printf '%s\n' "$left" | grep . | while IFS= read -r l; do printf '  %s\n' "$l"; done
    fi
    if [ "$shared_go" = false ]; then
        :
    elif [ "$OS" = macos ]; then
        if [ -d /Applications/Docker.app ]; then say "Docker Desktop stays; remove it from Applications if nothing else uses it."; fi
        if [ -d "/Applications/Mediagg Server.app" ]; then say "Move Mediagg Server from Applications to the Bin."; fi
    elif [ "$remove_docker" = false ] && command -v docker >/dev/null 2>&1; then
        say "Docker stays installed; other things may use it."
    fi
    exit 0
}
if [ "$uninstall" = true ]; then uninstall_everything; fi

# ---------------------------------------------------------------- what the computer is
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

# ---------------------------------------------------------------- Docker
install_docker_macos() {
    if command -v docker >/dev/null 2>&1 || [ -d /Applications/Docker.app ]; then return 0; fi
    case "$(uname -m)" in arm64) arch=arm64 ;; *) arch=amd64 ;; esac
    say "Installing Docker Desktop, which is not on this Mac. It will ask for your password once."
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
# Docker Engine, from Docker's own install script — it knows Debian, Ubuntu, Raspberry Pi OS, Fedora
# and the rest. Started with the computer by systemd, so the stack is back after a restart with
# nobody signed in.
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

# ---------------------------------------------------------------- what it runs on
# On Linux, Docker Engine. On a Mac, Mediagg's engine or Docker Desktop — one for both editions:
#   1. Mediagg Server for macOS says which: MEDIAGG_ENGINE_LIMACTL and MEDIAGG_ENGINE_HOME for its engine,
#      MEDIAGG_ENGINE=docker for Docker Desktop; its choice is also kept in its own folder, which counts
#      when the script is run from Terminal on a Mac with the app;
#   2. --engine or --docker (MEDIAGG_ENGINE=mediagg or docker);
#   3. what a server set up here already runs on: engine= in ~/.mediagg/installed, or, for one set up
#      before that was recorded, Docker Desktop. It stays there: moving is not offered yet;
#   4. DOCKER_HOST set to another Docker: that one;
#   5. otherwise Mediagg's engine.
RUNTIME=""
ENGINE_BY_APP=false
# Run by the app itself (it passes its engine, or MEDIAGG_APP), not from Terminal on a Mac that has it.
RUN_BY_APP=false
if [ -n "${MEDIAGG_ENGINE_LIMACTL:-}${MEDIAGG_APP:-}" ]; then RUN_BY_APP=true; fi
if [ "$OS" = macos ] && [ -z "${MEDIAGG_ENGINE_LIMACTL:-}" ] && [ -z "$engine_wanted" ] && grep -qx own "$APP_DATA/engine" 2>/dev/null; then
    for candidate in "/Applications/Mediagg Server.app/Contents/Resources/engine" "$HOME/Applications/Mediagg Server.app/Contents/Resources/engine"; do
        if [ -x "$candidate/bin/limactl" ]; then
            MEDIAGG_ENGINE_LIMACTL="$candidate/bin/limactl"
            MEDIAGG_ENGINE_HOME="$ENGINE_HOME"
            break
        fi
    done
fi
if [ -n "${MEDIAGG_ENGINE_LIMACTL:-}" ]; then ENGINE_BY_APP=true; fi
LIMACTL="${MEDIAGG_ENGINE_LIMACTL:-$ENGINE_DIR/bin/limactl}"
# What a server set up on this Mac runs on: mediagg, docker, or nothing for none.
existing_engine() {
    r="$(recorded_engine)"
    if [ -n "$r" ]; then echo "$r" && return 0; fi
    case "$(cat "$APP_DATA/engine" 2>/dev/null || true)" in
        own) echo mediagg && return 0 ;;
        desktop) echo docker && return 0 ;;
    esac
    if [ -f "$ENGINE_AGENT" ] || grep -q "start engine" "$HOME/Library/LaunchAgents/app.mediagg.arrstack.plist" 2>/dev/null; then
        echo mediagg && return 0
    fi
    if [ -f "$STACK_HOME/manager/state.json" ] || [ -d "$LITE_HOME/manager" ] ||
        [ -f "$HOME/Library/LaunchAgents/app.mediagg.arrstack.plist" ] || [ -f "$HOME/Library/LaunchAgents/$LITE_LOGIN_AGENT_OLD.plist" ] ||
        [ -f "$HOME/Library/LaunchAgents/$LITE_LOGIN_AGENT_NEW.plist" ]; then
        echo docker
    fi
}
if [ "$OS" = linux ]; then
    RUNTIME=docker
elif [ "$ENGINE_BY_APP" = true ]; then
    RUNTIME=mediagg
else
    existing="$(existing_engine)"
    case "$engine_wanted:$existing" in
        mediagg:docker) fail "Mediagg Server on this Mac runs on Docker Desktop, and moving it into Mediagg's engine is not offered yet. Run this again without --engine: it stays on Docker Desktop, with everything kept." ;;
        docker:mediagg) fail "Mediagg Server on this Mac runs on Mediagg's engine, and moving it to Docker Desktop is not offered yet. Run this again without --docker: it stays on Mediagg's engine, with everything kept." ;;
    esac
    RUNTIME="${engine_wanted:-$existing}"
    if [ -z "$RUNTIME" ]; then
        RUNTIME=mediagg
        if [ -n "${DOCKER_HOST:-}" ] && [ "$DOCKER_HOST" != "unix://$ENGINE_SOCKET" ]; then RUNTIME=docker; fi
    elif [ "$RUNTIME" = docker ] && [ -z "$engine_wanted" ] && [ -z "$mode" ]; then
        say "Mediagg Server on this Mac runs on Docker Desktop, and stays there. Moving it into Mediagg's engine is not offered yet."
    fi
fi
if [ "$RUNTIME" = docker ] && [ -n "$engine_cpus$engine_memory" ]; then
    fail "--engine-cpus and --engine-memory size Mediagg's engine. This Mac's servers run on Docker Desktop: its size is in Docker Desktop's Settings › Resources."
fi
# The words for it, as the manager is told (MEDIAGG_RUNTIME) and --status says.
case "$OS:$RUNTIME" in
    macos:mediagg) RUNTIME_NAME=mediagg-engine ;;
    macos:docker) if [ -n "${DOCKER_HOST:-}" ]; then RUNTIME_NAME=docker; else RUNTIME_NAME=docker-desktop; fi ;;
    *) RUNTIME_NAME=docker-engine ;;
esac

lima() { LIMA_HOME="$ENGINE_HOME" "$LIMACTL" "$@"; }
# The engine's VM: Running, Stopped, or nothing when it has not been made.
engine_status() { lima list engine --format '{{.Status}}' 2>/dev/null || true; }
engine_docker_env() {
    PATH="$(dirname "$LIMACTL"):$PATH"
    DOCKER_HOST="unix://$ENGINE_SOCKET"
    DOCKER_CONFIG="$ENGINE_HOME/_docker"
    export DOCKER_HOST DOCKER_CONFIG
}
if [ "$RUNTIME" = mediagg ]; then engine_docker_env; fi
xml() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
# A word for a shell script, single-quoted.
quoted() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
gib() { awk -v b="$1" 'BEGIN { printf "%.1f", b / 1073741824 }'; }
# The larger of two numbers, as given.
larger() { awk -v a="$1" -v b="$2" 'BEGIN { print (a + 0 >= b + 0) ? a : b }'; }
same() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 == b + 0) }'; }

# Lima and the Docker CLI, downloaded and checked against the pins, into $ENGINE_DIR — again when the
# pins move on (a newer installer), the VM's disk kept. Sets engine_restart when Lima was replaced.
engine_fetch() {
    case "$(uname -m)" in
        arm64) lima_arch=arm64 docker_arch=aarch64 guest=aarch64 lima_sha="$LIMA_SHA256_ARM64" docker_sha="$DOCKER_SHA256_ARM64" ;;
        x86_64) lima_arch=x86_64 docker_arch=x86_64 guest=x86_64 lima_sha="$LIMA_SHA256_X86_64" docker_sha="$DOCKER_SHA256_X86_64" ;;
        *) fail "Mediagg's engine runs on Apple silicon and Intel Macs ($(uname -m) here)." ;;
    esac
    lima_url="https://github.com/lima-vm/lima/releases/download/v$LIMA_VERSION/lima-$LIMA_VERSION-Darwin-$lima_arch.tar.gz"
    docker_url="https://download.docker.com/mac/static/stable/$docker_arch/docker-$DOCKER_VERSION.tgz"
    # MEDIAGG_ENGINE_MIRROR is for test-install.sh: the same files, from a folder.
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
    for flag in $(quoted "$ENGINE_STOPPED") $(quoted "$STACK_HOME/stopped") $(quoted "$STACK_HOME/manager/no-start-at-login"); do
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
    engine_start_script
    rm -f "$ENGINE_STOPPED"
    sh "$ENGINE_DIR/start.sh" >"$ENGINE_HOME/start.log" 2>&1 ||
        fail "Mediagg's engine did not start (its last words: $(tail -1 "$ENGINE_HOME/start.log" 2>/dev/null | sed 's/.*msg="\([^"]*\)".*/\1/')). Run this again; all of it is in $ENGINE_HOME/start.log."
}

# Made, sized, started: the engine both editions run on, sized for the larger of them — or as
# --engine-cpus and --engine-memory say, which are kept for every run after.
engine_setup() {
    if [ "$EDITION" = lite ]; then
        cpus="$LITE_CPUS" memory="$LITE_MEMORY" disk="$LITE_DISK"
    else
        cpus="$FULL_CPUS" memory="$FULL_MEMORY" disk="$FULL_DISK"
    fi
    vm_made=false
    if [ -f "$ENGINE_HOME/engine/lima.yaml" ]; then vm_made=true; fi
    fetching=false
    if [ "$ENGINE_BY_APP" = false ] && [ "$(sed -n 's/^lima=//p' "$ENGINE_DIR/versions" 2>/dev/null || true) $(sed -n 's/^docker=//p' "$ENGINE_DIR/versions" 2>/dev/null || true)" != "$LIMA_VERSION $DOCKER_VERSION" ]; then
        fetching=true
    fi
    # The first time, or a newer engine, is said before it is downloaded.
    if [ "$dry_run" = false ]; then
        if [ "$vm_made" = false ]; then
            step "Setting up Mediagg's engine (about a minute, only this once)…" "Mediagg's engine is ready"
        elif [ "$fetching" = true ]; then
            step "Updating Mediagg's engine…" "Updated Mediagg's engine"
        fi
    fi
    if [ "$ENGINE_BY_APP" = false ]; then engine_fetch; fi
    # For test-install.sh: the download and its checks, and nothing after.
    if [ -n "${MEDIAGG_ENGINE_FETCH_ONLY:-}" ]; then
        if [ "$step_open" = true ]; then step_done; fi
        exit 0
    fi
    state=""
    now_cpus="" now_memory="" now_disk=""
    if [ "$vm_made" = true ] && [ -x "$LIMACTL" ]; then state="$(engine_status)"; fi
    if [ -n "$state" ]; then
        # shellcheck disable=SC2046
        set -- $(lima list engine --format '{{.CPUs}} {{.Memory}} {{.Disk}}' 2>/dev/null || echo 0 0 0)
        now_cpus="$1" now_memory="$(gib "$2")" now_disk="$(gib "$3")"
        cpus="$(larger "$now_cpus" "$cpus")"
        memory="$(larger "$now_memory" "$memory")"
        disk="$(larger "$now_disk" "$disk")"
    fi
    given="${engine_cpus:-$(recorded engine-cpus | tail -1)}"
    if [ -n "$given" ]; then cpus="$given"; fi
    given="${engine_memory:-$(recorded engine-memory | tail -1)}"
    if [ -n "$given" ]; then memory="$given"; fi
    ENGINE_CPUS="$cpus" ENGINE_MEMORY="$memory" ENGINE_DISK="$disk"
    resize=false
    if [ -n "$state" ] && { ! same "$cpus" "$now_cpus" || ! same "$memory" "$now_memory" || ! same "$disk" "$now_disk"; }; then resize=true; fi
    if [ "$dry_run" = true ]; then
        if [ "$vm_made" = false ]; then
            say "Would make Mediagg's engine in $ENGINE_HOME from its definition (desktop/src-tauri/engine.yaml): $cpus CPUs, at most $memory GB of memory and $disk GB of disk."
        elif [ "$resize" = true ]; then
            say "Would resize Mediagg's engine to $cpus CPUs, at most $memory GB of memory and $disk GB of disk, and restart it."
        fi
        if [ "$ENGINE_BY_APP" = false ]; then
            say "Would add $ENGINE_AGENT, which starts Mediagg's engine when you sign in."
        fi
        return 0
    fi
    if [ "$step_open" = false ]; then
        if [ "$resize" = true ]; then
            step "Resizing Mediagg's engine…" "Resized Mediagg's engine"
        elif [ "$state" != Running ]; then
            step "Starting Mediagg's engine…" "Mediagg's engine is running"
        fi
    fi
    mkdir -p "$ENGINE_HOME"
    if [ "$ENGINE_BY_APP" = false ]; then engine_yaml >"$ENGINE_DIR/engine.yaml"; fi
    if [ -n "$engine_cpus" ]; then record_only engine-cpus "$engine_cpus"; fi
    if [ -n "$engine_memory" ]; then record_only engine-memory "$engine_memory"; fi
    if [ "$vm_made" = false ]; then
        lima create --name=engine --tty=false --cpus="$cpus" --memory="$memory" --disk="$disk" "$(dirname "$LIMACTL")/../engine.yaml" >"$ENGINE_HOME/create.log" 2>&1 ||
            fail "Mediagg's engine could not be made. Run this again; if it fails again, what Lima said is in $ENGINE_HOME/create.log."
    elif [ "$resize" = true ]; then
        if [ "$state" = Running ]; then lima stop engine >/dev/null 2>&1 || true; fi
        lima edit --tty=false --cpus="$cpus" --memory="$memory" --disk="$disk" engine >"$ENGINE_HOME/edit.log" 2>&1 ||
            fail "Mediagg's engine could not be resized to $cpus CPUs and $memory GB. Lima's words are in $ENGINE_HOME/edit.log."
    fi
    engine_start_now
    if [ "$step_open" = true ]; then step_done; fi
    record_only engine mediagg
    record_only engine-home "$ENGINE_HOME"
    if [ "$ENGINE_BY_APP" = false ]; then engine_login_item; fi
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

# Starts the engine when you sign in: every container is `restart: unless-stopped`, so with the engine up
# every server is back. The app's own login item does this when the app set the engine up.
engine_login_item() {
    mkdir -p "$(dirname "$ENGINE_AGENT")"
    background_app "$ENGINE_DIR" "Mediagg Engine" app.mediagg.engine /bin/sh "$ENGINE_DIR/start.sh"
    cat >"$ENGINE_AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>app.mediagg.engine</string>
    <key>ProgramArguments</key>
    <array>
        <string>$(xml "$(background_app_program "$ENGINE_DIR" "Mediagg Engine")")</string>
        <string>login</string>
    </array>
$(background_app_plist_keys app.mediagg.engine)
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
PLIST
    # Loaded for the next sign-in; not run now, the engine is already up.
    launchctl bootout "gui/$(id -u)" "$ENGINE_AGENT" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$ENGINE_AGENT" 2>/dev/null || true
    record launchagent app.mediagg.engine
}

# ~/Applications/Mediagg Server.app (Lite: Mediagg Server Lite.app): what Spotlight and Launchpad find,
# opening the dashboard. Not when Mediagg Server for macOS — the real app, by that name — is here. Made
# here, so it carries no quarantine and Gatekeeper does not ask; its program is a two-line shell script.
# MediaggShortcut in its Info.plist marks it as this script's: --uninstall removes only one so marked.
SHORTCUT_MARK=MediaggShortcut
# The shortcut's icon, fetched from the site rather than carried in this script, and used only if it is
# the file that was published: the SHA-256 of each edition's .icns, changed here whenever the icon is.
ICON_URL=https://mediagg.app/icons
ICON_SHA256_FULL=23c47eec11be6396df1ed0b504431dfb49edc03df2a46abc0e43c9454a0e949a
ICON_SHA256_LITE=04d7bc8b2740c613636bc4b44aac3aac8bb41ac70c39abd39058fd8a14a6c495
# shortcut_icon <name> <sha256> <file>: the icon at <file>, or nothing. Any failure — offline, a changed
# file, no shasum — means a shortcut without an icon, as before, never an error.
shortcut_icon() {
    curl -fsSL --max-time 10 -o "$3" "$ICON_URL/$1.icns" 2>/dev/null || return 1
    [ "$(shasum -a 256 "$3" 2>/dev/null | cut -d' ' -f1)" = "$2" ]
}
shortcut_ours() { grep -q "<key>$SHORTCUT_MARK</key>" "$1/Contents/Info.plist" 2>/dev/null; }
shortcut_added=false
shortcut_macos() { # title port
    if [ "$RUN_BY_APP" = true ]; then return 0; fi
    app="$HOME/Applications/$1.app"
    # MEDIAGG_SYSTEM_APPLICATIONS is for test-install.sh, on a Mac that has the app in /Applications.
    system_apps="${MEDIAGG_SYSTEM_APPLICATIONS:-/Applications}"
    # The real app installs and opens the full stack only, so it stands in for the full stack's shortcut and
    # never for Lite's: that one is skipped only for an app of its own name.
    for there in "$system_apps/$1.app" "$app"; do
        if [ -d "$there" ] && ! shortcut_ours "$there"; then return 0; fi
    done
    if [ "$1" = "Mediagg Server" ]; then
        for there in "$system_apps/Mediagg Server.app" "$HOME/Applications/Mediagg Server.app"; do
            if [ -d "$there" ] && ! shortcut_ours "$there"; then return 0; fi
        done
    fi
    url="http://localhost:$2/"
    if [ "$dry_run" = true ]; then
        say "Would add $app, which opens $url."
        return 0
    fi
    id="app.mediagg.shortcut.server"; icon_name=mediagg-server; icon_sha="$ICON_SHA256_FULL"
    if [ "$1" = "Mediagg Server Lite" ]; then id="app.mediagg.shortcut.lite"; icon_name=mediagg-server-lite; icon_sha="$ICON_SHA256_LITE"; fi
    new=true
    if [ -d "$app" ]; then new=false; fi
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    icon_key=""
    if shortcut_icon "$icon_name" "$icon_sha" "$app/Contents/Resources/AppIcon.icns"; then
        icon_key="<key>CFBundleIconFile</key><string>AppIcon</string>"
    else
        rm -rf "$app/Contents/Resources"
    fi
    cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>open-dashboard</string>
    $icon_key
    <key>CFBundleIdentifier</key>
    <string>$id</string>
    <key>CFBundleName</key>
    <string>$1</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1</string>
    <key>LSUIElement</key>
    <true/>
    <key>$SHORTCUT_MARK</key>
    <true/>
</dict>
</plist>
PLIST
    printf '#!/bin/sh\n# Made by install.sh: opens the dashboard.\nexec /usr/bin/open %s\n' "$(quoted "$url")" >"$app/Contents/MacOS/open-dashboard"
    chmod +x "$app/Contents/MacOS/open-dashboard"
    # Touched last, so Finder redraws the icon it may already have cached for this name.
    touch "$app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app" >/dev/null 2>&1 || true
    record shortcut "$app"
    shortcut_added="$new"
}

# The Docker socket the server runs on, as other tools take it in DOCKER_HOST (a monitor such as Beszel): Mediagg's
# engine's, forwarded to the Mac; the DOCKER_HOST given; Docker Desktop's, as its context says; else Docker Engine's.
docker_socket() {
    case "$RUNTIME_NAME" in
        mediagg-engine) printf 'unix://%s' "$ENGINE_SOCKET" ;;
        docker) printf '%s' "$DOCKER_HOST" ;;
        docker-desktop)
            h="$($DOCKER context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)"
            printf '%s' "${h:-unix:///var/run/docker.sock}"
            ;;
        *) printf 'unix:///var/run/docker.sock' ;;
    esac
}
# ---------------------------------------------------------------- --status, --start, --stop
# The containers of both editions here: the full stack's (labelled app.mediagg.stack) and Lite's.
mediagg_containers() {
    {
        $DOCKER ps -a --filter label=app.mediagg.stack --format '{{.Names}}' 2>/dev/null || true
        for name in "$NAME" "$LITE_NAME"; do
            if $DOCKER inspect -f '{{.Id}}' "$name" >/dev/null 2>&1; then echo "$name"; fi
        done
    } | grep . | awk '!seen[$0]++' || true
}
docker_answers() { $DOCKER version --format '{{.Server.Version}}' >/dev/null 2>&1; }
# Memory the containers use now, in bytes, from `docker stats`.
containers_memory() {
    # shellcheck disable=SC2046
    $DOCKER stats --no-stream --format '{{.MemUsage}}' $(mediagg_containers) 2>/dev/null | awk '
        { split($1, a, /[A-Za-z]+/); v = a[1]; u = $1; sub(/^[0-9.]+/, "", u)
          m = (u == "KiB" || u == "kB") ? 1024 : (u == "MiB" || u == "MB") ? 1048576 : (u == "GiB" || u == "GB") ? 1073741824 : 1
          t += v * m }
        END { printf "%d", t }'
}
status_edition() { # title container home edition
    if docker_answers && $DOCKER inspect -f '{{.Id}}' "$2" >/dev/null 2>&1; then
        running="$($DOCKER inspect -f '{{.State.Running}}' "$2" 2>/dev/null || true)"
        version="$($DOCKER inspect -f '{{index .Config.Labels "org.opencontainers.image.version"}}' "$2" 2>/dev/null || true)"
        case "$version" in "" | "<no value>") version="$($DOCKER inspect -f '{{.Config.Image}}' "$2" 2>/dev/null || true)" ;; esac
        published="$($DOCKER port "$2" 7979/tcp 2>/dev/null | head -1 || true)"
        port="${published##*:}"
        if [ "$running" = true ]; then say "$1: running"; else say "$1: stopped"; fi
        if [ -n "$port" ]; then
            case "$published" in
                127.0.0.1:*) printf '  Address: http://localhost:%s/ (on this %s only)\n' "$port" "$computer_word" ;;
                *)
                    if [ -n "${local_name:-}" ]; then printf '  Address: http://%s:%s/\n' "$local_name" "$port"; fi
                    for ip in $(printf '%s' "$addresses" | tr ',' ' '); do printf '  Address: http://%s:%s/\n' "$ip" "$port"; done
                    printf '  On this %s: http://localhost:%s/\n' "$computer_word" "$port"
                    ;;
            esac
        fi
        printf '  Version: %s\n' "${version:-unknown}"
        if [ "$4" = lite ]; then lite_update_status "$3"; fi
        announce_status "$4"
    elif [ -d "$3/manager" ]; then
        if [ "$RUNTIME" = mediagg ] && [ "$(engine_status)" != Running ]; then
            say "$1: stopped, with Mediagg's engine"
        else
            say "$1: not running (its container is not there; run the install command again)"
        fi
    else
        return 1
    fi
    printf '  Its folder: %s\n' "$3"
    if [ -f "$3/secrets.json" ]; then printf '  Passwords and keys: %s\n' "$3/secrets.json"; fi
}
# Lite's update from its page: whether its helper is set up (lite_update_helper), and how the last one went.
lite_update_status() { # home
    helper=false
    # By either name: a new install's (0.26), or those before, which an install from before keeps.
    for names in true false; do
        helper_names "$names"
        if [ "$helper" = false ] && [ -f "$1/update/helper" ] && [ -x "$LITE_UPDATE_SCRIPT" ]; then
            if [ "$OS" = macos ] && [ -f "$HOME/Library/LaunchAgents/$LITE_UPDATE_AGENT.plist" ]; then helper="the LaunchAgent $LITE_UPDATE_AGENT"; fi
            if [ "$OS" = linux ] && crontab -l 2>/dev/null | grep -qF "$LITE_UPDATE_CRON"; then helper="a crontab line ($LITE_UPDATE_CRON)"; fi
        fi
    done
    if [ "$helper" = false ]; then
        printf '  Update from its page: not set up (run the install command again)\n'
        return 0
    fi
    last="$(sed -n 's/^state=//p' "$1/update/status" 2>/dev/null | head -1)"
    case "$last" in
        running) last=", updating now" ;;
        done)
            v="$(sed -n 's/^version=//p' "$1/update/status" | head -1)"
            last=", last update done${v:+ ($v)}"
            ;;
        failed) last=", last update failed: $(sed -n 's/^reason=//p' "$1/update/status" | head -1)" ;;
    esac
    printf '  Update from its page: on, by %s%s\n' "$helper" "$last"
}
status_everything() {
    if docker_answers; then homes_from_containers; fi
    "facts_$OS"
    addresses="$(printf '%s\n' $addresses | awk '!seen[$0]++' | grep -E '^(192\.168|10\.|172\.(1[6-9]|2[0-9]|3[01])\.)' | paste -sd, - || true)"
    computer_word=computer
    if [ "$OS" = macos ]; then computer_word=Mac; fi
    # --lite or --full: that edition only; neither (or --all), both.
    found=false
    if [ "$edition_flag" != lite ] && status_edition "Mediagg Server" "$NAME" "$STACK_HOME" full; then found=true; fi
    if [ "$edition_flag" != full ] && status_edition "Mediagg Server Lite" "$LITE_NAME" "$LITE_HOME" lite; then found=true; fi
    if [ "$found" = false ]; then
        case "$edition_flag" in
            lite) say "Mediagg Server Lite is not set up on this computer." ;;
            full) say "Mediagg Server is not set up on this computer." ;;
            *) say "No Mediagg Server is set up on this computer." ;;
        esac
        if [ "$RUNTIME" != mediagg ] || [ -z "$(engine_status)" ]; then exit 0; fi
    fi
    case "$RUNTIME_NAME" in
        mediagg-engine)
            state="$(engine_status)"
            say "Runs on: Mediagg's engine, a small Linux VM on this Mac — ${state:-not made yet}"
            printf '  In: %s\n' "$ENGINE_HOME"
            if [ "$state" = Running ]; then
                used="$(lima shell --workdir / engine cat /proc/meminfo 2>/dev/null | awk '/^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 } END { if (t) printf "%.1f", (t - a) / 1048576 }' || true)"
                disk="$(du -sk "$ENGINE_HOME/engine" 2>/dev/null | awk '{ printf "%.1f", $1 / 1048576 }')"
                printf '  Using %s GB of memory and %s GB of disk\n' "${used:-?}" "${disk:-?}"
            fi
            lima_now="$("$LIMACTL" --version 2>/dev/null | awk '{ print $NF }')"
            printf '  Lima %s, Docker %s\n' "${lima_now:-?}" "$($DOCKER version --format '{{.Server.Version}}' 2>/dev/null || echo '(stopped)')"
            if [ -f "$ENGINE_AGENT" ] || [ "$ENGINE_BY_APP" = true ]; then
                if [ -e "$ENGINE_STOPPED" ]; then
                    printf '  Starts when you sign in: no — stopped with --stop, until --start\n'
                else
                    printf '  Starts when you sign in: yes\n'
                fi
            fi
            ;;
        docker-desktop | docker)
            if [ "$RUNTIME_NAME" = docker-desktop ]; then what="Docker Desktop"; else what="Docker at $DOCKER_HOST"; fi
            if docker_answers; then
                say "Runs on: $what $($DOCKER version --format '{{.Server.Version}}' 2>/dev/null) — running"
                printf '  Its servers use %s GB of memory\n' "$(gib "$(containers_memory)")"
                raw="$HOME/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"
                if [ "$RUNTIME_NAME" = docker-desktop ] && [ -f "$raw" ]; then
                    printf "  Docker Desktop's disk takes %s GB on this Mac (everything in Docker, not only Mediagg)\n" "$(du -sk "$raw" | awk '{ printf "%.1f", $1 / 1048576 }')"
                fi
            else
                say "Runs on: $what — not running"
            fi
            ;;
        *)
            if docker_answers; then
                say "Runs on: Docker Engine $($DOCKER version --format '{{.Server.Version}}' 2>/dev/null), started with the computer by systemd — running"
                printf '  Its servers use %s GB of memory\n' "$(gib "$(containers_memory)")"
            else
                say "Runs on: Docker Engine — not running (see: sudo systemctl status docker)"
            fi
            ;;
    esac
    printf '  Docker socket: %s\n' "$(docker_socket)"
    exit 0
}
# ---------------------------------------------------------------- each edition's own command, written
# (See "each edition's own command" above.) What this run was given that the command's runs need too (COMMAND_ENV).
command_env() { if [ -n "$COMMAND_ENV" ]; then printf '%s\n' "$COMMAND_ENV"; fi; }
# The wrapper in $COMMAND_BIN: it only runs command.sh in the user's folder, which every run may rewrite.
command_wrapper() { # lite|full
    printf '#!/bin/sh\n# %s: %s'"'"'s command, added by install.sh. It runs the command kept in the folder below.\nexec /bin/sh %s "$@"\n' \
        "$COMMAND_MARK" "$(product_of "$1")" "$(quoted "$(command_dir "$1")/command.sh")"
}
command_script() { # lite|full
    flag="$(flag_of "$1")"
    cat <<HEAD
#!/bin/sh
# $(command_name "$1"): $(product_of "$1")'s command, written by install.sh. It acts on $(product_of "$1") only, with
# the install script kept beside it. Rewritten by every run of the install script.
here=$(quoted "$(command_dir "$1")")
url=$(quoted "$INSTALLER_URL")
name=$(command_name "$1")
flag=$flag
export HOME=$(quoted "$HOME")
export PATH="/usr/local/bin:/opt/homebrew/bin:\$PATH:/usr/bin:/bin:/usr/sbin:/sbin"
export MEDIAGG_INSTALLER_URL="\$url"
$(command_env)
HEAD
    cat <<'BODY'
usage() {
    printf '%s status      whether it is running, its address and version\n' "$name"
    printf '%s start       starts it\n' "$name"
    printf '%s stop        stops it, also after a restart, until start\n' "$name"
    printf '%s update      updates it to the newest version\n' "$name"
    printf '%s uninstall   removes it from this computer\n' "$name"
}
case "${1:-help}" in
    status) exec /bin/sh "$here/install.sh" --status "$flag" ;;
    start) exec /bin/sh "$here/install.sh" --start "$flag" ;;
    stop) exec /bin/sh "$here/install.sh" --stop "$flag" ;;
    uninstall) exec /bin/sh "$here/install.sh" --uninstall "$flag" ;;
    update)
        rm -f "$here/install.sh.new"
        if ! curl -fsSL "$url" -o "$here/install.sh.new"; then
            rm -f "$here/install.sh.new"
            echo "The install script could not be downloaded from $url." >&2
            exit 1
        fi
        /bin/sh "$here/install.sh.new" "$flag" || { s=$?; rm -f "$here/install.sh.new"; exit "$s"; }
        if [ -f "$here/install.sh.new" ]; then mv -f "$here/install.sh.new" "$here/install.sh"; fi
        ;;
    help | -h | --help) usage ;;
    *)
        usage >&2
        exit 2
        ;;
esac
BODY
}
# command_keep EDITION: the user's part, no sudo — the copy of this script (this file, when run from one; else
# downloaded from INSTALLER_URL) and command.sh. Each written beside and moved into place: a running one is not
# changed under it.
command_keep() {
    dir="$(command_dir "$1")"
    mkdir -p "$dir" 2>/dev/null || return 1
    if [ -f "$0" ] && sed -n 2p "$0" 2>/dev/null | grep -q '^# Mediagg Server and Mediagg Server Lite'; then
        cp "$0" "$dir/install.sh.tmp" 2>/dev/null || return 1
    else
        curl -fsSL "$INSTALLER_URL" -o "$dir/install.sh.tmp" 2>/dev/null || { rm -f "$dir/install.sh.tmp"; return 1; }
    fi
    mv -f "$dir/install.sh.tmp" "$dir/install.sh" || return 1
    command_script "$1" >"$dir/command.sh.tmp" && mv -f "$dir/command.sh.tmp" "$dir/command.sh"
}
# The settings folder's note of the command, for the dashboard: a first install adds it after the container runs.
command_note() { # lite|full path (empty: none)
    if [ "$1" = lite ]; then note="$LITE_HOME/manager/command"; else note="$STACK_HOME/manager/command"; fi
    if [ -z "$2" ]; then
        rm -f "$note" 2>/dev/null || $SUDO rm -f "$note" 2>/dev/null || true
    elif [ -d "$(dirname "$note")" ]; then
        printf '%s\n' "$2" >"$note" 2>/dev/null || printf '%s\n' "$2" | $SUDO tee "$note" >/dev/null 2>&1 || true
    fi
}
# command_add EDITION: the user's part, then the wrapper — with sudo when $COMMAND_BIN needs it (on a Mac, sudo's
# own Password: prompt).
command_add() {
    path="$(command_path "$1")"
    command_keep "$1" || { say "The $(command_name "$1") command could not be added: $(command_dir "$1") could not be written."; return 1; }
    by=""
    if [ -d "$COMMAND_BIN" ]; then
        [ -w "$COMMAND_BIN" ] || by=sudo
    elif [ ! -w "$(dirname "$COMMAND_BIN")" ]; then
        by=sudo
    fi
    if [ "$(id -u)" = 0 ]; then by=""; fi
    if ! command_wrapper "$1" | $by sh -c 'mkdir -p "$1" && cat >"$2" && chmod 755 "$2"' sh "$COMMAND_BIN" "$path"; then
        say "The $(command_name "$1") command could not be added to $COMMAND_BIN."
        return 1
    fi
    record_only "command-$1" "$path"
    command_note "$1" "$path"
}
# At the end of a run for EDITION: the command, refreshed when it is there; offered on a first install only.
command_offer() {
    name="$(command_name "$EDITION")"
    if [ "$dry_run" = false ] && p="$(command_installed "$EDITION")"; then
        command_keep "$EDITION" || true
        command_note "$EDITION" "$p"
        return 0
    fi
    if [ "$dry_run" = false ]; then command_note "$EDITION" ""; fi
    # Never asked: on a run again, by the Mac app or Lite's Update button, once declined, or in no terminal.
    if [ "$set_up" = true ] || [ "$RUN_BY_APP" = true ] || [ -n "${MEDIAGG_LITE_UPDATE_RUN:-}" ] || [ -n "$(recorded "command-$EDITION")" ]; then return 0; fi
    { : </dev/tty; } 2>/dev/null || return 0
    if [ "$OS" = linux ]; then
        if [ "$dry_run" = true ]; then say "Would add the command $name, for status, start, stop, update and uninstall ($(command_path "$EDITION"))." && return 0; fi
        if command_add "$EDITION"; then say "Added the command $name, for status, start, stop, update and uninstall."; fi
        return 0
    fi
    if [ "$dry_run" = true ]; then say "Would ask: Add the $name command, for status, start, stop, update and uninstall? [y/N]" && return 0; fi
    if ask "Add the $name command, for status, start, stop, update and uninstall?"; then
        if command_add "$EDITION"; then say "Added: $name status, start, stop, update and uninstall."; fi
    else
        record_only "command-$EDITION" declined
    fi
}
# --add-command: the edition given, or the one here.
add_command() {
    ed="$uninstall_edition"
    if [ "$ed" = all ]; then fail "--add-command adds one edition's command: give --lite or --full."; fi
    if [ -z "$ed" ]; then
        if docker_answers; then homes_from_containers; fi
        lite_is=false full_is=false
        if edition_here lite; then lite_is=true; fi
        if edition_here full; then full_is=true; fi
        if [ "$lite_is" = true ] && [ "$full_is" = true ]; then
            fail "Both Mediagg Server and Mediagg Server Lite are on this computer. Give which command to add: --lite for mediagg-server-lite, --full for mediagg-server."
        elif [ "$lite_is" = true ]; then
            ed=lite
        elif [ "$full_is" = true ]; then
            ed=full
        else
            fail "No Mediagg Server is set up on this computer."
        fi
    elif docker_answers; then
        homes_from_containers
    fi
    name="$(command_name "$ed")"
    if [ "$dry_run" = true ]; then
        say "Would add the command $name ($(command_path "$ed")), for status, start, stop, update and uninstall of $(product_of "$ed"), and keep the install script it runs in $(command_dir "$ed")."
        exit 0
    fi
    command_add "$ed" || exit 1
    say "Added: $name status, start, stop, update and uninstall."
    exit 0
}

# --stop and --start, one edition at a time (--lite, --full; --all both; none given, the one here, or asked):
# `docker stop` of that edition's containers — all `restart: unless-stopped`, which Docker never starts again
# after a stop by hand, also after a restart of Docker, the engine's VM or the computer — and on Mediagg's engine
# the engine too, once nothing of Mediagg runs in it (kept from starting at sign-in until --start). --start
# starts the engine or Docker when they are not running, then only that edition's containers. What each stopped
# is kept (~/.mediagg/stopped-lite, stopped-full), so a service you turned off stays off. ~/.mediagg/stopped
# is the list of both, before 0.27.
stopped_list="$HOME/.mediagg/stopped"
stopped_of() { printf '%s/.mediagg/stopped-%s' "$HOME" "$1"; }
# Its container in this Docker, or its settings folder.
edition_here() { # lite|full
    if [ "$1" = lite ]; then
        $DOCKER inspect -f '{{.Id}}' "$LITE_NAME" >/dev/null 2>&1 || [ -d "$LITE_HOME/manager" ]
    else
        $DOCKER inspect -f '{{.Id}}' "$NAME" >/dev/null 2>&1 || [ -d "$STACK_HOME/manager" ]
    fi
}
edition_containers() { # lite|full
    if [ "$1" = lite ]; then
        if $DOCKER inspect -f '{{.Id}}' "$LITE_NAME" >/dev/null 2>&1; then printf '%s\n' "$LITE_NAME"; fi
    else
        mediagg_containers | grep -vxF "$LITE_NAME" || true
    fi
}
running_of() { # names, one a line: those running
    [ -n "$1" ] || return 0
    $DOCKER ps --format '{{.Names}}' 2>/dev/null | grep -xF "$1" || true
}
start_stop() {
    if docker_answers; then homes_from_containers; fi
    verb=Stop
    if [ "$mode" = start ]; then verb=Start; fi
    case "$uninstall_edition" in
        lite | full) editions="$uninstall_edition" ;;
        all) editions="full lite" ;;
        *)
            editions=""
            if edition_here full; then editions="full"; fi
            if edition_here lite; then editions="$editions lite"; fi
            if [ "$editions" = "full lite" ]; then
                asked=0
                ask_which "$verb" || asked=$?
                if [ "$asked" = 1 ]; then fail "No answer: nothing was changed."; fi
                if [ "$asked" = 2 ]; then both_here_refused "$mode"; fi
                case "$chosen" in lite | full) editions="$chosen" ;; esac
            fi
            ;;
    esac
    editions="$(printf '%s' "$editions" | sed 's/^ *//')"
    [ -n "$editions" ] || { say "No Mediagg Server is set up on this computer." && exit 0; }
    again=""
    if [ "$(printf '%s' "$editions" | wc -w | tr -d ' ')" = 1 ]; then
        if p="$(command_installed "$editions")"; then again="$(basename "$p") start"; else again="curl -fsSL https://mediagg.app/install.sh | sh -s -- --start $(flag_of "$editions")"; fi
    else
        again="curl -fsSL https://mediagg.app/install.sh | sh -s -- --start --all"
    fi
    if [ "$mode" = stop ]; then
        if [ "$dry_run" = true ]; then
            for ed in $editions; do
                names="$(edition_containers "$ed" | paste -sd' ' -)"
                say "Would stop $(product_of "$ed")'s containers${names:+: $names}; they would stay stopped, also after a restart, until --start."
            done
            if [ "$RUNTIME" = mediagg ]; then say "Would stop Mediagg's engine too, when nothing else of Mediagg runs in it, and keep it from starting at sign-in until --start."; fi
            exit 0
        fi
        if [ "$RUNTIME" = mediagg ]; then
            [ -x "$LIMACTL" ] && [ -n "$(engine_status)" ] || fail "Mediagg's engine is not set up on this Mac."
        elif ! docker_answers; then
            say "Docker is not running, so neither is Mediagg Server." && exit 0
        fi
        for ed in $editions; do
            names="$(running_of "$(edition_containers "$ed")")"
            if [ -z "$names" ]; then
                say "$(product_of "$ed") is not running."
                continue
            fi
            mkdir -p "$(dirname "$(stopped_of "$ed")")" && printf '%s\n' "$names" >"$(stopped_of "$ed")"
            # shellcheck disable=SC2086
            $DOCKER stop $names >/dev/null || fail "Not everything stopped. See: $DOCKER ps"
            say "Stopped $(product_of "$ed"): $(printf '%s\n' "$names" | paste -sd' ' -)."
        done
        # The engine with them, once nothing of Mediagg runs in it.
        if [ "$RUNTIME" = mediagg ] && [ -z "$(running_of "$(mediagg_containers)")" ]; then
            : >"$ENGINE_STOPPED"
            lima stop engine >/dev/null 2>&1 || fail "Mediagg's engine did not stop. See: LIMA_HOME=$ENGINE_HOME $LIMACTL list"
            say "Mediagg's engine is stopped too: nothing else of Mediagg runs in it."
        fi
        say "It stays stopped, also after a restart, until:"
        printf '    %s\n' "$again"
    else
        if [ "$dry_run" = true ]; then
            if [ "$RUNTIME" = mediagg ]; then say "Would start Mediagg's engine, when it is not running."; fi
            for ed in $editions; do say "Would start $(product_of "$ed")'s containers."; done
            exit 0
        fi
        if [ "$RUNTIME" = mediagg ]; then
            [ -x "$LIMACTL" ] && [ -n "$(engine_status)" ] || fail "Mediagg's engine is not set up on this Mac."
            if [ -e "$ENGINE_STOPPED" ] || [ "$(engine_status)" != Running ] || ! docker_answers; then
                say "Starting Mediagg's engine…"
                engine_start_now
                say "Mediagg's engine is running."
            fi
        elif [ "$OS" = macos ] && [ "$RUNTIME_NAME" = docker-desktop ]; then
            start_docker_macos
        elif [ "$OS" = linux ]; then
            start_docker_linux
        fi
        for ed in $editions; do
            all="$(edition_containers "$ed")"
            names="$(cat "$(stopped_of "$ed")" 2>/dev/null || true)"
            # Before 0.27, both editions' in one list.
            if [ -z "$names" ] && [ -f "$stopped_list" ] && [ -n "$all" ]; then names="$(grep -xF "$all" "$stopped_list" || true)"; fi
            if [ -z "$names" ]; then names="$all"; fi
            if [ -z "$names" ]; then
                say "$(product_of "$ed") is not set up on this computer."
                continue
            fi
            # shellcheck disable=SC2086
            $DOCKER start $names >/dev/null || fail "Not everything started. See: $DOCKER ps -a"
            rm -f "$(stopped_of "$ed")"
            if [ -f "$stopped_list" ]; then
                rest="$(grep -vxF "$names" "$stopped_list" || true)"
                if [ -n "$rest" ]; then printf '%s\n' "$rest" >"$stopped_list"; else rm -f "$stopped_list"; fi
            fi
            say "Started $(product_of "$ed"): $(printf '%s\n' "$names" | paste -sd' ' -)."
        done
    fi
    exit 0
}
if [ "$mode" = status ]; then status_everything; fi
if [ "$mode" = add-command ]; then add_command; fi
if [ -n "$mode" ]; then start_stop; fi

# ---------------------------------------------------------------- which Mediagg Server
# The first question, asked only on a first install: once one of them is set up here, this run is for that
# one and asks nothing (an existing full install stays the full edition). With both set up, it is Lite's, the
# recommended one, and the full edition is named with how to update it. Lite is the recommended, first and
# default choice: Enter picks it, and so does a run without a terminal to ask in. Mediagg Server
# for macOS (MEDIAGG_ENGINE_LIMACTL), which is the full stack's.
if [ -z "$EDITION" ] && [ "$RUN_BY_APP" = true ]; then EDITION=full; fi
if [ -z "$EDITION" ]; then
    full_there=false
    lite_there=false
    if [ -f "$STACK_HOME/manager/state.json" ]; then full_there=true; fi
    if [ -f "$LITE_HOME/manager/state.json" ] || [ -d "$LITE_HOME/manager" ]; then lite_there=true; fi
    EDITION=lite
    if [ "$full_there" = true ] && [ "$lite_there" = false ]; then
        EDITION=full
    elif [ "$full_there" = true ]; then
        say "Mediagg Server Lite and Mediagg Server are both on this computer: this run updates Mediagg Server Lite. Mediagg Server updates from its own page, or with --full."
    elif [ "$full_there" = false ] && [ "$lite_there" = false ] &&
        { question "Which Mediagg Server?" && printf '  1  %s\n  2  %s\n' "Mediagg Server Lite (recommended)" "Mediagg Server"; } 2>/dev/null >/dev/tty; then
        while :; do
            printf '> ' 2>/dev/null >/dev/tty
            read -r answer 2>/dev/null </dev/tty || answer=""
            case "$answer" in
                "" | 1) EDITION=lite && break ;;
                2) EDITION=full && break ;;
            esac
        done
        printf '\n' 2>/dev/null >/dev/tty
    fi
fi
case "$EDITION" in
    full) ;;
    lite) IMAGE="$LITE_IMAGE" ;;
    *) fail "MEDIAGG_EDITION is \"$EDITION\": it must be full or lite." ;;
esac
edition_title="Mediagg Server"
own_folder="MediaggServer"
if [ "$EDITION" = lite ]; then edition_title="Mediagg Server Lite" own_folder="MediaggServerLite"; fi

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

# ---------------------------------------------------------------- Docker, or Mediagg's engine
# Up before the questions below, so what a server here already has is read from its container.
if [ "$RUNTIME" = mediagg ]; then
    engine_setup
elif [ "$dry_run" = false ]; then
    "install_docker_$OS"
    "start_docker_$OS"
    if [ "$OS" = macos ]; then record_only engine docker; fi
fi
# A server here is where its container has it, whatever the record or the folders say.
homes_from_containers

# ---------------------------------------------------------------- the Mediagg Mount Location
# One folder question, for both editions: the drive or folder Mediagg can access, mounted read-only into its
# container(s) — never the whole home folder, which made macOS ask about Dropbox, Desktop and drives the user
# never pointed it at. Its one writable part is Mediagg's own folder inside it — for a new install (0.26)
# `MediaggServer/` or `MediaggServerLite/` (Films, Series, Music, Audiobooks, Podcasts, Downloading), before it
# `Mediagg/` — marked by .mediagg/folder.json, which names the product; one without that mark is someone else's,
# and `MediaggServerLite2` is made beside it; one marked as the other product's is never written to. MEDIAGG_MOUNT gives the location ahead (MEDIAGG_LITE_READS, its earlier name, too), and changes
# it on a run again. Asked only on a first install: a run again — the update — asks nothing and keeps the one
# before; with none on record (a Lite set up before 0.23.0, which asked none), it mounts none, and the server
# keeps exactly the access it had. Finder's or the desktop's folder picker where there is one, else typed,
# Enter taking [default]. When one is chosen — a first install, or MEDIAGG_MOUNT — never the whole computer (/)
# or the home folder (mount_refused): asked again, or refused when given. One on record is kept as it is.
MOUNT_QUESTION="Choose Mediagg Mount Location. Mediagg can only access this location."
pick_mount() { # suggestion (where the picker opens), default (what Enter means when typed; empty: none)
    if [ "$OS" = macos ] && [ -z "${SSH_CONNECTION:-}" ] && command -v osascript >/dev/null 2>&1; then
        question "$MOUNT_QUESTION" 2>/dev/null >/dev/tty || { say "$MOUNT_QUESTION" >&2; return 0; }
        osascript -e "POSIX path of (choose folder with prompt \"$MOUNT_QUESTION\" default location (POSIX file \"$1\"))" 2>/dev/null || true
    elif [ "$OS" = linux ] && [ "$headless" = false ] && command -v zenity >/dev/null 2>&1; then
        question "$MOUNT_QUESTION" 2>/dev/null >/dev/tty || { say "$MOUNT_QUESTION" >&2; return 0; }
        zenity --file-selection --directory --title="$MOUNT_QUESTION" --filename="$1/" 2>/dev/null || true
    else
        { question "$MOUNT_QUESTION"; } 2>/dev/null >/dev/tty || { say "$MOUNT_QUESTION" >&2; return 0; }
        if [ -n "$2" ]; then
            read_path "[$(tilde "$2")] "
        elif [ "$EDITION" = lite ]; then
            read_path "[none] "
        else
            read_path "Folder: "
        fi
    fi
}
# Why [1] cannot be the Mediagg Mount Location, printed, when it cannot: the whole computer, or the whole home
# folder — whose Desktop, Documents and other apps' folders Mediagg has no business reading. By real paths.
mount_refused() {
    mount_real="$(canonical "$1")"
    if [ "$mount_real" = / ]; then
        printf 'the whole computer'
    elif [ "$mount_real" = "$(canonical "$HOME")" ]; then
        printf 'your whole home folder'
    else
        return 1
    fi
}
# Asked in the terminal. Under `curl | sh` the script is stdin, so the answer comes from the terminal
# itself. bash's own line editor where there is bash: Tab completes a path, as at a prompt; the
# answer goes through a file, since its editing is drawn on the terminal.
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
# A path as typed — ~, or relative to here — made absolute, without its last /.
absolute() {
    case "$1" in
        "~") path="$HOME" ;;
        "~/"*) path="$HOME/${1#"~/"}" ;;
        "" | /*) path="$1" ;;
        *) path="$PWD/$1" ;;
    esac
    if [ "$path" = / ]; then printf '/'; else printf '%s' "${path%/}"; fi
}
# Mediagg only writes into a folder that is new or empty, or holds nothing but what Mediagg made there
# itself — or is the one this install already uses ($2). One of yours, with files in it, is refused.
check_media_folder() {
    [ "$1" != "$2" ] && [ -d "$1" ] || return 0
    # Each product downloads only into its own folder: never one marked as the other's, even renamed.
    if mark_others "$1"; then fail "$1 is $(mark_product "$1")'s folder, and $edition_title never writes into it. Choose another folder."; fi
    ours "$1" && return 0
    foreign="$(ls -A "$1" 2>/dev/null | grep -v -x -e movies -e tv -e music -e audiobooks -e podcasts -e downloads -e torrents -e media -e .DS_Store || true)"
    [ -z "$foreign" ] || fail "$1 already has files in it, and Mediagg never writes into a folder that was already there. Choose a new folder, for example $1/mediagg."
}
# The folder this one replaces, when it has anything in it: kept, and read, as a folder you already have.
has_files() { [ -d "$1" ] && [ -n "$(ls -A "$1" 2>/dev/null || true)" ]; }
# Mediagg's own folder: its mark, and the one folder name for each kind (Folders.MOUNT_LAYOUT in the manager).
MEDIAGG_MARK=".mediagg/folder.json"
ours() { [ -f "$1/$MEDIAGG_MARK" ]; }
# The product a mark names (0.26 on: "Mediagg Server" or "Mediagg Server Lite"); empty for a mark from before.
mark_product() { sed -n 's/.*"product": *"\([^"]*\)".*/\1/p' "$1/$MEDIAGG_MARK" 2>/dev/null | head -1; }
# Marked as the other product's folder: never written to, never taken.
mark_others() { p="$(mark_product "$1")" && [ -n "$p" ] && [ "$p" != "$edition_title" ]; }
# The first of Mediagg/, Mediagg 2, Mediagg 3… in [1] that is ours or not there yet; [2] is the base name.
free_folder_in() {
    n=1
    while :; do
        name="$2"
        if [ "$n" -gt 1 ]; then name="$2 $n"; fi
        candidate="${1%/}/$name"
        if { ours "$candidate" && ! mark_others "$candidate"; } || [ ! -e "$candidate" ]; then
            printf '%s' "$candidate"
            return 0
        fi
        n=$((n + 1))
    done
}
# Mediagg's folder in the mount location [1]: Mediagg/ when it is ours or not there, else Mediagg 2, 3…
# A Mediagg/ of ours that the other edition, still installed here, uses (OTHER_MEDIA) is not shared: this
# server has a folder named after it (Mediagg Lite, Mediagg Server), the same layout and mark — and uses
# it again when it is there already. A marked folder whose server is gone is a reinstall's, and is used.
mediagg_folder_in() {
    own_name="Mediagg Server"
    if [ "$EDITION" = lite ]; then own_name="Mediagg Lite"; fi
    if ours "${1%/}/$own_name" && ! mark_others "${1%/}/$own_name"; then
        printf '%s' "${1%/}/$own_name"
        return 0
    fi
    first="$(free_folder_in "$1" Mediagg)"
    if [ -n "$other_media" ] && [ -e "$first" ] && [ "$first" -ef "$other_media" ]; then
        first="$(free_folder_in "$1" "$own_name")"
    fi
    printf '%s' "$first"
}
# A new install's folder (0.26): MediaggServer or MediaggServerLite in [1] (the mount location, or the home folder),
# when it is not there or is this product's own from before; else MediaggServer2, 3… — no spaces. Never the other
# product's (its mark names it), nor the folder the other edition uses.
new_media_in() {
    n=1
    while :; do
        candidate="${1%/}/$own_folder"
        if [ "$n" -gt 1 ]; then candidate="$candidate$n"; fi
        if [ ! -e "$candidate" ] && [ ! -L "$candidate" ]; then printf '%s' "$candidate" && return 0; fi
        if ours "$candidate" && ! mark_others "$candidate" && ! { [ -n "$other_media" ] && [ "$candidate" -ef "$other_media" ]; }; then
            printf '%s' "$candidate" && return 0
        fi
        n=$((n + 1))
    done
}
# Makes Mediagg's folder [1] with its layout and mark — the mark names the product; a new install's has every
# kind's folder — and on failure prints why (the system's own words).
make_mediagg_folder() {
    kinds="Films Series Music Downloading"
    if [ "$new_layout" = true ]; then kinds="Films Series Music Audiobooks Podcasts Downloading"; fi
    for kind in $kinds .mediagg; do
        out="$(mkdir -p "$1/$kind" 2>&1)" || { printf '%s' "${out##*: }"; return 1; }
    done
    if ! ours "$1"; then
        id="$(LC_ALL=C tr -dc 'a-f0-9' </dev/urandom | head -c 32)"
        out="$(printf '{\n  "serverId": "%s",\n  "createdAt": "%s",\n  "product": "%s"\n}\n' "$id" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$edition_title" 2>&1 >"$1/$MEDIAGG_MARK")" ||
            { printf '%s' "${out##*: }"; return 1; }
    fi
}
# What Mediagg's folder from before holds: films (videos in Films), series (folders in Series), songs.
count_in() { # folder kind
    case "$2" in
        films) find "$1/Films" -type f \( -iname '*.mkv' -o -iname '*.mp4' -o -iname '*.m4v' -o -iname '*.avi' -o -iname '*.mov' -o -iname '*.ts' -o -iname '*.webm' \) 2>/dev/null | wc -l | tr -d ' ' ;;
        series) find "$1/Series" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ' ;;
        songs) find "$1/Music" -type f \( -iname '*.mp3' -o -iname '*.flac' -o -iname '*.m4a' -o -iname '*.ogg' -o -iname '*.opus' -o -iname '*.wav' -o -iname '*.aac' \) 2>/dev/null | wc -l | tr -d ' ' ;;
    esac
}
plural() { if [ "$1" = 1 ]; then printf '1 %s' "$2"; else printf '%s %s' "$1" "$3"; fi; }

# The other edition's media folder, while its server is still on this computer — a state, or a container,
# or the record of its folder: a marked folder it uses is its own, and this server makes one of its own.
other_media=""
if [ "$EDITION" = full ]; then
    other_state="$LITE_HOME/manager/state.json"
    other_container="$LITE_NAME"
    other_key=media-lite
else
    other_state="$STACK_HOME/manager/state.json"
    other_container="$NAME"
    other_key=media-full
fi
if [ -f "$other_state" ] || [ -n "$($DOCKER inspect -f '{{.Id}}' "$other_container" 2>/dev/null || true)" ]; then
    if [ "$EDITION" = full ]; then
        other_media="$($DOCKER inspect -f '{{range .Mounts}}{{if eq .Destination "/data/media"}}{{.Source}}{{end}}{{end}}' "$other_container" 2>/dev/null || true)"
    else
        other_media="$(sed -n 's/.*"mediaFolder": "\(.*\)".*/\1/p' "$other_state" 2>/dev/null | head -1 || true)"
    fi
    if [ -z "$other_media" ]; then other_media="$(recorded "$other_key" | tail -1)"; fi
    if [ -z "$other_media" ] && [ "$EDITION" = full ]; then other_media="$LITE_HOME/media"; fi
fi
previous_media=""
old_media=""
mount_before=""
if [ "$EDITION" = full ]; then
    state="$STACK_HOME/manager/state.json"
    fallback_media="$STACK_HOME/media"
    if [ -f "$state" ]; then old_media="$(sed -n 's/.*"mediaFolder": "\(.*\)".*/\1/p' "$state" | head -1)"; fi
    set_up=false
    if [ -f "$state" ] || [ -n "$($DOCKER inspect -f '{{.Id}}' "$NAME" 2>/dev/null || true)" ]; then set_up=true; fi
    # Before: as recorded, else the manager's own (MOUNT_LOCATION), else — set up before it was asked — its media folder.
    mount_before="$(recorded mount-full | tail -1)"
    if [ -z "$mount_before" ]; then
        mount_before="$($DOCKER inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$NAME" 2>/dev/null | sed -n 's/^MOUNT_LOCATION=//p' | head -1 || true)"
    fi
    if [ -z "$mount_before" ]; then mount_before="$old_media"; fi
else
    state="$LITE_HOME/manager/state.json"
    fallback_media="$LITE_HOME/media"
    lite_probe
    if [ "$dry_run" = true ]; then
        if [ "$lite_claimed" = true ]; then
            say "Mediagg Server Lite is set up already (from $lite_decided): no setup token."
        else
            say "Mediagg Server Lite is not set up yet (from $lite_decided): a setup token."
        fi
    fi
    set_up="$lite_has_state"
    # The folder new files went in: the container's, else Lite's own.
    if [ "$lite_has_state" = true ] || [ -n "$($DOCKER inspect -f '{{.Id}}' "$LITE_NAME" 2>/dev/null || true)" ]; then
        old_media="$($DOCKER inspect -f '{{range .Mounts}}{{if eq .Destination "/data/media"}}{{.Source}}{{end}}{{end}}' "$LITE_NAME" 2>/dev/null || true)"
        if [ -z "$old_media" ]; then old_media="$LITE_HOME/media"; fi
    fi
    mount_before="$(recorded mount-lite | tail -1)"
    if [ -z "$mount_before" ]; then
        mount_before="$($DOCKER inspect -f '{{range .Mounts}}{{if eq .Destination "/data/library/place"}}{{.Source}}{{end}}{{end}}' "$LITE_NAME" 2>/dev/null || true)"
    fi
    # Set up here: a state, a container, or Lite's own folder for the manager. Not the record alone, which
    # --uninstall keeps the mount location in: a reinstall is a first install, and offers it as the default.
    if [ -n "$($DOCKER inspect -f '{{.Id}}' "$LITE_NAME" 2>/dev/null || true)" ] || [ -d "$LITE_HOME/manager" ]; then
        set_up=true
    fi
fi
media_given="$(absolute "${MEDIAGG_MEDIA:-}")"
mount="$(absolute "${MEDIAGG_MOUNT:-${MEDIAGG_LITE_READS:-}}")"
# Which names this install has, for good: a new install's (0.26), or, set up before, its own. Known by what is on
# record — the record's layout line, or the settings folder being 0.26's — never by what is in the folders.
new_layout=false
if [ "$set_up" = false ] || [ -n "$(recorded "layout-$EDITION")" ]; then new_layout=true; fi
if [ "$EDITION" = full ] && [ "$STACK_HOME" = "$STACK_HOME_NEW" ]; then new_layout=true; fi
if [ "$EDITION" = lite ] && [ "$LITE_HOME" = "$LITE_HOME_NEW" ]; then new_layout=true; fi
helper_names "$new_layout"
settings_home="$STACK_HOME"
settings_new="$STACK_HOME_NEW"
if [ "$EDITION" = lite ]; then settings_home="$LITE_HOME" settings_new="$LITE_HOME_NEW"; fi
# What kind of place [1] is when it is synced or shared — iCloud Drive, Dropbox, OneDrive, Google Drive, a network
# share, an external drive — by its real path and its file system; nothing for this computer's own disk.
synced_place() {
    p="$1"
    while [ ! -e "$p" ] && [ "$p" != / ] && [ -n "$p" ]; do p="$(dirname "$p")"; done
    p="$(canonical "$p")"
    h="$(canonical "$HOME")"
    case "$p/" in
        "$h/Library/Mobile Documents/"*) printf 'iCloud Drive' && return 0 ;;
        "$h/Library/CloudStorage/Dropbox"* | "$h/Dropbox/"* | "$h/Dropbox ("*) printf 'Dropbox' && return 0 ;;
        "$h/Library/CloudStorage/OneDrive"* | "$h/OneDrive/"* | "$h/OneDrive -"*) printf 'OneDrive' && return 0 ;;
        "$h/Library/CloudStorage/GoogleDrive"* | "$h/Google Drive/"*) printf 'Google Drive' && return 0 ;;
        "$h/Library/CloudStorage/"*) printf 'a cloud drive' && return 0 ;;
    esac
    if [ "$OS" = macos ]; then
        fs="$(mount 2>/dev/null | P="$p/" awk '{
            i = index($0, " on "); j = index($0, " ("); if (!i || !j) next
            mp = substr($0, i + 4, j - i - 4); t = substr($0, j + 2); sub(/[,)].*/, "", t)
            if ((mp == "/" || index(ENVIRON["P"], mp "/") == 1) && length(mp) >= best) { best = length(mp); type = t }
        } END { print type }')"
    else
        fs="$(stat -f -c %T "$p" 2>/dev/null || true)"
    fi
    case "$fs" in
        smbfs | afpfs | nfs* | webdav | cifs | smb* | fuse.sshfs | sshfs | davfs* | 9p | fuse.rclone) printf 'a network share' && return 0 ;;
    esac
    case "$p/" in
        /Volumes/* | /media/* | /mnt/* | /run/media/*) printf 'an external drive' ;;
    esac
}
# A new install's settings and passwords somewhere synced or shared: said before anything is put there, and in a
# terminal asked whether to go on (No stops, nothing changed). An install from before is never asked.
if [ "$set_up" = false ]; then
    settings_where="$(synced_place "$settings_home")"
    if [ -n "$settings_where" ]; then
        say "$edition_title's settings and passwords would be in $settings_home, on $settings_where: they could be copied to other computers or read by others there. Mediagg's own place for them is $settings_new."
        if [ "$dry_run" = false ] && (: </dev/tty) 2>/dev/null && ! ask "Put them there anyway?"; then
            fail "Nothing was installed. Run the install command again without MEDIAGG_$(if [ "$EDITION" = lite ]; then echo LITE; else echo STACK; fi)_HOME to use $settings_new."
        fi
    fi
fi
# A new install's settings folder: 700, with secrets.json (600) for its passwords and keys, which the manager then
# keeps there, apart from its settings. An install from before keeps its folder and its secrets as they are.
prepare_settings() {
    if [ "$set_up" = true ]; then
        mkdir -p "$settings_home" 2>/dev/null || fail "Cannot create $settings_home."
        return 0
    fi
    if [ "$dry_run" = true ]; then
        say "Would keep its settings in $settings_home (folder 700), and its passwords and keys apart in $settings_home/secrets.json (600)."
        return 0
    fi
    mkdir -p "$settings_home" 2>/dev/null || fail "Cannot create $settings_home. Set MEDIAGG_$(if [ "$EDITION" = lite ]; then echo LITE; else echo STACK; fi)_HOME to a folder you can write to."
    chmod 700 "$settings_home"
    if [ ! -e "$settings_home/secrets.json" ]; then (umask 077 && printf '{}\n' >"$settings_home/secrets.json"); fi
    chmod 600 "$settings_home/secrets.json"
}
if [ "$set_up" = true ]; then
    say "Found $edition_title on this computer: updating it, with its settings and folders as they are."
fi
if [ -n "$mount" ]; then
    # Given, on purpose: a first install's answer, or a change on a run again — chosen now, so never / or the
    # home folder.
    if why="$(mount_refused "$mount")"; then
        fail "MEDIAGG_MOUNT=$mount is $why, which Mediagg does not use as its mount location. Give a drive, or a folder such as MEDIAGG_MOUNT=$HOME/Movies."
    fi
elif [ "$set_up" = true ]; then
    # A run again: the one before, unasked and unchanged, whatever it is; none before, none now.
    mount="$mount_before"
    if [ -n "$mount" ]; then
        say "Mediagg Mount Location: $mount, as before."
    else
        say "Mediagg Mount Location: none, as before. To give it one, run the install command with MEDIAGG_MOUNT=/path/to/folder."
    fi
else
    # A first install asks. What no answer means (the default): the one before (a reinstall after --uninstall),
    # else a folder given for new files; else for Mediagg Server Lite none, and for Mediagg Server, as before,
    # ~/Movies on a Mac, where macOS keeps films. Never the whole computer or the home folder: with nothing else,
    # Mediagg Server asks again, or with no terminal fails, asking for MEDIAGG_MOUNT. Finder's picker opens on
    # ~/Movies (the suggestion) for either edition; Cancel means the default.
    mount_suggestion="$HOME"
    if [ "$OS" = macos ] && [ -d "$HOME/Movies" ]; then mount_suggestion="$HOME/Movies"; fi
    mount_default=""
    if [ "$EDITION" = full ]; then mount_default="$mount_suggestion"; fi
    if [ -n "$media_given" ]; then mount_default="$media_given"; fi
    if [ -n "$mount_before" ] && [ -d "$mount_before" ]; then mount_default="$mount_before"; fi
    if [ -n "$mount_default" ] && mount_refused "$mount_default" >/dev/null; then mount_default=""; fi
    if [ -n "$mount_default" ]; then mount_suggestion="$mount_default"; fi
    asking=false
    if (: </dev/tty) 2>/dev/null; then asking=true; fi
    while :; do
        mount="$(absolute "$(pick_mount "$mount_suggestion" "$mount_default")")"
        if [ -z "$mount" ]; then mount="$mount_default"; fi
        if [ -n "$mount" ] && why="$(mount_refused "$mount")"; then
            if [ "$asking" = false ]; then fail "$mount is $why, which Mediagg does not use as its mount location. Give one with MEDIAGG_MOUNT=/path/to/folder."; fi
            say "$(tilde "$mount") is $why, which Mediagg does not use as its mount location. Choose a drive, or a folder such as ~/Movies."
            continue
        fi
        if [ -z "$mount" ] && [ "$EDITION" = full ]; then
            if [ "$asking" = false ]; then fail "Mediagg Server needs a mount location, and there is no terminal to ask in. Give one with MEDIAGG_MOUNT=/path/to/folder."; fi
            say "Mediagg Server needs a mount location. Choose a drive, or a folder such as ~/Movies."
            continue
        fi
        break
    done
    printf '  → %s\n\n' "${mount:-none}"
fi
if [ -n "$mount" ] && [ ! -d "$mount" ]; then
    if [ -n "$media_given" ] && [ "$mount" = "$media_given" ]; then
        : # a new folder for new files, made below
    elif [ "$set_up" = true ] && [ "$mount" = "$mount_before" ] && [ -z "${MEDIAGG_MOUNT:-${MEDIAGG_LITE_READS:-}}" ]; then
        fail "$mount, the Mediagg Mount Location, is not there. If it is on a drive, plug the drive in, then run this again."
    else
        fail "$mount is not a folder. Choose a drive or folder that is there."
    fi
fi
case "$mount" in
    /Volumes/*) say "macOS may ask once whether Mediagg can use that drive." ;;
esac

# Mediagg's folder: given (MEDIAGG_MEDIA); the one in use, on the same mount location — set up before, it is not
# moved; else Mediagg/ in the mount location, made now. Lite moved to a new mount location keeps the old folder,
# read-only, as a folder to read (PREVIOUS_MEDIA). The full stack's is never changed by a run again.
found_before=""
if [ -n "$media_given" ]; then
    media="$media_given"
elif [ -n "$old_media" ] && { [ "$EDITION" = full ] || [ -z "$mount" ] || [ -z "$mount_before" ] || [ "$mount" = "$mount_before" ] || [ "${old_media%/*}" = "$mount" ]; }; then
    media="$old_media"
elif [ -z "$mount" ] && [ "$new_layout" = false ]; then
    media="$fallback_media"
else
    # In the mount location, or for a new install with none, the home folder: MediaggServer or MediaggServerLite
    # for a new install; Mediagg/ (or one named after the edition) for one from before, moved by MEDIAGG_MOUNT.
    where="${mount:-$HOME}"
    if [ "$new_layout" = true ]; then media="$(new_media_in "$where")"; else media="$(mediagg_folder_in "$where")"; fi
    if ours "$media"; then found_before="$media"; fi
    reason=""
    if [ "$dry_run" = true ]; then
        if ! ours "$media" && [ ! -w "$where" ]; then reason="Permission denied"; fi
    else
        reason="$(make_mediagg_folder "$media")" || reason="${reason:-Permission denied}"
    fi
    if [ -n "$reason" ] && [ "$where" != "$HOME" ] && [ "$new_layout" = true ]; then
        say "Mediagg cannot make its folder in $mount: $reason."
        media="$(new_media_in "$HOME")"
        found_before=""
        reason=""
        if [ "$dry_run" = false ]; then reason="$(make_mediagg_folder "$media")" || reason="${reason:-Permission denied}"; fi
        if [ -n "$reason" ]; then fail "Mediagg cannot make its folder in $HOME either: $reason."; fi
    elif [ -n "$reason" ] && [ "$new_layout" = true ]; then
        fail "Mediagg cannot make its folder in $where: $reason."
    elif [ -n "$reason" ]; then
        say "Mediagg cannot make its folder in $mount: $reason."
        media="$fallback_media"
        found_before=""
    fi
fi
# A new install given its folder (MEDIAGG_MEDIA, as Mediagg Server for macOS gives it): laid out and marked as
# Mediagg's when it is new or empty.
if [ -n "$media_given" ] && [ "$new_layout" = true ] && [ "$set_up" = false ] && [ "$dry_run" = false ] && ! has_files "$media_given" && ! mark_others "$media_given"; then
    make_mediagg_folder "$media_given" >/dev/null || true
fi
if [ "$EDITION" = full ] && [ -n "$old_media" ] && [ "$media" != "$old_media" ]; then
    fail "Mediagg Server is set up with $old_media, and changing that folder is not offered yet. Run this again without MEDIAGG_MEDIA."
fi
check_media_folder "$media" "$old_media"
if [ "$EDITION" = full ] && [ "$dry_run" = false ]; then
    mkdir -p "$media" 2>/dev/null || fail "Cannot create $media. Choose a folder you can write to — for a drive, its folder under /media or /mnt."
    [ -w "$media" ] || fail "Cannot write to $media. Choose a folder you can write to."
fi
if [ "$EDITION" = lite ] && [ -n "$old_media" ] && [ "$media" != "$old_media" ] && has_files "$old_media"; then previous_media="$old_media"; fi
if [ -n "$found_before" ] && [ "$found_before" != "$old_media" ]; then
    say "Found Mediagg's folder from before: $(plural "$(count_in "$found_before" films)" film films), $(plural "$(count_in "$found_before" series)" series series), $(plural "$(count_in "$found_before" songs)" song songs)."
fi
printf 'Mediagg saves new films, series and music in %s.\n\n' "$media"
case "$media" in
    "$mount"/*) ;;
    /Volumes/*) say "macOS may ask once whether Mediagg can use that drive." ;;
esac
if [ "$EDITION" = lite ]; then
    # Folders of films, series and music given by name, for scripts: mounted read-only at /data/library/<kind>,
    # as before the mount location was asked — each is offered on Media folders as it is.
    lite_films="$(absolute "${MEDIAGG_FILMS:-}")"
    lite_series="$(absolute "${MEDIAGG_SERIES:-}")"
    lite_music="$(absolute "${MEDIAGG_MUSIC:-}")"
    for folder in "$lite_films" "$lite_series" "$lite_music"; do
        if [ -n "$folder" ] && [ ! -d "$folder" ]; then fail "$folder is not a folder."; fi
        case "$folder" in
            /Volumes/*) say "macOS may ask once whether Mediagg can use that drive." ;;
        esac
    done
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
    # the login item starts that engine instead; set up by this script, its own login item does
    # (app.mediagg.engine, engine_login_item), and this one is not added.
    # Not when the server was stopped in the Mediagg Server app (until it is started there), nor when
    # "Start with this Mac" is off — the app's menu and the stack's Settings make or remove that file.
    agent="$HOME/Library/LaunchAgents/app.mediagg.arrstack.plist"
    mkdir -p "$HOME/Library/LaunchAgents"
    if [ "$RUNTIME" = mediagg ] && [ "$ENGINE_BY_APP" = false ]; then
        launchctl bootout "gui/$(id -u)" "$agent" 2>/dev/null || true
        rm -f "$agent"
    else
        add_login_item_macos
    fi
    awake_item_macos
}
add_login_item_macos() {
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
}
awake_item_macos() {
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
# What it runs on, for Settings › Engine: the manager, in a container, cannot see the VM or the Mac.
# What can change while it runs — CPUs, memory, disk in use — the manager reads itself (Docker's /info,
# the container's own view); these are what only this script knows.
runtime_facts() {
    engine_by=installer
    if [ "$ENGINE_BY_APP" = true ] || [ "$RUN_BY_APP" = true ]; then engine_by=app; fi
    engine_home_fact="" engine_cpus_fact="" engine_memory_fact="" engine_disk_fact="" engine_lima_fact="" engine_cli_fact="" engine_login_fact=""
    engine_socket_fact="$(docker_socket)"
    # The edition's own command, when it is there (each edition's own command): the dashboard shows it.
    command_fact="$(command_installed "$EDITION" || true)"
    engine_docker_fact="$($DOCKER version --format '{{.Server.Version}}' 2>/dev/null || true)"
    if [ "$RUNTIME" = mediagg ]; then
        engine_home_fact="$ENGINE_HOME"
        engine_cpus_fact="${ENGINE_CPUS:-}" engine_memory_fact="${ENGINE_MEMORY:-}" engine_disk_fact="${ENGINE_DISK:-}"
        engine_lima_fact="$("$LIMACTL" --version 2>/dev/null | awk '{ print $NF }' || true)"
        engine_cli_fact="$("$(dirname "$LIMACTL")/docker" version --format '{{.Client.Version}}' 2>/dev/null || true)"
        if [ "$ENGINE_BY_APP" = false ]; then
            # What engine_fetch put there — in a dry run, what it would.
            engine_lima_fact="$LIMA_VERSION" engine_cli_fact="$DOCKER_VERSION"
            engine_login_fact="$ENGINE_AGENT"
        else
            engine_login_fact="$HOME/Library/LaunchAgents/app.mediagg.arrstack.plist"
        fi
    elif [ "$OS" = macos ] && [ "$RUNTIME_NAME" = docker-desktop ]; then
        if [ "$EDITION" = lite ]; then engine_login_fact="$HOME/Library/LaunchAgents/$LITE_LOGIN_AGENT.plist"; else engine_login_fact="$HOME/Library/LaunchAgents/app.mediagg.arrstack.plist"; fi
    fi
}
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

# ---------------------------------------------------------------- installing, or updating
# The version an image or a container says it is: its org.opencontainers.image.version label, which CI sets
# (.github/workflows/build.yml); empty for an image built on this computer (`:dev`), which is then not named.
label_version() { # container|image NAME
    v="$($DOCKER "$1" inspect -f '{{index .Config.Labels "org.opencontainers.image.version"}}' "$2" 2>/dev/null || true)"
    case "$v" in "<no value>") v="" ;; esac
    printf '%s' "$v"
}
# A first install says "Installing Mediagg Server Lite…". A run again over a server set up here says
# "Updating Mediagg Server Lite 0.22.1…" and, once the image is pulled (install_result), what it did: updated it
# from one version to another, or found it up to date — and made its container again all the same, on its
# settings as they are, which is what a run again is for.
install_step() { # title container
    before_version=""
    before_image=""
    if [ "$set_up" = true ]; then
        before_version="$(label_version container "$2")"
        before_image="$($DOCKER container inspect -f '{{.Image}}' "$2" 2>/dev/null || true)"
        step "Updating ${1}${before_version:+ $before_version}…" "Updated ${1}"
    else
        step "Installing ${1}…" "Installed ${1}"
    fi
}
install_result() { # title
    after_version="$(label_version image "$IMAGE")"
    after_image="$($DOCKER image inspect -f '{{.Id}}' "$IMAGE" 2>/dev/null || true)"
    if [ "$set_up" = false ]; then
        result="Installed ${1}${after_version:+ $after_version}"
    elif [ -n "$before_image" ] && [ "$before_image" = "$after_image" ]; then
        result="${1}${after_version:+ $after_version} is up to date; restarted on its settings"
    elif [ -n "$before_version" ] && [ -n "$after_version" ] && [ "$before_version" != "$after_version" ]; then
        result="Updated ${1} ${before_version} → ${after_version}"
    elif [ -n "$after_version" ]; then
        result="Updated ${1} to ${after_version}"
    else
        result="Updated ${1}"
    fi
    step_ready="$result"
}
# The step's end: on a terminal its line says the result; anywhere else, "done" and then the result.
install_done() {
    step_done
    if [ "$fancy" = false ]; then say_line "$result."; fi
}

# The page is up: wait for it, then print its link — a one-time setup link while it is unclaimed — and open it.
started() {
    i=0
    if [ "$fancy" = true ]; then step "Starting ${title}…" "$title is running"; fi
    until curl -fs -o /dev/null "http://127.0.0.1:$port/login"; do
        i=$((i + 1))
        [ "$i" -gt 60 ] && fail "$not_started See: $DOCKER logs $container"
        sleep 1
    done
    if [ "$fancy" = true ]; then step_done; fi

    host=localhost
    if [ "$page_on_network" = true ]; then
        host="${addresses%%,*}"
        # A name reads better than a number, and survives the router handing out a new address.
        if [ -n "${local_name:-}" ]; then host="$local_name"; fi
        if [ -z "$host" ]; then host="$(hostname).local"; fi
    fi
    printf '\n'
    if [ "$fancy" = false ]; then say "$title is running."; fi
    if [ -n "$token" ]; then
        url="http://$host:$port/setup?token=$token"
        if [ "$headless" = true ]; then
            printf '%s\n' "On a computer or phone on the same network, open this link to finish setting it up:"
        else
            printf '%s\n' "Open this link to finish setting it up:"
        fi
    else
        url="http://$host:$port/"
        printf '%s\n' "Its dashboard:"
    fi
    if [ "$fancy" = true ]; then printf '\n  %s→%s %s\n\n' "$c_accent" "$c_off" "$url"; else printf '\n    %s\n\n' "$url"; fi
    if [ "$shortcut_added" = true ]; then printf '%s\n' "$title is now in your Applications folder."; fi
    if [ -n "$then_line" ]; then printf '%s\n' "$then_line"; fi
    if [ "$DOCKER" = "sudo docker" ]; then
        say "To use docker without sudo yourself, sign out and back in once. The stack does not need it."
    fi
    announce_network "$port" "${announce_fallback:-$computer}"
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
# A server's name at first: the computer's ([1]) with the product's ([2]) after it — "m3ugoat-pi (Mediagg
# Server)", "Laurent's MacBook Pro (Mediagg Server Lite)" — what /api/hello, the hand-off and Bonjour say
# (ServerName in the manager, the same rule). A DNS-SD instance name is at most 63 bytes, so a long computer
# name is shortened, by characters (with perl), to fit.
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
# The name a server here was given ([1], its container), kept exactly as it is, whatever it is. Set up here
# (set_up: its state or folder) with its container gone, what the installer before 0.26 gave it ([3]: the
# computer's alone, or with " Lite" after it). Only a new install has default_server_name ([2], the product).
# HOST_COMPUTER beside it gives the manager the computer's own name.
server_name() { # container, product, name before 0.26
    name_before="$($DOCKER inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2>/dev/null | sed -n 's/^HOST_NAME=//p' | head -1 || true)"
    if [ -n "$name_before" ]; then
        printf '%s' "$name_before"
    elif [ "$set_up" = true ]; then
        printf '%s' "$3"
    else
        default_server_name "$computer" "$2"
    fi
}
install_lite() {
    lite_name="$(server_name "$LITE_NAME" "Mediagg Server Lite" "$computer Lite")"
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
    # The Mediagg Mount Location, read-only — not when it is Mediagg's folder or inside it, which is mounted
    # already (writable, at /data/media). Mediagg's folder inside it is mounted writable at /data/media too.
    case "$mount/" in
        "/" | "//" | "$media"/*) mount_inside="" ;;
        *) mount_inside="$mount" ;;
    esac
    if [ -n "$mount_inside" ]; then set -- "$@" -v "$mount_inside:/data/library/place:ro"; fi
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
    if [ -n "$mount_inside" ]; then host_paths="$host_paths;/data/library/place=$mount_inside"; fi
    # The other edition's media folder, read-only (a new install beside it, 0.26 on): offered under Found in your
    # mount location, never written to. In the mount location it is seen there; elsewhere at /data/library/other.
    # A run again keeps what the container has.
    lite_other="$(printf '%s\n' "$mounts" | sed -n 's#^/data/library/other=##p')"
    other_env="$($DOCKER inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$LITE_NAME" 2>/dev/null | sed -n 's/^OTHER_MEDIA=//p' | head -1 || true)"
    if [ "$set_up" = false ] && [ -n "$other_media" ] && [ -d "$other_media" ] && [ "$other_media" != "$media" ]; then
        lite_other=""
        other_env="/data/library/other"
        if [ -n "$mount_inside" ]; then
            case "$other_media/" in "$mount_inside"/*) other_env="/data/library/place/${other_media#"$mount_inside"/}" ;; esac
        fi
        if [ "$other_env" = /data/library/other ]; then lite_other="$other_media"; fi
    fi
    if [ -n "$lite_other" ]; then
        set -- "$@" -v "$lite_other:/data/library/other:ro"
        host_paths="$host_paths;/data/library/other=$lite_other"
    fi
    set -- "$@" \
        -e HOST_OS="$OS" \
        -e HOST_USER="$(id -un)" \
        -e HOST_PATHS="$host_paths" \
        -e TZ="${zone:-Etc/UTC}" \
        -e SETUP_TOKEN="$token" \
        -e HOST_ADDRESSES="$addresses" \
        -e HOST_NAME="$lite_name" \
        -e HOST_COMPUTER="$computer" \
        -e HOST_LOCAL_NAME="${local_name:-}" \
        -e MANAGER_PORT="$port" \
        ${new_previous:+-e PREVIOUS_MEDIA="$new_previous"} \
        ${other_env:+-e OTHER_MEDIA="$other_env"}
    runtime_facts
    set -- "$@" -e MEDIAGG_RUNTIME="$RUNTIME_NAME" -e ENGINE_SET_UP_BY="$engine_by" -e ENGINE_HOME="$engine_home_fact" \
        -e ENGINE_CPUS="$engine_cpus_fact" -e ENGINE_MEMORY_GB="$engine_memory_fact" -e ENGINE_DISK_GB="$engine_disk_fact" \
        -e ENGINE_LIMA_VERSION="$engine_lima_fact" -e ENGINE_DOCKER_CLI_VERSION="$engine_cli_fact" \
        -e ENGINE_DOCKER_VERSION="$engine_docker_fact" -e ENGINE_LOGIN_ITEM="$engine_login_fact" -e ENGINE_DOCKER_SOCKET="$engine_socket_fact" \
        -e MEDIAGG_COMMAND="$command_fact" "$IMAGE"
    if [ "$dry_run" = true ]; then
        show "docker run" "$@"
        prepare_settings
        if [ "$OS" = macos ]; then shortcut_macos "Mediagg Server Lite" "$port"; fi
        lite_update_helper
        announce_dry "$port"
        command_offer
        return 0
    fi

    mkdir -p "$media" 2>/dev/null || fail "Cannot create $media. Choose a folder you can write to."
    prepare_settings
    install_step "Mediagg Server Lite" "$LITE_NAME"
    if [ -z "${MEDIAGG_NO_PULL:-}" ]; then
        $DOCKER pull --quiet "$IMAGE" >/dev/null || fail "Mediagg Server Lite could not be downloaded. Check this computer is online, then run this again."
    fi
    install_result "Mediagg Server Lite"
    # The folder the page and the update helper share (lite_update_helper): made by the user, before the container.
    mkdir -p "$LITE_HOME/update" 2>/dev/null || true
    $DOCKER rm -f "$LITE_NAME" >/dev/null 2>&1 || true
    $DOCKER run "$@" >/dev/null || fail "Mediagg Server Lite did not start. See: $DOCKER logs $LITE_NAME"
    install_done
    # The version now, for the update helper's status.
    printf '%s\n' "$after_version" >"$LITE_HOME/update/version" 2>/dev/null || true
    if [ "$OS" = macos ]; then
        lite_login_item_macos
        shortcut_macos "Mediagg Server Lite" "$port"
    fi
    # For --uninstall: Lite's folder and media folder, and the folders of yours it reads, never deleted.
    record home "$LITE_HOME"
    # A new install's settings folder and names, on record (an install from before is found as it always was).
    if [ "$new_layout" = true ]; then record_only home-lite "$LITE_HOME" && record_only layout-lite 0.26; fi
    record media "$media"
    record_only media-lite "$media"
    printf '%s\n' "$lite_films" "$lite_series" "$lite_music" | grep . | while IFS= read -r folder; do record existing "$folder"; done
    if [ -n "$mount" ]; then record_only mount-lite "$mount"; fi
    printf '%s\n' "$lite_previous" | sed -n 's#^[^=]*=##p' | while IFS= read -r folder; do record existing "$folder"; done
    lite_update_helper
    # Updated by hand after a failed update from the page: the failure is no longer the news.
    if [ -z "${MEDIAGG_LITE_UPDATE_RUN:-}" ] && grep -q '^state=failed' "$LITE_HOME/update/status" 2>/dev/null; then rm -f "$LITE_HOME/update/status"; fi

    page_on_network="$headless"
    title="Mediagg Server Lite"
    container="$LITE_NAME"
    announce_fallback="$lite_name"
    not_started="Mediagg Server Lite did not start."
    then_line=""
    started
    command_offer
}
# Docker Desktop opened at sign-in, so the container is back after a restart (it is unless-stopped) — as the
# full stack's login item does. Not for another Docker (DOCKER_HOST) or Mediagg's engine, which start themselves.
lite_login_item_macos() {
    if [ -n "${DOCKER_HOST:-}" ] || [ "$RUNTIME" = mediagg ]; then return 0; fi
    agent="$HOME/Library/LaunchAgents/$LITE_LOGIN_AGENT.plist"
    mkdir -p "$HOME/Library/LaunchAgents"
    cat >"$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LITE_LOGIN_AGENT</string>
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
    record launchagent "$LITE_LOGIN_AGENT"
}
# ---------------------------------------------------------------- Lite's Update button
# Lite has no Docker socket (no root on the computer), so it cannot replace its own container as the full
# edition does. A helper on the computer does it for the page, as the user, no sudo:
#   macOS: the LaunchAgent app.mediagg.server-lite.update (before 0.26: app.mediagg.lite.update), started when the
#          request file appears (WatchPaths), and
#          every minute besides, in case a change made through the engine's shared folder is not seen;
#   Linux: a crontab line, every minute, marked "# mediagg-server-lite-update" (before 0.26: "# mediagg-lite-update") —
#          cron is on every Raspberry Pi OS and
#          needs no sign-in, unlike a systemd user unit on a headless computer (lingering needs sudo).
# Both run ~/.mediagg/server-lite-update.sh (before 0.26: lite-update.sh), which does nothing until the page writes $LITE_HOME/update/request
# (/data/update/request in the container — a folder the user makes, as on Linux the container is root's).
# Then it removes the request, downloads the installer (MEDIAGG_INSTALLER_URL as installed, else
# mediagg.app's) and runs it for Lite with no terminal, its output in update/log and how it went in
# update/status — state=running, then done with version=, or failed with reason=. One at a time (update/lock).
# update/helper tells the page the helper is there; without it the page shows the install command. All of
# it is recorded in ~/.mediagg/installed and removed by --uninstall; a run again writes it again.
# (INSTALLER_URL: with each edition's command, above.)
# What this run was given that the helper's runs need too: the image and the folders, the Docker it used.
lite_update_env() {
    for var in MEDIAGG_IMAGE MEDIAGG_NO_PULL MEDIAGG_LITE_HOME MEDIAGG_LITE_NAME MEDIAGG_ENGINE_HOME MEDIAGG_ENGINE DOCKER_HOST; do
        eval "value=\${$var:-}"
        if [ -n "$value" ]; then printf 'export %s=%s\n' "$var" "$(quoted "$value")"; fi
    done
}
lite_update_script() {
    cat <<HEAD
#!/bin/sh
# Mediagg Server Lite's update from its page, set up by install.sh (see "Lite's Update button" there).
# Started by the LaunchAgent $LITE_UPDATE_AGENT on a Mac, by a crontab line every minute on Linux.
dir=$(quoted "$LITE_HOME/update")
url=$(quoted "$INSTALLER_URL")
export PATH=/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin
export MEDIAGG_NO_OPEN=1 MEDIAGG_INSTALLER_URL="\$url" MEDIAGG_LITE_UPDATE_RUN=1
$(lite_update_env)
HEAD
    cat <<'BODY'
[ -f "$dir/request" ] || exit 0
# One at a time: a lock, taken over from a run whose process is gone.
if ! mkdir "$dir/lock" 2>/dev/null; then
    pid="$(cat "$dir/lock/pid" 2>/dev/null || true)"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then exit 0; fi
    rm -rf "$dir/lock"
    mkdir "$dir/lock" 2>/dev/null || exit 0
fi
echo $$ >"$dir/lock/pid"
trap 'rm -rf "$dir/lock" "$dir/install.sh"' EXIT
rm -f "$dir/request"
status() { printf '%s\n' "$@" "at=$(date +%s)" >"$dir/status.new" && mv -f "$dir/status.new" "$dir/status"; }
status state=running
esc="$(printf '\033')"
if ! curl -fsSL "$url" -o "$dir/install.sh" >"$dir/log" 2>&1; then
    status state=failed "reason=The installer could not be downloaded from $url."
    exit 0
fi
rm -f "$dir/version"
if sh "$dir/install.sh" --lite >>"$dir/log" 2>&1 </dev/null; then
    status state=done "version=$(cat "$dir/version" 2>/dev/null || true)"
else
    status state=failed "reason=$(sed "s/$esc\[[0-9;?]*[A-Za-z]//g" "$dir/log" | grep . | tail -1)"
fi
BODY
}
lite_update_helper() {
    marker="$LITE_HOME/update/helper"
    if [ "$OS" = macos ]; then
        how="the LaunchAgent $LITE_UPDATE_AGENT ($HOME/Library/LaunchAgents/$LITE_UPDATE_AGENT.plist)"
    else
        how="a crontab line every minute ($LITE_UPDATE_CRON)"
    fi
    if [ "$dry_run" = true ]; then
        say "Would set up Mediagg Server Lite's update from its page: $LITE_UPDATE_SCRIPT, run by $how when the page asks in $LITE_HOME/update."
        return 0
    fi
    if [ "$OS" = linux ] && ! command -v crontab >/dev/null 2>&1; then
        rm -f "$marker"
        say "There is no crontab on this computer, so Mediagg Server Lite's page shows the install command to update it, not an Update button."
        return 0
    fi
    mkdir -p "$(dirname "$LITE_UPDATE_SCRIPT")" "$LITE_HOME/update"
    # Written whole and moved in: a helper running this installer is reading the one before.
    lite_update_script >"$LITE_UPDATE_SCRIPT.new" && chmod +x "$LITE_UPDATE_SCRIPT.new" && mv -f "$LITE_UPDATE_SCRIPT.new" "$LITE_UPDATE_SCRIPT"
    record lite-update-script "$LITE_UPDATE_SCRIPT"
    if [ "$OS" = macos ]; then
        agent="$HOME/Library/LaunchAgents/$LITE_UPDATE_AGENT.plist"
        mkdir -p "$HOME/Library/LaunchAgents"
        background_app "$HOME/.mediagg" "$LITE_UPDATE_APP" "$LITE_UPDATE_AGENT" /bin/sh "$LITE_UPDATE_SCRIPT"
        cat >"$agent.new" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LITE_UPDATE_AGENT</string>
    <key>ProgramArguments</key>
    <array>
        <string>$(xml_escape "$(background_app_program "$HOME/.mediagg" "$LITE_UPDATE_APP")")</string>
    </array>
$(background_app_plist_keys "$LITE_UPDATE_AGENT")
    <key>WatchPaths</key>
    <array>
        <string>$(xml_escape "$LITE_HOME/update/request")</string>
    </array>
    <key>StartInterval</key>
    <integer>60</integer>
    <key>AbandonProcessGroup</key>
    <true/>
</dict>
</plist>
PLIST
        # Loaded again only when it changed, and never from the helper's own run: unloading the agent would end it.
        if ! cmp -s "$agent.new" "$agent" || ! launchctl print "gui/$(id -u)/$LITE_UPDATE_AGENT" >/dev/null 2>&1; then
            mv -f "$agent.new" "$agent"
            if [ -z "${MEDIAGG_LITE_UPDATE_RUN:-}" ]; then
                launchctl bootout "gui/$(id -u)" "$agent" 2>/dev/null || true
                launchctl bootstrap "gui/$(id -u)" "$agent" 2>/dev/null || true
            fi
        else
            rm -f "$agent.new"
        fi
        record launchagent "$LITE_UPDATE_AGENT"
        printf 'launchagent %s\n' "$LITE_UPDATE_AGENT" >"$marker"
    else
        line="* * * * * $(quoted "$LITE_UPDATE_SCRIPT") $LITE_UPDATE_CRON"
        current="$(crontab -l 2>/dev/null || true)"
        if [ "$(printf '%s\n' "$current" | grep -F "$LITE_UPDATE_CRON" || true)" != "$line" ]; then
            { printf '%s\n' "$current" | grep -vF "$LITE_UPDATE_CRON" | grep . || true; printf '%s\n' "$line"; } | crontab - ||
                { rm -f "$marker"; say "The crontab line for Mediagg Server Lite's update could not be added: its page shows the install command instead."; return 0; }
        fi
        record crontab "${LITE_UPDATE_CRON#\# }"
        printf 'crontab\n' >"$marker"
    fi
}
if [ "$EDITION" = lite ]; then
    install_lite
    exit 0
fi

# ---------------------------------------------------------------- the manager
if [ "$dry_run" = false ]; then
    install_step "Mediagg Server" "$NAME"
    prepare_settings
    mkdir -p "$STACK_HOME/manager"
    $DOCKER network inspect "$NETWORK" >/dev/null 2>&1 || $DOCKER network create "$NETWORK" >/dev/null
    if [ -z "${MEDIAGG_NO_PULL:-}" ]; then
        $DOCKER pull --quiet "$IMAGE" >/dev/null || fail "Mediagg Server could not be downloaded. Check this computer is online, then run this again."
    fi
    install_result "Mediagg Server"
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
if [ "$OS" = macos ] && [ "$RUNTIME" = mediagg ]; then
    busy_ports="$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 && $1 != "limactl" { n = split($9, a, ":"); print a[n] }' | sort -un | paste -sd, - || true)"
fi

port="$(manager_port "$NAME")" || exit 1

# Sharing through tailcat (PROTOCOL.md): tailcat runs on the computer's own network, where it can ask
# the router for a port and use IPv6, rather than behind Docker's NAT (and on a Mac the VM's) — with
# Mediagg's own engine, Mediagg Server for macOS runs it; on Linux, the manager runs it in containers of
# its own on the host's network. Either way it reaches the manager's share port where Docker publishes
# it: on this computer's loopback only. Docker Desktop on a Mac, and Mediagg's engine set up by this
# script (no app to run it on the Mac), keep tailcat in the manager's container.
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
full_name="$(server_name "$NAME" "Mediagg Server" "$computer")"
announce_fallback="$full_name"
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
    -e MOUNT_LOCATION="$mount" \
    -e SETUP_TOKEN="$token" \
    -e HOST_ADDRESSES="$addresses" \
    -e HOST_NAME="$full_name" \
    -e HOST_COMPUTER="$computer" \
    -e HOST_LOCAL_NAME="${local_name:-}" \
    -e MANAGER_PORT="$port" \
    -e PAGE_ON_NETWORK="$page_on_network" \
    -e HOST_BUSY_PORTS="$busy_ports"
# The Mediagg Mount Location, read-only, and Mediagg's folder, writable, each at its own path — what the manager
# lists on Media folders and writes its restore file into. Neither again when the stack's folder holds it.
case "$mount/" in
    "/" | "//" | "$STACK_HOME"/* | "$media"/*) ;;
    *) set -- "$@" -v "$mount:$mount:ro" ;;
esac
case "$media/" in
    "$STACK_HOME"/*) ;;
    *) set -- "$@" -v "$media:$media" ;;
esac
if [ -n "$share_mode" ]; then set -- "$@" -p "127.0.0.1:$share:7980" -e "$share_mode=true" -e "SHARE_PORT=$share"; fi
# The other edition's media folder, read-only (a new install beside it, 0.26 on), at its own path: offered under
# Found in your mount location, never written to. A run again keeps what the container has.
full_other="$($DOCKER inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$NAME" 2>/dev/null | sed -n 's/^OTHER_MEDIA=//p' | head -1 || true)"
if [ "$set_up" = false ] && [ -n "$other_media" ] && [ -d "$other_media" ] && [ "$other_media" != "$media" ]; then full_other="$other_media"; fi
if [ -n "$full_other" ]; then
    set -- "$@" -e OTHER_MEDIA="$full_other"
    inside_mount=false
    if [ -n "$mount" ]; then case "$full_other/" in "$mount"/*) inside_mount=true ;; esac; fi
    if [ "$inside_mount" = false ]; then set -- "$@" -v "$full_other:$full_other:ro"; fi
fi
runtime_facts
set -- "$@" -e MEDIAGG_RUNTIME="$RUNTIME_NAME" -e ENGINE_SET_UP_BY="$engine_by" -e ENGINE_HOME="$engine_home_fact" \
    -e ENGINE_CPUS="$engine_cpus_fact" -e ENGINE_MEMORY_GB="$engine_memory_fact" -e ENGINE_DISK_GB="$engine_disk_fact" \
    -e ENGINE_LIMA_VERSION="$engine_lima_fact" -e ENGINE_DOCKER_CLI_VERSION="$engine_cli_fact" \
    -e ENGINE_DOCKER_VERSION="$engine_docker_fact" -e ENGINE_LOGIN_ITEM="$engine_login_fact" -e ENGINE_DOCKER_SOCKET="$engine_socket_fact" \
        -e MEDIAGG_COMMAND="$command_fact" "$IMAGE"
if [ "$dry_run" = true ]; then
    show "docker run" "$@"
    prepare_settings
    if [ "$OS" = macos ]; then shortcut_macos "Mediagg Server" "$port"; fi
    announce_dry "$port"
    command_offer
    exit 0
fi
$DOCKER rm -f "$NAME" >/dev/null 2>&1 || true
$DOCKER run "$@" >/dev/null || fail "Mediagg Server did not start. See: $DOCKER logs $NAME"
install_done
if [ "$OS" = macos ]; then shortcut_macos "Mediagg Server" "$port"; fi
# For --uninstall: the stack's folder, its media folder, and Mediagg's engine when it runs on it.
record home "$STACK_HOME"
if [ "$new_layout" = true ]; then record_only home-full "$STACK_HOME" && record_only layout-full 0.26; fi
record media "$media"
record_only media-full "$media"
if [ -n "$mount" ]; then record_only mount-full "$mount"; fi

title="Mediagg Server"
container="$NAME"
not_started="The manager did not start."
then_line=""
started
command_offer
