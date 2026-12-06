# Update Log

> Changes since tag `v3.0.1-stable` (`56b162d`) — to be used as the release note for the next build.

## New Features

- Stencil (mask) and shader support in all four typer modules, implemented once in `Typers/render.lua`: `SetStencils` / `SetShaders` / `GetStencils` / `GetShaders` / `ClearStencils` / `ClearShaders` / `AddShader` / `RemoveShader`. Text is baked into an offscreen canvas before the shader pass, so a shader written for sprites works on text unchanged; both features are free while unset.
- `timers.runFrame` / `timers.runSecond` take an `immediate` flag that fires once at creation and counts toward `count`.
- Added `Scripts/Shaders/RGBOffset.glsl`: an RGB split with per-channel pixel offsets and no edge bleed.
- The ShaderToy converter can sample the host texture: `shadertoy.convert(code, { hostChannel = 0 })`, with `hostFlipY` and `hostChannels` alongside. No texture slot is allocated, and the generated GLSL is unchanged without the option.
- Added `Scripts/Libraries/Engine/DevMode.lua`: `e` `n` `d` unlocks, `F10` opens a wave picker built from the real `Game/Waves/` and `Scripts/Waves/` tree, `S` ends the turn, `I` toggles invincible. Every string is localized under `DevMode.*` and overridable from `Game/Localization/`. Not loaded when `_RELEASED = true`.
- Added `Battle.DebugJumpWave(wave_name)` and `Battle.DebugEndWave()`; a jump reuses the normal turn transitions, so the target file's top-level code runs again. Both return `false` in a release build.
- `SE.Preload` gained a stepped form for loading bars: `SE.Preload.Begin(...)` / `BeginAll()` build the work list, `Step(job, budget_ms)` decodes a time-limited slice, `GetProgress(job)` returns `0..1`, and `IsDone` / `Finish` / `Cancel` complete the set. `SE.Preload(...)` and `SE.PreloadAll()` still block and return the file count.
- Added `Scripts/Scenes/TEST/scene_typerfx.lua` and `scene_shader_host.lua` for checking typer masks/shaders and host-texture sampling.
- Added a one-click LÖVE runtime installer under `Packager/setup/` (`install.bat` / `install.sh`): 12.0 goes into `Packager/tools/love`, nothing outside the repository, deleting the folder uninstalls it. Source URLs live in `setup.conf`.
- Added `Packager/setup/bootstrap.bat` / `bootstrap.sh` for a machine that has neither the repository nor LÖVE: clone, then hand over to the installer.
- Added `Packager/play.bat` / `play.sh`, which start the game from the portable runtime and forward extra arguments to LÖVE.
- `Blasters` instances accept a private `Step(dt)` hook, so per-blaster behaviour needs no fork of the library.
- `blaster:OnFrame(frame, fn)` and `blaster:During(from, to, fn)` register frame-indexed callbacks, and both take a phase name (`Waiting` / `Charging` / `Firing` / `Fading`) in place of a frame. Blaster `Destroy` is idempotent.
- Five more border presets: `snowy`, `waterfall`, `hotland`, `newhome`, `truelab`. Same 960×540 canvas and centered 640×480 opening as `ruins`, so no `SetOpening` call is needed.
- `wave.Add(obj)` registers an object and wraps its `Destroy`, so it leaves `wave.objects` on its own; `wave.Remove(obj)` detaches without destroying. Any table with a `Destroy` method qualifies.
- `Sprites.HitShake(sprite, dirx, diry, power, duration, damping)` shakes a sprite like a body taking a hit: thrown `power` pixels along the direction, then pulled back by a damped spring that overshoots and settles. Draw-time only. `damping` (default `0.1`) alone sets the overshoot and swing count; `duration` (default `0.5`) only sets the speed.
- `Battle.SetGame` normalizes every enemy table and fills the fields encounter scripts used to copy by hand: `name`, `hp`, `dmg_float`, `gold`, `exp`, `show_hpbar`, `canspare`, `killable`, `position` and `actions`. A missing `maxdamage` becomes `0` with a warning.
- `shop.Set(id, attr)` configures one item in a single call: shelf entry, stock, buy/sell prices, opinions, intro and rejection line. Omitted keys keep their current value; `attr.goods = false` skips the shelf and `amount = false` restores infinite stock.
- `Overworld.RegisterInteract(type, id, key, callback, mode)` registers confirm / touch / once interactions; `UnregisterInteract` and `ClearInteracts` manage the list. `Init` clears it, and every mode respects the dialog/controlling lock.
- `Overworld.GetEncounterFlag()` exposes the name passed to `InitEncounter`; `getTouchResult` accepts a fourth `respect_lock` argument for the same dialog/controlling gate as `getInteractResult`.
- `Overworld.RegisterMapObject(layer_name, handler, color, angle)` registers a handler for a custom Tiled object layer before `Init`; the handler gets the STI layer and an empty `map.objects[layer_name]` bucket.
- `Audio.Play(path, mode, volume, loop)` picks the load mode explicitly instead of the sound/music split, then loads, sets volume and looping, and starts playback in one call. `"stream"` looks in `Resources/Music/` first and `"static"` in `Resources/Sounds/`, falling back to the other folder.

