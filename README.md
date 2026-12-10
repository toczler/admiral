# Admiral

A naval strategy game made with Godot 4, set between 1900 and 1940. Choose one of six navies, design your own
ships, build up steelworks, shipyard and naval school, research bigger hulls and guns, appoint admirals and fight
real-time sea battles in 2D: line ahead and line abreast, crossing the T, torpedo attacks, smoke screens, night
actions with searchlights and star shells, minefields, coastal batteries, convoys and landing operations.
The campaign map decides who rules the sea.

**Download** for Windows and Linux: [latest release](https://github.com/toczler/admiral/releases/latest).
The game runs fully offline and needs no account; there is no browser version.

German and English: the **DE/EN** button at the bottom of the left command rail switches the language (the first start
follows the system language). The **%** button next to it changes the interface size (85–130 %); every page fits the
window, and in small windows the rail shrinks to icons. Values are shown as icons with numbers; hover over an icon or
a **?** for the explanation.
Source code comments are in English; the identifiers are German.

![Battle: convoy escort](docs/battle.png)

| | |
|---|---|
| ![Harbour](docs/harbour.png) | ![Design office](docs/design.png) |
| ![Sea chart](docs/sea-chart.png) | ![Fleet](docs/fleet.png) |

## What you do

| Page | What it is for |
|---|---|
| Harbour | Overview: situation, reports, current events, saved game |
| Facilities | Steelworks, shipyard, docks, naval school, research establishment |
| Admirals | Admirals lead the squadron from the largest ship and gain rank and experience |
| Sea chart | Campaign: sea areas, influence, enemy squadrons and counter-offensives |
| Design | Design ships with sliders: hull, speed, main and secondary guns, torpedoes, armour |
| Shipyard / Fleet | Lay down keels, repair, refit, put ships in reserve |
| Research | Unlock larger hull types and calibres, better fire control, armour steel, optics … |
| Battle | Pick a mission and your ships, then fight it out (1× to 20× speed, pause any time) |

The economy keeps running while the game is closed; one game year lasts two real days.

### Battle controls

| Input | Action |
|---|---|
| Left click / Shift+click / Shift+drag | Select ships / add to selection / selection box |
| Right click on water / on an enemy | Course / target |
| Mouse wheel, drag | Zoom, move the map |
| Shift+1–9, 1–9 | Store / select groups (press twice to centre the camera) |
| Double click or F | Camera follows the ship (Esc stops) |
| T, L, G | Torpedo attack, searchlight, star shell |

The sidebar has the rest: speed, turns, auto-steering, zigzag, formations, ammunition, fire discipline, damage control.

## Saved game

The game is saved with *Save* on the harbour page, automatically every 5 minutes (when something changed), after every
battle and when you quit (Windows: `%APPDATA%\Godot\app_userdata\Admiral\`, Linux: `~/.local/share/godot/app_userdata/Admiral/`).
A running battle is saved every minute so it can be resumed. The save game and the
replays are stored in Godot's binary format, ZSTD-compressed (`spielstand.dat`, `ablage/*.dat`). JSON saves of version 0.2.0
and older are converted on the first start; the old file is kept as `spielstand.json.alt`. To move a game to another
computer, copy that folder.

## Build and run

- Open `godot/project.godot` in Godot 4.7 and run it.
- `export_windows.ps1` / `export_linux.ps1` build `export/windows/Admiral.exe` and `export/linux/admiral.x86_64`
  (set `$env:GODOT` to the Godot executable if `godot` is not on your PATH; the export templates must be installed).
- Test options after `--`: `--testhilfe` (test buttons on the harbour page), `--testordner=<name>` (separate save
  game), `--tab=<page>`, `--dev=resources,fleet`, `--gefecht[=start|ende]`, `--wiederholung=<seconds>` (open the replay),
  `--dialog=umbau|bericht|akte|nation`, `--fenster=<W>x<H>`, `--zoom=<factor>`, `--screenshot=<file.png>`.

## Tests

The Godot version is a port of an earlier browser version of the game (JavaScript, not published). The original
game logic is kept in `referenz/` and serves as the reference: the Godot code must compute exactly the same.

```
node werkzeuge/sprachen_export.mjs      # language files referenz/lang-*.js -> godot/daten/*.json
node werkzeuge/welt_golden.mjs          # reference runs of the game world (about 40 MB, not in the repo)
godot --headless --path godot --script res://skripte/welt_test.gd
node werkzeuge/gefecht_golden.mjs       # 12 auto battles with referenz/battle.js
godot --headless --path godot --script res://skripte/gefecht_test.gd
```

The world test replays 6 × 107 calls (all nations) with the same clock and randomness and compares the result and
the complete game state after every step (current result: 642 steps, 0 differences). The battle test computes 12
battles (normal, fleet, night, coast, landing, convoy, exercise, fog …) and compares the position and structure of
every ship every 10 game seconds (all 12 identical).

## Layout

| Folder | Content |
|---|---|
| `godot/skripte/` | Game world `welt.gd`/`welt_daten.gd`, battle `gefecht.gd`, interface, sound, saving, tests |
| `godot/bilder/` | Pictures of harbour, facilities, admirals and events |
| `godot/daten/` | Language files `lang-de.json`, `lang-en.json` |
| `referenz/` | Game logic of the browser version (reference for the tests) |
| `werkzeuge/` | Node scripts: language export, reference runs |

## Notes

- All ships, admirals and their biographies are invented; nations, ship types and events follow the period.
- The pictures (harbour, facilities, admirals, events) were made with an AI image generator for this game.
- All sounds are synthesized at start, there are no sound files.

## Licence

MIT, see [LICENSE](LICENSE). This includes the pictures in `godot/bilder/`.
