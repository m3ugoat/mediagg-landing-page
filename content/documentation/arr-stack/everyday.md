---
title: Using it day to day
summary: Requests, downloads, services, storage and updates.
order: 40
---

## Asking for a film or series

Search in Mediagg and request it. A request that needs approval waits on the server's `Requests` page, for `Approve` or `Decline`.

In Mediagg Server Lite, `Requests` also has `Make a Request`: search for a film or series, or pick one from `Discover Films`,
`Discover Series` or `Coming to Digital and Disc`. It lists each approved request until something is found for it:

- **`Choose a file`** uses a file you already have, on any storage the server can read. The file stays where it is and is only read:
  it is never moved, renamed or deleted. `Unlink` takes it out of your library again.
- **`Automatic Search`** finds and downloads the best match. **`Interactive Search`** lists what was found, for you to choose.
  Both need a search site: see [Setting it up](/documentation/arr-stack/set-up).
- **`Delete Request`** removes it, and stops its download if there is one.

Mediagg Server always needs a search site.

## Downloads

`Downloads` lists what is coming in. Each one moves into your library by itself when it is done.

- `Find another release` (`Cancel and find another release` in Mediagg Server Lite) deletes what has come so far and looks for a different one.
- `Remove` (`Remove download`) deletes it.
- Mediagg Server Lite also has pause and resume, for one download or all of them.

`Download settings` has:

- **`Download automatically`**. On, requests and new episodes of series you follow download by themselves. Off, each waits for you
  to choose its download.
- **The largest size** that is downloaded automatically, for films and for series.

## Services in Mediagg Server

`Services` lists every service. `Install` adds one, and `Remove` takes one away and keeps its settings. `Open` opens its own page,
already signed in. `Films and series`, `Music` and `Audiobooks` each have a switch for the whole kind.

`Connections` shows how the services are joined. `Test` tries each connection, and `Repair` makes them again. `Memory` shows what each
service uses.

## Storage

`Storage` shows the media folder and its free space. Where there is another drive to choose, `Change` puts the media folder on it, and asks whether to
move what is there. Folders you added are listed below it.

## Updates

The server looks for a newer version once a day. When one is out, its front page says so, with `Update`, and `Dismiss` until the
next one. On Android the app says so too, and sends one notification. `Updates`, in the server's settings, has `Check Now`.

To update, run the install command again: see [Commands](/documentation/arr-stack/install#commands). On Android, press `Update`, and
install the new version over the old one.

## Changing the password

Open `Owner account`. It asks for the current password, then the new one. `Sign out all` signs out every browser.

## Keeping it on

A computer that is asleep serves nothing. Set it not to sleep in its own settings. After a restart the server starts again by itself: on a
Mac, once you sign in.

## Away from home

The server is reachable on your home network only.
