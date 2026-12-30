---
title: Problems and removing it
summary: A device that cannot find the server, a service that does not work, a drive that is away, and removing it all.
order: 50
---

## My device cannot find the server

- Is the computer on, and awake?
- Are both on the same network? A guest Wi-Fi is often kept apart from the rest.
- Type the address yourself. `Devices` shows it as `Server address`, and so does `--status`: see
  [Commands](/documentation/arr-stack/install#commands).
- Has the computer's address changed? Run the install command again: the server reads the address when it runs. Reserving the computer's
  address in your router stops it changing.

## My code is not accepted

A code works once and expires. Press `New code` under `Devices` and use that one.

If Mediagg says the server is newer than this version of Mediagg, update the app and try again.

## A service in Mediagg Server does not work

Open `Services`. A service that failed says why: press `Try again`. If two services do not work together, open `Connections` and
press `Repair`. Nothing that works is undone.

## Nothing is found to download

Open `Search sites`. At least one must be connected, or on, and answering.

## A drive is not there

`Storage` says `Not connected` beside a folder whose drive is away. Connect the drive again, under the same name.

## Is it safe on my home network?

The server is reached from your home network, not from the internet, and asks every device to join or sign in. Its pages are plain HTTP, so a
password typed in a browser crosses your network unencrypted. Use it on a network you trust.

Mediagg Server controls Docker on the computer it runs on, to install its services.

## Removing it

For Mediagg Server Lite:

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --uninstall
```

For Mediagg Server:

```
curl -fsSL https://mediagg.app/server.sh | sh -s -- --uninstall
```

Your media stays. On Android, uninstall the app: media in `MediaggServerLite` stays, but if you never chose a folder, your media is deleted with the app.

## Still stuck?

[Report a problem](https://github.com/m3ugoat/mediagg-releases/issues).
