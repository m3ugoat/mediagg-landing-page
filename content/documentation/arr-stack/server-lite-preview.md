---
title: The new Mediagg Server Lite (preview)
summary: An early version of the next Mediagg Server Lite, for a Mac, a Linux computer or an Android phone.
order: 12
---

> **This is a preview, 0.1.** It is separate from the Mediagg Server Lite that
> [Installing it](/documentation/arr-stack/install) describes: the two run side by side, and nothing is moved from
> one to the other.

It finds, downloads and plays films, series and music. Every search site is off until you turn it on. Use it only for
what you have the right to download, keep and share.

## On a Mac or Linux

Open a terminal and paste:

```
curl -fsSL https://mediagg.app/server-lite.sh | sh
```

Run it as yourself, not with `sudo`. It asks for a folder or drive for your media, and for a username and password. It then
prints the server's address: open it in a browser on the same network and sign in.

- **On a Mac** it sets up Mediagg's engine, a small Linux VM, or uses the one that is there. To use Docker Desktop, add `--docker`:
  `curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --docker`.
- **On Linux** it installs Docker if it is missing. The computer must be 64-bit.

Your media is kept in `MediaggServerLite`, in the folder or drive you chose or in your home folder. The server's settings are in
`.mediagg/mediagg-server-lite` in your home folder.

### Updating, stopping and removing

Run the same command again to update. It asks nothing and keeps everything.

To see how it is:

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --status
```

To stop it, until you start it again:

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --stop
```

To start it:

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --start
```

To remove it:

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --uninstall
```

Removing it deletes its settings, accounts and paired devices. Your media stays.

## On Android

For Android 11 and later. It is not on Google Play.

1. On the phone, download [Mediagg Server Lite 0.1.4](https://github.com/m3ugoat/mediagg-releases/releases/download/server-lite-android-v0.1.4/mediagg-server-lite-0.1.4.apk) (104 MB) and open it.
2. Android asks whether your browser may install apps. Allow it, go back, and press `Install`.
3. Open Mediagg Server Lite, choose a username and password, and press `Set up`.
4. Press `Allow all files` and turn it on, then go back. Without it your media is in the app's own folder, which uninstalling removes.
5. Turn the server on with the switch at the top. Its address is shown under its name.

There are no automatic updates: download the new version from
[its releases](https://github.com/m3ugoat/mediagg-releases/releases) and install it over the old one. Everything is kept. The
file's SHA-256 is beside each download.

## Your devices

To watch and listen in a browser, open the server's address on any device on the same network.

The Mediagg app on Google Play works with it. Press `Pair a device` on the server, then scan or type the code in Mediagg. The
iPhone and iPad app on the App Store cannot pair yet: use a browser there until it can.

## Open source

The source of the open source programs in each version is with [its release](https://github.com/m3ugoat/mediagg-releases/releases).
