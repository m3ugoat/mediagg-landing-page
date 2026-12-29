---
title: Setting it up
summary: Sign in, choose the services, and connect what searches for downloads.
order: 20
---

Open the address the installer printed, and sign in with the username and password you chose. `Manage` opens the server's pages.

## Mediagg Server Lite

There is nothing to choose: it is ready to play what is in its media folder.

- **To add media you already have**, see [Media you already have](/documentation/arr-stack/films-you-already-have).
- **To find and download more**, open `Search sites` and connect your own Prowlarr, Jackett or another Torznab feed, with its address and
  key. `Find Prowlarr or Jackett` looks for them on your network. Nothing is looked for or downloaded until one is connected. The
  Android version, 0.1.5, has search sites to turn on instead.

## Mediagg Server

`Set up` lists the services, each with what it does and how much it downloads. These are ticked to begin with: Jellyfin, Sonarr,
Radarr, Prowlarr, qBittorrent and Seerr. Tick the ones you want and press `Install`. Each is installed, set up with your username and password,
and connected to the others.

| Service | What it does |
|---|---|
| `Jellyfin`, `Emby`, `Plex` | Plays films and series |
| `Navidrome` | Plays music |
| `Audiobookshelf` | Plays audiobooks and podcasts |
| `Sonarr` | Finds and fetches series |
| `Radarr` | Finds and fetches films |
| `Lidarr` | Finds and fetches music |
| `Prowlarr` | Search sites for Sonarr, Radarr and Lidarr |
| `FlareSolverr` | Search sites that check for a browser |
| `qBittorrent` | Downloads torrents |
| `Seerr` | Requests for films and series |
| `Bazarr` | Subtitles |
| `Cleanuparr` | Clears stalled and failed downloads |
| `Hearr` | Requests for music |

You can add and remove services at any time: see [Using it day to day](/documentation/arr-stack/everyday#services-in-mediagg-server).

### Search sites

Nothing can be found to download until there is a search site. Open `Search sites`, type a name under `Add a search site`, and
choose it. Prowlarr passes it on to Sonarr, Radarr and Lidarr.

### Plex

Plex needs a plex.tv account. Once it is installed, press `Sign in` beside it under `Services`. A code appears: enter it at
[plex.tv/link](https://plex.tv/link).

## Mediagg in the browser

Either server can also serve Mediagg itself, for a computer or a device without the app. Add it under `Mediagg in the browser`: with
Mediagg Server Lite it is on the `Settings` page. `Open in browser` is then on the server's front page.

Next: [Your devices](/documentation/arr-stack/phone-and-tv).
