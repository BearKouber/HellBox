# HellBox

[English](README.md) | [中文](README_zh.md)

HellBox is created by **07**. **Current version: V1.20.10.**

A free, open-source (MIT) MOD toolbox for **HELLDIVERS™ 1** (Steam / Windows): 200+ gameplay modifier elements, online workshop & share codes, 13-player co-op & split screen, native-engine match replays, mission select, and QoL fixes — all controlled from one window. **Never overwrites original game files**; turn off the **Core** switch at the top to return to vanilla anytime.

> **Official Website & Online Tools:**
> - Homepage: https://hellbox.auroraascent.cyou
> - User Guide (Setup / When Active / Importing Codes / FAQ): https://hellbox.auroraascent.cyou/guide
> - Online Modifier Workshop: https://hellbox.auroraascent.cyou/workshop
> - Community Mode Leaderboard: https://hellbox.auroraascent.cyou/leaderboard
>
> **Downloads:** [Official Website](https://hellbox.auroraascent.cyou) | [GitHub Releases](https://github.com/BearKouber/HellBox/releases/latest) | [Nexus Mods](https://www.nexusmods.com/helldivers/mods/63) (this repository holds the source code)

## Features

- **Gameplay & Custom Modifier Workshop (200+ elements):**
  - Built-in `K01–K29` control cards & feature cards, **Better Gear Balance** (with 6 custom perks and reworked Fortress Core), **Flexible Loadout Slots**, plus official preset cards (Ghost Town, Periodic Blackout, EMP, etc.).
  - Pair with the [Online Modifier Workshop](https://hellbox.auroraascent.cyou/workshop) to customize four dedicated modules:
    - **Custom Perks** (up to 8 dynamic loadout slots × 35 affix building blocks, including per-player weapon mod affixes with 6 trigger conditions such as Fortress 30m / Bipod / Low HP / Squad Proximity — isolated per player without polluting teammates);
    - **Weapon Mods** (39 public weapons × 12 modifiers);
    - **Stratagem Mods** (all 55 Red / Green / Blue / Vehicle / Yellow stratagems — category multipliers + full per-stratagem tuning);
    - **Custom Difficulty** (difficulty-agnostic direct replacement for Patrol / Alarm / Genocide spawns, enemy cap & uncapped mode, global enemy multipliers + 37 per-enemy attribute editors).
  - Share & import via compact `H1` codes, chunked long codes, or `81` digit-only codes; stack multiple modifier cards freely on the **Play** page.
- **13-Player Co-op & Split Up:** Break the vanilla 4-player cap up to 13 players with independent Split Up cameras, centered map opacity, and Steam block filtering.
- **Auto Match Stats & Native Replays:** Automatically logs mission stats and records lightweight `.nrec` replays — watch inside the original game engine with timeline scrubbing, camera switching, and full modifier HUD playback.
- **Crosshair & Aura Ring Customizer:** Custom aiming crosshairs (color, opacity, outline with snow/sand/dark previews) and enemy aura / champion ring colors.
- **Mission Select, Other Fronts & Difficulty:** Pick mission, faction, environment, and difficulty with minimap preview; locally unlock normal sectors, homeworld assaults, and Super Earth defense (never reported to the Galactic War).
- **Bug Fixes & Quality of Life:** IME crash guard, no falling through terrain on vehicle exit, no stuck drop pods, reload bug fix, carry boxes into vehicles, one-key gear drop, self-resupply, faster cutscenes (QoL Mod compatible), clean name rendering, and teammate HUD pings (from Dive Harder).

## Install and remove

1. Download the latest ZIP from the [Official Website](https://hellbox.auroraascent.cyou) or [GitHub Releases](https://github.com/BearKouber/HellBox/releases/latest) and extract it to a writable folder (**not** inside *Program Files*).
2. **Close the game**, run `HellBox.exe`, and turn on the **Core** toggle in the top-right bar.
3. **Keep `HellBox.exe` running** while playing with modifiers/modes (closing HellBox reverts active modifiers and gameplay modes to vanilla within ~1 second).
4. **Uninstall / Restore vanilla:** Close the game → turn **Core** off → delete the HellBox folder.

> For the full manual, activation rules, importing walkthrough and FAQ, see https://hellbox.auroraascent.cyou/guide

HellBox never overwrites game files; it layers numbered `<package>.patch_N` files in the game's `contents` folder and removes them cleanly when Core is turned off. Backups are stored under `<game>\hellbox_backup`.

**Compatibility with other mods:** Works side-by-side with **Obsidian**, **QoL Mod**, and **Dive Harder** without touching their patch files; overlapping features automatically yield.

**Multiplayer & Room Gate Rules (Vanilla Protection):**
- **When host enables any modifier / mode / 13-player cap:** Players without HellBox running are automatically denied entry (shown as version mismatch) to protect vanilla rooms and guarantee sync. Guests running HellBox **automatically receive and mirror the host's active modifiers** without importing codes manually, and their local saved cards are never overwritten.
- **When joining a vanilla host's room:** All modifiers, custom perks (hidden cleanly in loadout), weapon/stratagem edits, 13-player and split screen automatically pause so the room stays 100% vanilla.
- **Mixed room before launch:** If a vanilla player is already in the lobby before mission start, the round locks to vanilla until returning to the bridge.
- **Host migration mid-mission:** If host transfers to you mid-mission in an unlocked HellBox room, the current mission continues seamlessly with the original host's configuration until returning to the bridge.

**Split Up / Simplified HUD:** Split Up follows the host and only stays active while HellBox is open. Simplified HUD is saved to `%APPDATA%\Arrowhead\Helldivers\hellbox\simple-hud.json`.

<sub>Hidden developer mode: click the version number on the About page 10 times to unlock granular per-enemy / per-spawn editors, Map Select, and Log pages. Use at your own risk.</sub>

Have fun, and please do not spoil other players' games.

## Build from source

HellBox is a **Python 3.14.5+** (avoiding 3.14.0–3.14.4 incremental GC crashes; Python 3.13 also works) / **PySide6** Windows application.

```bat
pip install -r requirements.txt
python hellbox/app.py
```

LuaJIT 2.0 is required to compile Lua scripts when installing the core. Place it in `tools/luajit-2.0/` with `src/luajit.exe`, `src/lua51.dll`, `src/jit/`, and `COPYRIGHT` (built from [LuaJIT/LuaJIT](https://github.com/LuaJIT/LuaJIT), branch `v2.0`).

**Local build:**

```bat
python hellbox/make_exe.py
```

**Public release build:**

```bat
python hellbox/make_exe.py --public
```

Output goes to `.work\hellbox-public\HellBox` (`HellBox.exe` + `_internal`, plus plain `mod`, `ai`, and `tools` folders), automatically checked by `tools/private_leak_check.py` and `tools/import_order_check.py`.

### If HellBox cannot save settings: `fix-save.bat`

If Windows marks an extracted or freshly built folder with a **Low** integrity label (`Permission denied: ...\play.txt.tmp`), close HellBox and right-click `fix-save.bat` → **Run as administrator** to restore **Medium** integrity.

### Optional components

- Split screen: `mod/camera/runtime.luac` is HalfSugar's CameraCTRL module built from `camera-src/` (`python camera-src/CameraCTRL/bridge/compile.py <path to luajit.exe>`).
- `mod/src/hellbox_hop.lua` is generated from `mod/hop/` with `python tools/make_hop.py`.
- No original game files are stored in this repository; Core installation reads the vanilla scripts (`character_state_machine`, `character_state_carry`) from your own installation and appends HellBox modules safely.

## Project layout

- `hellbox/` — PySide6 UI, modifier codec, and packaging scripts.
- `mod/` — Core installer, custom perk icon patcher, and in-game Lua scripts (`mod/src`, `mod/hop`, `mod/camera`).
- `ai/` — Public lookup data tables (weapons, stratagems, enemies, spawn tables).
- `camera-src/` — Split-screen CameraCTRL sources.
- `tools/` — Build helpers, regression tests, and leak checks.

## Credits and license

HellBox was created by **07**; its own code is under the [MIT license](LICENSE). Third-party components keep their own licenses, listed in [LICENSE](LICENSE).

- **Split screen, IME crash fix & HelldiversOptimization (`mod/hop/`):** **HalfSugar** (included with permission).
- **Dive Harder features & text localization:** **Oct0pu5** (MIT, included with permission).
- **QoL Mod:** **SomeDoggo**.
- **Self-resupply, gear drop & hide sample outlines:** **Lhgrzr**.
- **UI layout:** **91** · **High-difficulty data:** **吃大份** · **Architecture & code:** **Claude / Gemini**.
- **Community testers:** 91, HalfSugar, 吃大份, K-ON!, Kent, QiQi, Lhgrzr, Six, 深海のひとつ星, 鬼鬼, Oct0pu5, Chis303, 三九 - 塔达林高阶领主, 金蒲公英, 跑起来！, feng-ye, zz_pleia, Hardmod高难插件生化人, Asyralle, BJ.

Font: Silkscreen (SIL Open Font License, `hellbox/fonts/OFL.txt`). LuaJIT © Mike Pall (MIT). Release builds also bundle Python (PSF license) and PySide6 / Qt (LGPL-3.0).

Unofficial fan mod, not affiliated with Arrowhead Game Studios or Sony Interactive Entertainment. HELLDIVERS is a trademark of Sony Interactive Entertainment.