## Bug Fixes

- Fixed `Camera:shake` leaving the whole canvas offset once the shake ended: the random offset was only written while the countdown was positive, so `decay = false` froze the last frame's value forever. The shaker now snaps to `0` when it expires, `duration` is clamped to at least one frame (a `0` used to divide by zero), and `Camera:reset()` stops an in-flight shake.

- `SE.Preload` now leaves `Music/` files streaming instead of decoding them as static sources: the folder kind wins for music, and the extension still wins elsewhere. Files with an unknown extension and fonts are skipped rather than counted as handed to a loader.
- Fixed the Windows fused exe losing the project's native DLLs: every `.dll` is copied next to the exe and mirrored at its original path, so `ffi.load` and `require("https")` resolve. Name clashes keep the runtime version, an x86/x64 pair keeps x64.
- Fixed the wave picker reporting "not in a battle" on projects whose `Battle` predates `DebugJumpWave`; the state and version checks are now separate.
- Fixed `dt` never reaching `Battle._wave.Update`, `Battle.attack.Update` and `Battle.FleeUpdate`: `ui.Update(dt)` dropped the delta.
- Removed the last Lua 5.2+ syntax from the engine (`goto` in `Tween.Update`), so `check_compat.py --strict 3` reports nothing.
- Fixed the borderless outline ignoring `MainColor`, and drawing outside the window when `BORDER_MODE` is off.
- Fixed a second encounter in the same room never starting: `Overworld.Encounter` now resets the sequence timer and destroys sprites left from the previous sequence.
- Fixed `Overworld.CalcNextEXP` indexing a missing row at max level; it now returns `0`.
- The save page preview falls back to the live `DATA` instead of a second hardcoded player table, so the preview no longer drifts from `Game/Logics`.
- Item names in the chest and STAT menus tolerate ids missing from `Game/Logics/items.lua` instead of erroring on `nil`.
- `DATA.player.getcell` is no longer forced on by `stat.lua`; the template writes `true` in Logics, and `false` now hides the CELL page.
- `Overworld.ChangeScene` prints a warning instead of failing silently while the player is not controllable.
- `InitEncounter` seeds an unknown kill-counter flag to `0`, and `Step.Init` reads it nil-safely, so a scene can use a flag not listed in `Game/Logics` defaults.

## Partial Changes

