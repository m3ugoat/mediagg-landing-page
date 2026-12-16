---
title: Mediagg Server and Mediagg Server Lite
sidebar: Mediagg Server = arr-stack/install#mediagg-server; Mediagg Server Lite = arr-stack/install#mediagg-server-lite
summary: A home media server on your Mac or Linux computer, set up for you, and handed to Mediagg with one code.
icon: computer
order: 45
---

**Mediagg Server** turns a Mac or a Linux computer — a Raspberry Pi, a mini PC, a NAS — into a home media server. One command installs it, a few questions
in your browser set it up, and one code hands the whole thing to Mediagg on your devices. It comes in two editions:

- **Mediagg Server Lite**, the one the installer recommends: one container that finds, downloads and
  plays films, series and music in Mediagg, with nothing else to install.
- **Mediagg Server**, the full edition: it installs a handful of programs — the ones you choose — sets
  each one up and connects them to each other, the part that usually means a dozen web pages and keys
  copied from one to another:

| Service | What it does |
|---|---|
| `Jellyfin`, `Emby` or `Plex` | Plays your films and series, on every screen |
| `Navidrome` | Plays your music |
| `Audiobookshelf` | Plays your audiobooks and podcasts |
| `Sonarr` | Finds and fetches series |
| `Radarr` | Finds and fetches films |
| `Lidarr` | Finds and fetches music |
| `Prowlarr` | Keeps the list of sites Sonarr and Radarr search |
| `FlareSolverr` | Gets Prowlarr past sites that check for a browser |
| `qBittorrent` | Downloads |
| `Seerr` | Lets your family ask for films and series |
| `Bazarr` | Fetches subtitles |

Only what you choose is installed: at least one place to watch or listen, and whatever finds and
fetches more if you want it. Everyone in the house can have [a login of their own](/documentation/arr-stack/people). Each runs in its own container in **Docker**, so none of
it is mixed into your system, and all of it can be removed again in one go.

## What you need

Mediagg Server Lite is lightweight: under 500 MB of memory/RAM.

| | Mediagg Server Lite | Mediagg Server |
|---|---|---|
| Mac | Apple silicon or Intel, macOS 13 or later, 8 GB of memory, 2 GB of space | Apple silicon or Intel, macOS 13 or later, 16 GB of memory, 6 GB of space |
| Raspberry Pi | Pi 4 or 5 with 2 GB or more, 64-bit Raspberry Pi OS, 2 GB of space | Pi 4 or 5 with 4 GB or more, 64-bit Raspberry Pi OS, 6 GB of space |
| Linux computer | 64-bit, 2 GB of memory, 2 GB of space | 64-bit, 4 GB of memory, 6 GB of space |
| Also | Space for your films, series and music, and your devices on the same home network | the same |

On a Mac the installer sets up Mediagg's engine, a small Linux VM made with Apple's own virtualisation, so nothing
else is needed; Docker Desktop works too, if you prefer it. On Linux, Debian, Ubuntu, Raspberry Pi OS (64-bit),
Fedora and the like, on Intel/AMD or ARM, the installer adds Docker if it is not there.

Everything Mediagg Server installs is free to use, and all of it but Plex and Emby is open source, as are Docker on Linux and Mediagg's
engine. Docker Desktop, if you choose it on a Mac, is free for personal use, education and small businesses.

> **Windows is on the way.** For now Mediagg Server installs on macOS and Linux.
