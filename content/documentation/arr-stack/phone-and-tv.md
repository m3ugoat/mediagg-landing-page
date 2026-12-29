---
title: Your devices
summary: Pair a phone, a TV or a browser with one code. Mediagg then adds everything on the server.
order: 30
---

A device joins the server with a six-digit code. There are no addresses, keys or passwords to type.

> **On iPhone and iPad**, the app on the App Store cannot pair yet. Until it can, open the server's address in a browser there.

> **Servers from version 0.1.3**, and Lite for Android from 0.1.6, need Mediagg 1.0.23 or later on a phone or TV, and Mediagg for Mac 0.4.8 or later. If the app does
> not find the server, update the app.

## Get a code

On the server, press `Pair a device`, or open `Devices`. `Add a device` shows a QR code and a six-digit code. `For:` says who the
device is for: you, someone under [People](/documentation/arr-stack/people), or a guest. A code works once, and the page says when
it expires. `New code` gives another.

## On a phone

Either:

- **Scan it.** Point the camera at the QR code and open the link in Mediagg.
- **Type it.** In Mediagg, open `Media servers` in the Library, press `Add a server` and choose `Mediagg Server`. Mediagg looks for the
  server on your network and fills in the `Computer address`. Type the `Code` and press `Add everything`.

## On a TV

In Mediagg, open `Add` and choose `Mediagg Server`. It finds the server by itself. Type the code with the remote and confirm.

## In a browser

Open the server's address on any device on the same network. Press `Join with a code` and type the code, or `Sign in` with the
username and password.

## What you get

- **Mediagg Server Lite** joins `Media servers` as one server, with its films, series and music.
- **Mediagg Server** adds each media server it installed, signed in, and Seerr, Sonarr, Radarr and Lidarr.

## Other apps

With Mediagg Server, the apps made for Jellyfin, Emby, Plex, Navidrome and Audiobookshelf work too. `Other apps`, in its settings, has the
address of each. Sign in with your username and password for the server; Plex uses your plex.tv account.

## Paired devices

`Paired devices`, under `Devices`, lists each one, who it is for and when it was paired. Under each:

- `This is…` gives it to someone else.
- `Rename` changes its name.
- `Remove` ends its sign-ins at once. It needs a new code to join again.
