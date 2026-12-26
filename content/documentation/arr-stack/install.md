---
title: Installing it
summary: One command in a terminal, a folder for your films, and a link to open.
order: 10
---

It is called **Mediagg Server**, on the computer and in the Mediagg app alike. The
same command installs it on a Mac and on Linux. Open a terminal — on a Mac, **Terminal**, in
Applications → Utilities — and paste:

```
curl -fsSL https://mediagg.app/install.sh | sh
```

That is the whole install. Run it as yourself, not with `sudo`: it asks for your password when it
needs it.

## Mediagg Server Lite

The command above installs **Mediagg Server Lite**: one container that finds, downloads and plays
films, series and music in Mediagg, with nothing else to install. In a terminal the installer asks
which edition, and Enter takes Mediagg Server Lite.

A [preview of the next version](/documentation/arr-stack/server-lite-preview) is also there to try, on Android phones too.

## Mediagg Server

**Mediagg Server** is the full edition: it installs Jellyfin, Emby or Plex, Navidrome, Audiobookshelf
and the services that find and fetch more, and connects them. To install it:

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --full
```

A [preview of the next version](/documentation/arr-stack/server-preview) is also there to try.

## On a Mac

1. **You choose Mediagg Server Lite or Mediagg Server.** On a computer with neither, the installer asks
   which and recommends Mediagg Server Lite: Enter installs it, and so does a run without a terminal.
   A computer that already has one is not asked: the command updates the one it has.
   [Commands](#commands) lists the commands for each edition.
2. **Mediagg's engine is set up**: a small Linux VM on your Mac, made with Apple's own
   virtualisation, that runs the server. Docker Desktop is not needed. The first time takes about a
   minute; after that it starts by itself when you sign in. It uses only the memory and disk it needs.
3. **You choose the drive or folder the server may use** — the one your media is in, or a new one for
   it. The ordinary macOS folder picker opens. The server will only ever see this folder and its own —
   not your Desktop, Documents, Dropbox or anything else. Your whole home folder, or the whole Mac,
   cannot be chosen. For Mediagg Server Lite a folder is optional: `Cancel` means none.
4. **Terminal prints a link** — `Open this link to finish setting it up` — and opens it in your
   browser. The server is also added to your Applications folder, so Spotlight finds it next time.

If your folder is on an external drive, macOS asks once whether Mediagg may use it. That is the folder
you just chose — say yes.

**Prefer Docker Desktop?** Add `--docker`: `curl -fsSL https://mediagg.app/install.sh | sh -s -- --docker`.
A server already running in Docker Desktop stays there when you run the command again.

