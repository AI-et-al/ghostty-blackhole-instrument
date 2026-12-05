# ghostty-blackhole-instrument

The [Ghostty black hole](https://github.com/s0xDk/ghostty-blackhole), turned into an
instrument for Claude Code. Upstream grows a black hole in your terminal as the context
window fills. This fork keeps that and makes the accretion disk show what the session is
doing right now, using numbers from [Tokenograph](https://github.com/AI-et-al/Tokenograph).

![The disk waking up, a cache rebuild flaring through it, and the cache warming back](docs/demo.gif)

| Read-out | What it measures | How it looks |
|---|---|---|
| **Fill** | Context window in use | The hole's size (unchanged from upstream) |
| **Burn** | Output tokens per second | Disk brightness and spin. Idle is a dim, slow ember. |
| **Heat** | Prompt-cache health | Disk colour: white-hot while the cache is hitting, amber after it is lost, warming back over the next few calls |
| **Flare** | A cache rebuild or a compaction | A blue-white shock ring through the disk: outward for a rebuild, inward plus a pale shell for a compaction |

![Idle, working, cache lost, and a rebuild flare](docs/states.jpg)

Clockwise from top left: idle, working, a cache-rebuild flare, cache lost.

On macOS there is also a hover legend: point at the hole for the live numbers, click to open
the session in Tokenograph.

![The legend panel](legend/sample.png)

There is a port to the **Claude desktop app** as well (macOS): an overlay draws the same hole
over the Claude window, one for each Code-tab session, with the same read-outs and the same
hover legend. See [Claude desktop overlay (macOS)](#claude-desktop-overlay-macos).

## Status

A working spike, built in a day and shared as is. It has run on exactly one Mac (macOS 27,
Ghostty 1.4.0, Claude Code 2.1). Nothing else has been tried: not Linux, not older Ghostty,
not split panes. No support is promised. If it breaks for you, the code is small and the
section on how it works should be enough for you or your agent to adapt it.

## Requirements

- **Ghostty 1.4.0 or later.** The instrument needs the `iPalette` shader input.
- **Claude Code** or **Antigravity (`agy`)**, running in Ghostty directly (tmux and zellij
  need OSC passthrough).
- **Python 3.8+.** The bridge uses only the standard library.
- **Tokenograph**, for burn, heat and flares. Without it the hole still tracks context fill.
- **macOS with the Swift toolchain**, only for the hover legend and the Claude desktop overlay
  (the overlay needs macOS 14 or later).

## Try it without installing anything

```sh
python3 preview/server.py        # then open http://127.0.0.1:8765/preview/
```

The preview runs the real shader in WebGL. Every slider and button goes through the real
bridge and applies the escape sequences it returns, so it exercises the bridge, the wire
format and the shader decode together.

## Install

```sh
git clone https://github.com/AI-et-al/ghostty-blackhole-instrument
cd ghostty-blackhole-instrument
pipx install git+https://github.com/AI-et-al/Tokenograph     # or: uv tool install ...
scripts/switch.py on                   # Claude Code (default) + Ghostty; reload: Cmd+Shift+,
scripts/switch.py on --harness agy     # Antigravity (agy) + Ghostty (can coexist with Claude)
```

Keep the checkout where you cloned it: the installer points Ghostty and Claude Code at the
files in place. If you move the folder, run `scripts/switch.py off` first and `on` after.

`switch.py on` looks at what you have and changes as little as it can:

- **Ghostty config:** adds the instrument as a `custom-shader`, or replaces the upstream
  `blackhole.glsl` line if you have one, and turns on `custom-shader-animation` if unset.
- **Claude Code hooks** (`~/.claude/settings.json`): `SessionStart`, `SessionEnd`,
  `UserPromptSubmit`, `Stop` and `Notification` hooks for the bridge. Upstream
  `claude-token.py` hooks are replaced, not doubled.
- **Status line:** if you have none, the bridge becomes it. If yours calls upstream
  `claude-token.py`, that call is swapped for the bridge. Any other status line is kept and
  wrapped: a small script feeds the bridge, then runs yours unchanged.
- **Antigravity (`--harness agy`):** adds a `"blackhole-instrument"` hook group to
  `~/.gemini/config/hooks.json` (`SessionStart`, `PreInvocation`, `PostToolUse`,
  `PostInvocation` and `Stop`) alongside any existing hooks, plus a detached exit sentinel
  so quitting `agy` resets the hole and palette.
- **Tuner:** if you use the upstream tuner (`~/ghostty-blackhole`), its shader symlink is
  pointed at the instrument, so its sliders, including the new ones, edit the live shader.

Every file is backed up before its first change, and what was done is recorded in
`~/.config/blackhole-instrument/install.json`. To undo it:

```sh
scripts/switch.py off                  # undo all installed harnesses; reload Ghostty
scripts/switch.py off --harness agy    # undo Antigravity only, leaving Claude Code wired
scripts/switch.py status               # what is wired where
```

Reload Ghostty straight after switching either way. The instrument shader understands the
upstream bridge, but the upstream shader does not understand this bridge and blinks the hole
off on every other update.

## Hover legend (macOS)

```sh
legend/build.sh                  # builds legend/BlackholeLegend.app
scripts/switch.py on             # installs it as a login item and starts it
```

Hold the pointer on the hole and a panel appears with each read-out's meaning and live
value for that tab's session. The panel stays where it appeared, so you can move onto it;
one click opens Tokenograph's full live panel for that session in your browser. The click
never takes keyboard focus from the terminal.

Ghostty does not give shaders the mouse position (`iMouse` is unsupported in 1.4.0), so the
legend is a separate background app. It only reads: the pointer position, window bounds,
Ghostty's scripting interface (which tty each window is showing) and the bridge's state
files in `~/.cache/blackhole-instrument/`. It never writes to a terminal.

- macOS asks once whether BlackholeLegend may control Ghostty; that is the which-tab-is-this
  lookup. If you decline, it uses the most recently active session. A rebuild changes the
  app's signature, so macOS asks again after one.
- The click runs `blackhole_instrument.py panel <session>`, which starts `tokenograph serve` on
  the first free port from 8787, one server per session. A second click reuses it, and it
  stops when the session ends. `blackhole_instrument.py panel --close-all` stops them all.
- After changing the helper's code: `legend/build.sh`, then `scripts/switch.py restart-legend`.

If the legend does not appear, draw what the helper believes:

```sh
touch ~/.cache/blackhole-instrument/legend-debug     # red ring = hole, orange = hover area, yellow = roam box
rm ~/.cache/blackhole-instrument/legend-debug
```

If the ring trails or sits off the hole, `~/.cache/blackhole-instrument/legend-config.json` takes
`{"time_offset": seconds, "top_inset": points, "tab_bar": points}`.

## Claude desktop overlay (macOS)

The Claude desktop app is not a terminal, so there is no shader to load into it. The
overlay gets the same hole into the Claude window another way: it captures the display,
runs the instrument shader over the part of that picture the Claude window covers, and
draws the result in a transparent window on top. That window ignores the mouse, so every
click and scroll lands on whatever is underneath.

One hole per running Code-tab session, in the top-right corner of the Claude window, sized
by that session's context fill, with the same burn, heat and flare read-outs. It treats the
Claude window as Ghostty treats a terminal: sizes are fractions of the window, the bottom
third (where you type) is left alone, and nothing outside the window is touched. It shows
only while Claude is the frontmost app; switch to anything else and it is gone, and the
screen is no longer being captured.

```sh
overlay/build.sh                                          # builds overlay/BlackholeOverlay.app
scripts/switch.py on                                      # installs it as a login item and starts it
scripts/switch.py restart-overlay                         # after a rebuild, or after granting the permission
overlay/.build/release/BlackholeOverlay --demo --verbose  # a made-up session, to look at it now
```

The first run needs **Screen & System Audio Recording** permission (System Settings >
Privacy & Security): switch **BlackholeOverlay** on there, then `scripts/switch.py
restart-overlay`. macOS shows its screen-recording indicator in the menu bar while a hole is up.
Until it is allowed, the overlay finds sessions but draws nothing, and says so every five
seconds in `~/.cache/blackhole-instrument/overlay.log`.

The permission belongs to whichever app macOS holds responsible for the process. Run the
binary from a terminal, or from a Claude session, and that is the terminal or Claude, which
probably already has it: the hole appears and BlackholeOverlay itself has been allowed
nothing. That is how the first version seemed fine for a day and then was gone after a
restart of the Mac: it had been started by hand, so nothing started it again, and the login
item that now does is judged on its own name. `overlay/build.sh` changes the ad-hoc
signature, so macOS asks again after each rebuild.

The login item is the LaunchAgent `com.blackholeinstrument.overlay`; `scripts/switch.py
status` shows it and `scripts/switch.py off` removes it. `pkill -x BlackholeOverlay` stops
it until the next login or `scripts/switch.py restart-overlay` (it exits cleanly, so launchd
leaves it stopped; a crash is restarted).

**Hover legend.** Hold the pointer on the hole and the same panel the Ghostty legend shows
appears, with that session's live numbers; one click opens it in Tokenograph. The panel is
the Ghostty helper's own (`legend/Sources/BlackholeLegend/Panel.swift` is shared), but the
overlay needs none of that helper's detective work: it drew the hole, so it knows where it is.

**The knob.** Under the read-outs the panel has a knob that turns through the tuner's eight
looks, from nothing to the most violent: Pure lens, Zen, M87* donut, Gargantua, Inferno,
Face-on ember, Quasar, Blazar. Drag around it or scroll on it. It has a faint detent at
each look and anything between two detents is a blend of them, so the disk morphs as you
turn. It starts wherever the shader file is set (so the overlay matches Ghostty until you
touch it; a look that is none of the eight shows up as a ninth, "As tuned"), and where you
leave it is saved as `look` in the settings file. It changes the overlay only: the shader
file, and so Ghostty, is not touched. No recompiling is involved; the overlay feeds the
shader's `DiskLook` from uniforms.

How it finds sessions and numbers:

- A Code-tab session is a `claude` process the desktop app starts from its own copy under
  `~/Library/Application Support/Claude/claude-code/`, with no terminal. The overlay looks
  for those every two seconds and takes the session id from `--resume` / `--session-id`.
- Claude Code's hooks fire for these sessions too, so the bridge already keeps a state file
  for each. What is missing is the status line, which is what refreshes fill, burn and heat
  in a terminal. The overlay does that part: when a session's transcript changes it runs
  `blackhole_instrument.py tick` for it and reads the frame back from the state file.
- Chats and sessions that run in the cloud have no local process or transcript, so they get
  no hole.
- `--session <id>` also shows any other session the bridge is tracking, for example one in
  a terminal. `<id>` is the name of its file in `~/.cache/blackhole-instrument/`.

The shader file is used as it is, compiled by OpenGL with Ghostty's inputs supplied by a
small prelude, so tuner edits apply here too (the overlay reloads the file when it changes).
The frame goes in as the same cursor-colour and palette bytes the bridge would send a
terminal; `tests/test_overlay.py` holds the Swift packing to the Python one.

Settings live in `~/.config/blackhole-instrument/overlay.json`, read again whenever the file
changes. All keys are optional; these are the defaults:

```json
{"surface": "window", "only_when_active": true, "size_scale": 0.6, "lens_reach": 4,
 "tunables": {"TOKEN_REACH": 0.45},
 "fps": 60, "alpha": [0.012, 0.06], "max_holes": 6}
```

- `size_scale` multiplies `HOLE_RADIUS`. Chat text is harder to read bent than terminal
  output, so the hole is somewhat smaller here than in Ghostty: at 0.6 a session at 59%
  is unmistakably fat and the left half of the window still reads. 1.0 is Ghostty's size.
- `lens_reach` is how far the bending spreads, in shadow radii. The shader's own is 7.
- `tunables` overrides any `const float` in the shader for the overlay only; the file on
  disk is not touched. The default keeps the hole roaming on its own side of the window
  (`TOKEN_REACH`); lower `TOKEN_AREA_MAX` to cap how big it gets at 100% context.
- `surface: "display"` gives the hole the whole screen instead of the Claude window, and
  `only_when_active: false` keeps it up whatever app is in front. Together they are the
  first version of this overlay: fun, and in the way.
- `look` is where the knob was left: a look's name, or `["Gargantua", "Inferno", 0.67]` for
  a blend of two neighbours. Remove it to follow the shader file again.
- `fps` caps the frame rate. The geodesic pass is the cost, as in Ghostty.
- `alpha` is the colour difference at which a bent pixel starts and finishes covering the
  screen. Pixels the hole is not visibly moving are left alone, so they stay live.

A second session gets the top-left corner; their fields add up. To see what the helper is
shading:

```sh
touch ~/.cache/blackhole-instrument/overlay-debug      # red wash over each hole's region; restart the overlay
rm ~/.cache/blackhole-instrument/overlay-debug
```

Limits, and what has and has not been checked (one Mac, macOS 27.2, a 5K display):

- **Checked:** a hole follows a growing transcript within a couple of seconds; a session
  ending hides the window and stops the capture; clicks pass through; the hole stays inside
  the window it is given and follows it when it moves; it is hidden while another app is
  in front; the heat colour, burn brightness and a flare, with `--demo`; the legend panel
  draws above the hole and is not bent by it; the knob takes the mouse, morphs the disk
  and saves its position.
- **Not checked:** the hole over the real Claude window (the window tests used whichever
  app was in front, through the `app` setting, a bundle id); hovering with a real pointer
  and the click through to Tokenograph (the panel was forced up with `--legend-test`); the
  knob in the Ghostty legend, which shows none (its helper would have to rewrite the shader
  file and reload Ghostty, as the tuner does); a session started fresh in the app, as
  opposed to resumed (if its process names no session id, the overlay falls back to the
  newest terminal-less state file); `/clear` inside a desktop session; more than two holes;
  a second display.
- **Not measured:** the overlay's own GPU cost. The Mac it was built on was already at
  80 to 90% GPU with Ghostty's holes on screen.
- What is inside a hole's reach is a captured picture, one or two frames behind the real
  screen. The pointer is not bent.
- It uses OpenGL, which Apple deprecated in 2018 and still ships. If a future macOS drops
  it, the shader needs translating to Metal, as Ghostty does internally.

## Drive it by hand

In a Ghostty tab running the instrument shader:

```sh
./blackhole_instrument.py demo                                   # 50-second tour
./blackhole_instrument.py set --fill 0.4 --burn 0.9 --heat 0.2
./blackhole_instrument.py set --flare rebuild
./blackhole_instrument.py off
./blackhole_instrument.py show ~/.claude/projects/<project>/<session>.jsonl   # the derived numbers
```

## How it works

A Ghostty custom shader has no inputs of its own. Upstream smuggles the context fill in
through the **cursor colour** (OSC 12), which the shader reads as `iCurrentCursorColor`. That
channel has room for one byte.

Three things about Ghostty 1.4.0 make the rest possible. They took some probing to find and
may be useful for other shaders:

1. **The palette is a data channel.** Shaders receive the live 256-colour palette as
   `iPalette`, and OSC 4 changes to it arrive per surface, immediately, and byte-exact.
2. **There is no wall clock.** `iDate` is unsupported, so a stateless shader's only timer is
   `iTimeCursorChange`, which restarts whenever the cursor moves or changes colour.
3. **The shader's clock can be rebuilt from outside.** `iTime` counts from when the surface
   started, on the uptime clock. The kernel records each process's start on the same clock,
   so the oldest process on a tab's tty gives `iTime` closely enough to find a drifting hole.

The bridge writes the extra read-outs into **four palette entries** (58, 94, 100, 142). Only
the low nibble of each colour channel carries data and the high nibbles keep the xterm
default, so text drawn in those colours shifts by at most 15/255. An 8-bit check guards the
data; an untouched palette does not pass it, and then the shader renders exactly like
upstream.

```
cursor colour  R = F0 | check   G = B0 | fill_hi   B = tick << 4 | fill_lo
palette        n0 n1  burn target     n2 n3  burn previous
(12 nibbles)   n4 n5  heat target     n6 n7  heat previous
               n8     flare kind << 2 | magnitude      n9  flare age, half seconds
               n10 n11  xor of the five bytes above, xor B5
```

The bridge flips a spare bit in the cursor colour (`tick`) on every changed update. That
restarts `iTimeCursorChange`, and the shader glides each read-out from its previous value to
its target and runs the flare off the same clock.

Where the numbers come from (`derive_metrics` in `blackhole_instrument.py`, from `tokenograph json`):

- **Burn:** output tokens over decode time across the model calls of the last two minutes of
  session time; 200 tok/s reads as full. Zero when the turn is over.
- **Heat:** for each recent main-thread call, the share of the prompt that was *not* served
  from cache; the worst one counts, fading by 0.7 per later call. A new session starts cold.
- **Flare:** fires when Tokenograph's rebuild list or compaction count grows. The first look
  at a session never flares, so resuming does not replay old events.
- **Working or idle:** the last thing in the transcript (a tool-use call, an end of turn, an
  interrupt, a new prompt). The hooks only make the change show sooner.

One bridge run costs about 0.1 s including Tokenograph, and Tokenograph only runs when the
transcript has changed.

The hover legend finds the hole by re-running the shader's drift maths (`HoleTracker.swift`)
with the reconstructed `iTime`.

## Tuning

New tunables sit with the upstream ones at the top of `shader/blackhole-instrument.glsl`
(`BURN_*`, `HEAT_COLD_K`, `SIGNAL_GLIDE`, `FLARE_*`), in the format the upstream tuner edits.
Reload Ghostty's config after changing them.

The colour response is deliberately quiet: with a hot base disk temperature, the disk only
looks warm once cache health falls below about half. Lower `DISK_TEMP`, or raise
`HEAT_COLD_K`, if you want smaller cache misses to show.

## Known limits

- **A cursor move cuts a glide or flare short.** It restarts the same timer, and the shader
  cannot tell how long ago the bridge's update was, so it snaps to the target values and
  drops the flare rather than replaying it.
- **Spin is a blend.** Changing the disk's speed directly would teleport the streak pattern,
  so the shader crossfades a slow and a fast streak field.
- **One surface per window.** The legend assumes no split panes, and matches several
  Ghostty windows to their sessions by assuming Ghostty lists windows front to back.
- **Legend tracking at high context** (a large, fast-roaming hole) has not been checked.
- The four palette entries are reset when a session ends. If a session dies without its
  `SessionEnd` hook, `./blackhole_instrument.py off` in that tab resets them.

## Files

| Path | What |
|---|---|
| `blackhole_instrument.py` | The bridge: status line, hooks, manual commands, Tokenograph panel |
| `shader/blackhole-instrument.glsl` | Fork of upstream `blackhole.glsl`; additions are marked `Instrument` |
| `scripts/switch.py` | Install and uninstall, with backups |
| `preview/` | Browser preview and its small server |
| `legend/` | The hover legend helper (Swift) and `build.sh` |
| `overlay/` | The Claude desktop overlay (Swift) and `build.sh` |
| `tests/` | `python3 -m unittest discover -s tests` |

## Credits and licence

- The shader is a fork of [ghostty-blackhole](https://github.com/s0xDk/ghostty-blackhole) by
  s13k (MIT, `shader/LICENSE.ghostty-blackhole`), itself after Eric Bruneton's
  [black hole shader](https://ebruneton.github.io/black_hole_shader/). The geodesic tracing,
  the lensing and the cursor-colour channel are all upstream's work.
- The numbers come from [Tokenograph](https://github.com/AI-et-al/Tokenograph).

MIT. See `LICENSE`.
