---
title: Media you already have
summary: Films, series and music in folders of your own, played from where they are.
order: 35
---

The server can read folders you already have. **It never changes them**: nothing in them is moved, renamed, written or deleted.

## Adding a folder

The folder must be in the media location you gave when installing. On Android it can be anywhere on the phone, an SD card or a
USB drive, once `Allow all files` is on.

1. Open `Storage` and press `Add folder`. In Mediagg Server Lite, `Add read-only folder` on the `Library` page does the same.
2. Open the drive, then the folder.
3. With Mediagg Server, choose what is in it: `Films`, `Series`, `Music`, `Audiobooks` or `Podcasts`. Only the kinds an installed service plays are
   listed.
4. Press `Add this folder`.

`Remove` takes a folder out of the library. Its files stay where they are.

If you gave no media location, or another one, run the install command again with `--location` and the folder that holds your
media:

```
curl -fsSL https://mediagg.app/server-lite.sh | sh -s -- --location /path/to/folder
```

## Names that are recognised

A folder for each film or series, with the year, is the surest:

```
Films/
  Inception (2010)/Inception (2010).mkv
Series/
  Breaking Bad/Season 01/Breaking Bad - S01E01 - Pilot.mkv
```

## Files that are not recognised

Mediagg Server Lite looks up each file by its name. One it does not recognise is kept, and can still be played: in Mediagg it is
on the `Unsorted` shelf of the server's page.

To identify files on the server, open `Library` and press `not recognised ›`. Tick the files of one film or one series and press
`Identify…`, or press `Identify all in this folder…`. Choose the title from those found on TMDB with `Identify as this`.

A file of a series is identified by the episode its name (`S05E01`) or `Season` folder says. Nothing on disk is renamed or moved.

In Mediagg, `Identify…` is in the menu of a file on the `Unsorted` shelf, for whoever manages the server.
