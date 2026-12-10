# Changelog

## 0.2.2 – 2026-12-10

- Balance: Britain's weakness now matters. Magazine explosions are five times as likely (was 1.5×) and already
  possible from 20.3 cm shells (was 28 cm). In test battles the old value never made a difference, while Britain
  builds ships 15 % faster.

## 0.2.1 – 2026-12-10

- Saving in Godot's binary format, ZSTD-compressed: saving a replay is about 7× faster (no more freeze at the end
  of a battle), files are about 3× smaller. Saves of older versions are converted on the first start
  (the old file is kept as `spielstand.json.alt`).
- Saving: *Save* button, autosave every 5 minutes, after every battle and when you quit (no longer after every
  action); a running battle is saved every minute instead of every 10 seconds.
- Removed the JSON export/import buttons (left over from the browser version).
- Long tooltips wrap instead of running off the window (e.g. the admiralty staff help).
- Texts: "on this computer" instead of "in this browser"; an untranslated error message.

## 0.2.0 – 2026-12-10

New interface: every page and window fits the screen, also at 130 % size or in small windows.

- Command rail on the left with resources and pages; in narrow windows it shrinks to icons.
- Fleet, shipyard, design office and battle preparation as list + detail, sized to the window height;
  lists scroll inside their cards.
- Many values shown as icons with numbers (own icon set, drawn from shapes); longer explanations moved into
  tooltips and behind a **?**.
- Harbour as a dashboard; facilities, admirals and research as tiles; design office values as an icon grid.
- Battle: one-line header with button groups, compact sidebar; names in a tight line ahead no longer overlap.
- Windows (briefing, battle result, report, refit, nation choice) grow with their content; the nation choice
  button now reads "Command this navy".
- Replay: shells in flight, hits and splashes and torpedo tracks are shown (recorded from new battles on);
  replay bar like the battle header with drawn play/pause icons.
- Battle sidebar no longer rebuilds on every hit: the worst frame drops from about 50–65 ms to 25–35 ms.
- Fix: script error right after a battle started from the briefing.

## 0.1.1 – 2026-12-09

- Battle: ships that are small on screen are drawn with fewer details (no shadow, seams, barrel outlines),
  about 20 % more frames per second in large battles.

## 0.1.0 – 2026-12-09

First public version (Godot 4.7, Windows and Linux, offline).

- Complete game: economy, design office, shipyard, research, admirals, campaign map, real-time battles, replays.
- New flat look with dark outlines; ships redrawn (top view in battle, side view in the design office).
- The interface scales with the window; extra size setting 85–130 % in the header.
- Battle runs much faster with large fleets (about 2.5× the frame rate): cheaper drawing of circles, wakes,
  ship names and smoke, and the sidebar is no longer rebuilt every game second.
- Top bars wrap and wide tables scroll sideways instead of pushing the layout off screen.
- OpenGL (compatibility) renderer for older graphics chips.
