---
title: The new Mediagg Server (preview)
summary: An early version of the next Mediagg Server, for a Mac or a Linux computer.
order: 13
---

> **This is a preview, 0.1.** It is separate from the Mediagg Server that
> [Installing it](/documentation/arr-stack/install) describes: the two run side by side, and nothing is moved from
> one to the other.

It installs the services you choose, connects them, and gives you one address and one login for all of them: Jellyfin, Emby or
Plex, Navidrome, Audiobookshelf, and those that find and download more. For films, series and music in a single
program, there is [Mediagg Server Lite](/documentation/arr-stack/server-lite-preview). Use it only for what you have the right to
download, keep and share.

## Installing it

Open a terminal and paste:

```
curl -fsSL https://mediagg.app/server.sh | sh
```

Run it as yourself, not with `sudo`. It asks for a folder or drive for your media, and for a username and password. It then
prints the server's address: open it in a browser on the same network, sign in, choose the services and press `Install`.

- **On a Mac** it sets up Mediagg's engine, a small Linux VM, or uses the one that is there. The engine is given 4 GB of
  memory; one that has less is raised to that and restarted. To use Docker Desktop, add `--docker`:
  `curl -fsSL https://mediagg.app/server.sh | sh -s -- --docker`.
- **On Linux** it installs Docker if it is missing. The computer must be 64-bit. Docker that is there already must be version 26
  or later.

The services are downloaded from their own makers, about 1 GB for the ones chosen at first. Your media is kept in
`MediaggServer`, in the folder or drive you chose or in your home folder. The server's settings are in
`.mediagg/mediagg-server-full` in your home folder, and the services' in the Docker volume `mediagg-server-full-services`.

## Updating, stopping and removing

Run the same command again to update the server and its services. It asks nothing and keeps everything.

To see how it is:

```
curl -fsSL https://mediagg.app/server.sh | sh -s -- --status
```

To stop it, until you start it again:

```
curl -fsSL https://mediagg.app/server.sh | sh -s -- --stop
```

To start it:

```
curl -fsSL https://mediagg.app/server.sh | sh -s -- --start
```

To remove it:

```
curl -fsSL https://mediagg.app/server.sh | sh -s -- --uninstall
```

Removing it deletes the services it installed, their settings, accounts and paired devices. Your media stays.

## Your devices

To watch and listen in a browser, open the server's address on any device on the same network.

The Mediagg app on Google Play works with it. Press `Pair a device` on the server, then scan or type the code in Mediagg. The
iPhone and iPad app on the App Store cannot pair yet: use a browser there until it can.

## Open source

The source of the open source programs in each version is with [its release](https://github.com/m3ugoat/mediagg-releases/releases).