**How it is, any time:** `--status` shows whether each server is running, its address, and what it
uses; [Commands](#commands) has it and the rest. Its Settings page, under **Engine**, explains the
engine in full.

## On Linux

1. **You choose the drive or folder the server may use** — the one your media is in, or a new one for
   it. On a desktop a folder picker opens; otherwise the terminal asks, **Tab completes the path** as
   at any prompt, and Enter takes the default shown in brackets — `[none]` for Mediagg Server Lite.
   Your whole home folder, or `/`, cannot be chosen. For an external drive, give its folder under
   `/media` or `/mnt` — and keep it mounted there.
2. **Docker is installed, if it is not already**, with Docker's own install script, and set to start
   with the computer — so the server is back after a restart even with nobody signed in.
3. **Mediagg Server is downloaded and started**, and a link is printed.

**Setting up a computer with no screen** — a Raspberry Pi or a server you reach over SSH — works the
same way. The link printed is to open on any computer or phone on the same network. It uses the
computer's name on your network where it has one, such as `http://raspberrypi.local:7979/setup?token=…`,
with its number address on the next line, `(or http://192.168.1.20:7979/…)`, for a phone or network
that does not know the name. Because you set it up from another computer, its services are on your
network from the start, so every service the dashboard links to opens from where you are.

Your Linux computer needs to be 64-bit. On a Raspberry Pi that is the 64-bit Raspberry Pi OS.

## Where everything goes

Each edition keeps:

- **Your films, series and music** in a folder named after the server, in the drive or folder you
  picked — `MediaggServer` or `MediaggServerLite` — or in your home folder if you picked none. Inside it:
  `Films`, `Series`, `Music`, `Audiobooks`, `Podcasts` and `Downloading`. The installer says where:
  `Mediagg saves new films, series and music in …`
- **Its settings, and apart from them its passwords and keys**, in a hidden folder in your home folder:
  `.mediagg/server` for Mediagg Server, `.mediagg/server-lite` for Mediagg Server Lite. Only your account
  can open it; the passwords are in `secrets.json` there. `Settings` shows the whole path.

With both on one computer, each downloads only into its own folder, and the one installed second shows
the first one's films, series and music under `Found in your mount location`, so nothing is downloaded
twice.

## The setup link

The link holds a one-time code, so only the person who ran the command can set the server up. If it
has expired, run the install command again for a new one; nothing you have is lost.

Next: [Setting it up](/documentation/arr-stack/set-up).

## Running it again

The same command updates the server when a new version is out, and repairs an install that went wrong.
It asks nothing: it keeps the edition, your folder, your password and everything you have set up. It
says what it did — `Updated Mediagg Server Lite 0.25.0 → 0.26.0`, or that the version you have is up
to date — and prints `Its dashboard:` with the dashboard's address.

## Commands

Each edition has its own commands, and each acts on that edition only. `stop` keeps the server stopped
after a restart, until `start`. Every command is also under the server's **Settings › Commands**, each
with **Copy**.

At the end of a first install in a terminal, the installer asks
`Add the mediagg-server-lite command, for status, start, stop, update and uninstall? [y/N]`
(for Mediagg Server, `mediagg-server`), then asks for the Mac's password. On Linux the command is added
without asking. `--add-command` adds it later.

### Mediagg Server Lite

**Install or update**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --lite
```

**Status**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --status --lite
```

**Stop**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --stop --lite
```

**Start**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --start --lite
```

**Uninstall**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall --lite
```

**Add the mediagg-server-lite command**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --add-command --lite
```

With the `mediagg-server-lite` command added, the same in short:

**Status**

```
mediagg-server-lite status
```

**Start**

```
mediagg-server-lite start
```

**Stop**

```
mediagg-server-lite stop
```

**Update**

```
mediagg-server-lite update
```

**Uninstall**

```
mediagg-server-lite uninstall
```

### Mediagg Server

**Install or update**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --full
```

**Status**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --status --full
```

**Stop**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --stop --full
```

**Start**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --start --full
```

**Uninstall**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall --full
```

**Add the mediagg-server command**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --add-command --full
```

With the `mediagg-server` command added, the same in short:

**Status**

```
mediagg-server status
```

**Start**

```
mediagg-server start
```

**Stop**

```
mediagg-server stop
```

**Update**

```
mediagg-server update
```

**Uninstall**

```
mediagg-server uninstall
```

### Both editions

**Status of both**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --status
```

**Stop both**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --stop --all
```

**Start both**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --start --all
```

**Uninstall both**

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall --all
```

### Without --lite or --full

The commands without `--lite` or `--full` act on the edition on the computer:

| On the computer | Install or update | Stop, start, uninstall |
| ---- | ---- | ---- |
| Neither edition | Asks which to install. Enter installs Mediagg Server Lite. | Uninstall removes anything left over |
| Mediagg Server Lite | Updates Mediagg Server Lite | Mediagg Server Lite |
| Mediagg Server | Updates Mediagg Server | Mediagg Server |
| Both | Updates Mediagg Server Lite | Asks which |

### Options

| Option | What it does |
| ---- | ---- |
| `--yes` | With `--uninstall`: asks nothing. Your films, series and music are kept. |
| `--delete-media` | With `--uninstall`: also deletes the films, series and music Mediagg made. Folders you added are never deleted. |
| `--dry-run` | Shows what would be done and changes nothing. |
| `--docker` | On a Mac: runs on Docker Desktop instead of Mediagg's engine. |
| `--engine-cpus N` | On a Mac: the processors Mediagg's engine may use. |
| `--engine-memory GB` | On a Mac: the memory Mediagg's engine may use. |

Options go after `sh -s --`, in any order. For example:

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall --lite --yes
```
