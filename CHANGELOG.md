# Changelog

## 1.4.1
- Long battle messages wrap onto a second line instead of running past the player's half. The event notice grows upward, so its last line stays just above the HP gauge.
- Officers' lines longer than `TalkTextWidth` (1000 HUD units) wrap too. `TalkTextWidth` and `BarMargin` (side margin of the event notices) are at the top of `Scripts\main.lua`.

## 1.4.0
- Battle message bars in side-by-side mode: the event notices and the officers' lines (with portrait) used to be one bar across the middle of the screen. Now each player gets their own bar in their half, just above their HP gauge. Both players see the same messages: the game has a single message queue.
- The bars show only the text (and the portrait): no background, no flashing, no slide animations, just a quick fade in and out.
- The bars follow the HP gauge scale of each player. Officers' lines shrink to fit if a half is narrower than the line. In top/bottom mode the game's own bars are untouched.

## 1.3.1
- New F8 menu item "Overhead gauges": scales the HP bars and names above officers' and soldiers' heads, 30–100% in 5% steps. They shrink toward their middle, so they stay above the heads.
- One value for both players: the game draws each overhead gauge once, as a panel in the 3D world that both cameras see. Shrinking only: the panel has a fixed size, so a bigger gauge would be cut off.

## 1.3.0
- New in-game settings menu: F8 picks the next setting and shows it on screen, `[` / `]` change it. It replaces the separate FOV hotkeys; the split mode is now the first menu item.
- Per-player scale (50–200%) for the own HP gauge, the strong enemy's gauge and the minimap block (minimap with the morale bar), in both split modes.
- Fixed a crash that could happen when pressing the hotkeys quickly: delayed actions now run on the game thread.

## 1.2.0
- F8 now switches the split itself, side by side ↔ top/bottom, at any time. The HUD follows.
- In top/bottom mode both players always use the game's default FOV.
- The split mode is remembered. Settings moved to `settings.txt`; an existing `fov.txt` is imported automatically.

## 1.1.0
- Per-player wider view (0–50%) with hotkeys, shown in that player's half and remembered between sessions.

## 1.0.0
- Side-by-side 2-player split screen.
- 2-player HUD moved into each player's half.
