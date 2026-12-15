<p align="center">
  <img src="media/logo.png" alt="QuickInvite logo: a minimap with a small tab on its edge showing two people and a green plus" width="200">
</p>

# QuickInvite

A small social button on the edge of the minimap for World of Warcraft:
Forever: a tiny square tab attached to the minimap, or a classic round
minimap button if you prefer. Hover it to see who's online, with your guild
first and friends below, and click a name to invite that player to your
group.

## Install

### WowUp (recommended, gets updates automatically)

1. Open WowUp and choose your **WoW Forever** installation at the top.
2. Go to **Get Addons** and click **Install from URL**.
3. Paste `https://github.com/LBRapid/QuickInvite` and click **Import**,
   then **Install**.
4. Start the game, or type `/reload` if it's already running.

New releases show up in WowUp's **My Addons** list like any other update.

### By hand

Download `QuickInvite-vX.Y.Z.zip` from the
[latest release](https://github.com/LBRapid/QuickInvite/releases/latest) and
unzip it into your WoW Forever addons folder:

- **macOS:** `/Applications/World of Warcraft/_forever_/Interface/AddOns`
- **Windows:** `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns`

Check you have `AddOns/QuickInvite/QuickInvite.toc`, then start the game or
`/reload`. If the AddOns list says *out of date*, tick **Load out of date
AddOns**.

## Usage

The button starts as a tiny square tab attached to the minimap's left edge,
at the bottom. The number on it shows how many guild members and friends
are online.

Prefer a regular minimap button? `/qi style button` switches to a round
button on the minimap's rim, and `/qi style tab` switches back.

| Do this | To |
| --- | --- |
| Hover the button | See who's online |
| Click the button | Keep the list open (click again, or press Esc, to close it) |
| Right-click the button | Open the Social window |
| Drag the tab | Slide it along any edge of the minimap |
| Drag the round button | Move it around the minimap's rim |
| Click a name | Invite that player to your group |
| Right-click a name | Whisper them |
| Mouse wheel over the list | Scroll when there are more than 24 rows |

Hover a name for their level, class, zone, guild rank and note.

### What's listed

- **Guild**: online guild members, not counting you or anyone on the
  mobile app, since those can't be invited.
- **Friends**: your character friends and your Battle.net friends who are
  playing WoW Forever in your region. Battle.net friends on retail, Classic
  or other games are left out, because you can't group with them.
- Anyone who's both a guildie and a friend is shown once, under Guild.
- Players already in your group are dimmed.

### Slash commands

- `/qi`: open or close the list
- `/qi style tab` / `/qi style button`: square tab on the minimap's edge,
  or a round minimap button (`/qi style` on its own switches between them)
- `/qi reset`: move the button back to the bottom-left of the minimap
- `/qi hide` / `/qi show`: hide or show the button (`/qi` still opens the
  list)

The list can also be opened from the addon compartment (the addons button
by the minimap).

## Development

Tests run the addon against a small fake WoW API:

```bash
luajit tests/run_tests.lua
```

The logo lives in `media/`: `logo.svg` is the source, and `logo.png`
(1024×1024) and `logo-400.png` (400×400) are rendered from it for the
CurseForge project page. After editing the SVG, re-render them with:

```bash
rsvg-convert -w 1024 -h 1024 media/logo.svg -o media/logo.png
```

```bash
rsvg-convert -w 400 -h 400 media/logo.svg -o media/logo-400.png
```

These aren't part of the addon; the release zip only contains the `.toc`
and `.lua`.

To release, add a `## vX.Y.Z` section to `CHANGELOG.md` and push a matching
tag. The GitHub workflow builds the zip and publishes the release.