- `_VER` bumped to `3.0.2-stable`, `_INFO.TITLE` to `v3.0.2`.
- `BORDER_MODE` defaults to `true`; the template boots with the `snowy` frame.
- `scenes.switchTo` resets the camera.
- The four typer modules draw through `render.draw(emit, bounds, stencils, shaders)`; output is unchanged without a mask or a shader.
- `masks.New`'s `image` parameter is annotated as nullable.
- Comments across the Lua tree follow LuaCATS (lua-language-server) instead of EmmyLua wording: `@note` is folded into the description and `@private` is gone from the local helper in `SceneManager`. Code unchanged; vendored ports and the generated `_FuncList.lua` are untouched.
- `love.conf` gained one English note per setting.
- Removed `Scripts/Scenes/TOOL/event.lua`, a file already commented out in full.
- `Packager/tools/` is gitignored.
- Added `.gitattributes` pinning `*.sh` to LF.
- The packager always excludes `Export/`, `Packager/` and `Documentation/` from the game payload, and a local `Packager/tools/love-js` fills the love.js command automatically.
- Both READMEs and `Packager/README.md` lead with the one-click route.
- The ending scene plays `mus_lastgoodbye.ogg`; `Resources/Music/End.ogg` is removed.
- Discord Rich Presence advertises the template instead of the test encounter.
- The empty `FleeUpdate` no longer prints once per frame while fleeing.
- `Scripts/Waves/_template.lua` and `nobody_came.lua` drop the leftover commented-out `EndWave()` block and its empty `if` shell.
- Added `Game/`-side examples for the three override paths: `Waves/wave.lua`, `Attacks/stick.lua` and `Scenes/Battle/scene_battle_init.lua`.
- `Documentation/` re-exported to 3.0.2 at the end of the build, so the offline copy matches every page in this changelog: the new DevMode page, borders, `Step`, stencils, `BORDER_MODE`, `Audio.Play`, stepped preload, hit-shake and the camera-shake fix.
- `wave.EndWave` detaches the object list before destroying it, clears `_paths`, and does nothing once `ENDED` is `true`.
- Documentation: the wave page covers `wave.Add` / `Remove`, and both READMEs are corrected (engine-file list, LÖVE 12.0 prerequisite, packager outputs, discord-rpc credit).
- The five animation examples drop their hand-rolled `hurting` / `intensity` square wave and call `Sprites.HitShake` from `Hurt`, so the offset no longer fights `MoveTo` and no longer depends on the frame rate. `sans` now shakes on a hit, which its `Hurt` used to cancel.
- `HitShake` evaluates the closed form of the damped oscillator each frame instead of sub-stepping Euler, so the curve no longer depends on the frame rate. Defaults move to `10` px / `0.5` s / `0.1`.
- Documentation: the sprite page gains a hit-shake section with the overshoot table for each `damping` and the expressions to paste into Desmos or GeoGebra; the animation template in the battle page uses the new defaults. Every page touched in this build carries the `material/update` sidebar mark.
- `Game/Encounter/_temp.lua` drops the fields now filled by the engine, so the template keeps only `id`, `name`, `animation`, `maxhp`, `maxdamage`, `position` and `actions`.
- `Overworld.FindObject` accepts either the plural bucket name (`marks`) or the singular type (`mark`).
- Removed the unused `path` local in `Game/Logics/init.lua`, the redundant `package.loaded` clear in the main overworld scene, and the nonexistent `Scripts.Logics` item fallback root.
- `FUN` is now rolled only when no save exists, matching the docs instead of changing on every launch.
- Saves are merged with the Logics defaults: missing scalar and map fields are filled, while `items`, `cells`, `lv_data` and `chests` keep the saved value.
- `GetRelativePos` / `SpawnBlock` move above the page modules, so the save/chest/STAT menus share one implementation; `SpawnBlock` now also exposes `Hide` / `Show` / `UpdatePos` and its two sprites.
- The bundled Poseur animation reads `Overworld.GetEncounterFlag()` first and increments the flag with a nil-safe `(FLAG[flag] or 0) + 1`; `FLAG_KILLING_COUNTER` remains for compatibility.
