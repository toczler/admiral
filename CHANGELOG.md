# Changelog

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
