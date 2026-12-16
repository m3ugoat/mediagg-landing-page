---
title: Problems and removing it
summary: A step that failed, a missing drive, a phone that cannot reach it, and taking it all away.
order: 50
---

## A step failed, or a connection shows ✗

Open `Settings` and press `Repair everything`, beside `Connections`. It starts anything that is not
running, sets each service up again and remakes every connection — without resetting anything that
already works. If the same step fails again, `Details`, in the progress card, says why. Fix what it
says and repair again; nothing that worked is undone.

## `Your media folder is not there`

The folder for your films and series cannot be reached — usually because it is on an external drive
that is not plugged in, or was renamed. The services that use it stop until it is back. Plug the drive
in, with the same name, then press `Repair everything`. The dashboard keeps working either way.

## My phone cannot reach the server

- Is the computer awake? See `Keep this computer awake` in
  [Using it day to day](/documentation/arr-stack/everyday).
- Are the phone and the computer on the same network?
- Did you press `Open to my home network`, under `Devices`?
- Did the computer's address change? A paired device finds it again the next time Mediagg starts.

## Why does it say my drive cannot link files?

A finished download is normally linked into your library: one file in two places, using its space
once. Drives formatted as exFAT, and network drives, cannot do that, so each download is copied and
takes its space twice. Everything still works; a drive formatted as APFS on a Mac, or ext4 on Linux,
avoids it.

## Is opening it to my home network safe?

It opens the services to your home network, not the internet, and every service asks for your
password. Two limits to know: the pages are plain HTTP, so a password typed on your phone crosses your
Wi-Fi unencrypted, and anyone on your network can see the sign-in pages. On a home network you trust,
that is reasonable. `Limit to this computer`, under `Devices`, closes it again — and devices
stop reaching your server.

Your devices never need the dashboard — the code does it.

## Removing it

**One service:** under `Settings`, in `All services`, its `•••` →
`Uninstall, keep settings` or `Uninstall and delete settings`. A switch in your library does the same
for what it turned on.

**A whole edition:** each edition removes only itself, with everything it added. For Mediagg Server Lite:

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall --lite
```

For Mediagg Server:

```
curl -fsSL https://mediagg.app/install.sh | sh -s -- --uninstall --full
```

With the edition's command added, `mediagg-server-lite uninstall` or `mediagg-server uninstall` does the
same. `Settings` › `Commands` shows the command to copy. With both editions on the computer,
`--uninstall` alone asks which; `--uninstall --all` removes both.
[Commands](/documentation/arr-stack/install#commands) lists every command.

It asks once whether to delete your films, series and music too; No keeps them. Folders you added
are never deleted. On a Mac, Mediagg's engine goes only with the last edition. On Linux, removing Docker is offered
only when Mediagg installed it and nothing else uses it. On a Mac, remove Docker Desktop from Applications if you
used it and nothing else does.
