---
title: Installing it
summary: One command on a Mac or Linux, or an app on an Android phone; and how to update, stop and remove it.
order: 10
---

On a Mac or Linux, open a terminal and paste one command. Run it as yourself, not with `sudo`: it asks for your password if it
needs it.

## Mediagg Server Lite

### On a Mac or Linux

```
curl -fsSL https://mediagg.app/server-lite.sh | sh
```

### On Android

For Android 11 and later. It is not on Google Play.

1. On the phone, download [Mediagg Server Lite 0.1.10](https://github.com/m3ugoat/mediagg-releases/releases/download/server-lite-android-v0.1.10/mediagg-server-lite-0.1.10.apk) (109 MB) and open it.
2. Android asks whether your browser may install apps. Allow it, go back, and press `Install`.
3. Open Mediagg Server Lite, choose a username and password, and press `Set up`.
4. Choose where your media goes and press `Continue`. If Android asks for access to all files, turn it on and go back. With `Not Now`,
   uninstalling the app also deletes your media.
5. Press `Turn on`. The server's address is shown.

On a Xiaomi, Redmi or POCO phone, the app says `Autostart is off`: press `Allow` and turn it on, or the server stays off after an update or a
restart.

Updates are not installed by themselves. The app says when a newer version is out, and `Update` fetches it: install it over the old one.
Everything is kept, and a server that was on starts again. The file's SHA-256 is beside each download on
[its releases](https://github.com/m3ugoat/mediagg-releases/releases).

## Mediagg Server

On a Mac or Linux:

```
curl -fsSL https://mediagg.app/server.sh | sh
```

The services are downloaded from their own makers, about 1 GB for the ones chosen at first.

## What the command does

1. **It asks for a media location**: a drive or folder the server can use, such as the one your media is in. Its own folder is
   made inside. Press Enter for none, and that folder is made in your home folder. Your whole home folder, or the whole computer,
   cannot be chosen.
2. **It asks for a username and a password** of 8 characters or more. They sign you in to the server, and are the only ones you need.
3. **It sets up Docker**, which the server runs in:
   - **On a Mac**, Mediagg's engine, a small Linux VM, or the one that is there. For Mediagg Server the engine is given 4 GB of
     memory; one that has less is raised to that and restarted. To use Docker Desktop, add `--docker`:
     `curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --docker`.
   - **On Linux**, Docker is installed if it is missing. The computer must be 64-bit. For Mediagg Server, Docker that is there already
     must be version 26 or later.
4. **It prints the server's address.** Open it in a browser on the same network and sign in.

Next: [Setting it up](/documentation/arr-stack/set-up).

## Where everything goes

| | Mediagg Server Lite | Mediagg Server |
|---|---|---|
| Your media | `MediaggServerLite` | `MediaggServer` |
| The server's settings | `.mediagg/mediagg-server-lite` in your home folder | `.mediagg/mediagg-server-full` in your home folder |
| The services' settings | | the Docker volume `mediagg-server-full-services` |

The media folder is in the location you chose, or in your home folder. Both servers can run on one computer; each has its own.

## Commands

The installer is also how you look after the server. Each command acts on its own server only.

**Update it.** Run the install command again. It asks nothing and keeps everything. For Mediagg Server, this updates the
services too.

**See how it is**: whether it is running, its address, its version and where its media is.

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --status
```

```
curl -fsSL https://mediagg.app/server.sh | sh -s -- --status
```

**Stop it**, until you start it again:

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --stop
```

```
curl -fsSL https://mediagg.app/server.sh | sh -s -- --stop
```

**Start it:**

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --start
```

```
curl -fsSL https://mediagg.app/server.sh | sh -s -- --start
```

**Remove it:**

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --uninstall
```

```
curl -fsSL https://mediagg.app/server.sh | sh -s -- --uninstall
```

Removing a server deletes its settings, accounts and paired devices, and for Mediagg Server the services it installed. Your
media stays.

**Other options**, after `sh -s --` in the install command:

| Option | What it does |
|---|---|
| `--location PATH` | The media location, without being asked |
| `--port N` | The port to serve on. Without it, 7979 or the next one free |
| `--dry-run` | Says what it would do, and changes nothing |

## Open source

The source of the open source programs in each version is with [its release](https://github.com/m3ugoat/mediagg-releases/releases).
