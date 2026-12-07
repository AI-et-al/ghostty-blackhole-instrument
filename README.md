# ghostty-blackhole-instrument

The [Ghostty black hole](https://github.com/s0xDk/ghostty-blackhole), turned into an
instrument for Claude Code. Upstream grows a black hole in your terminal as the context
window fills. This fork keeps that and makes the accretion disk show what the session is
doing right now. The numbers come from [Tokenograph](https://github.com/AI-et-al/Tokenograph),
which reads the transcript the agent writes as it works.

![A session coming back after two hours idle: the disk wakes, the expired cache is rebuilt in a flare, and the disk warms back to white](docs/session.gif)

That is a real session, replayed: a prompt arrives after two hours idle, the prompt cache
has expired and is rebuilt, and it warms back over the next few model calls. The waits
between calls are shortened. The conversation it comes from is in
[A real session](#a-real-session).

| Read-out | What it measures | How it looks |
|---|---|---|
| **Fill** | Context window in use | The hole's size (unchanged from upstream) |
| **Burn** | Output tokens per second | Disk brightness and spin. Idle is a dim, slow ember. |
| **Heat** | Prompt-cache health | Disk colour: white-hot while the cache is hitting, amber after it is lost, warming back over the next few calls |
| **Flare** | A cache rebuild or a compaction | A blue-white shock ring through the disk: outward for a rebuild, inward plus a pale shell for a compaction |

On macOS there is also a hover legend: point at the hole for the live numbers, click to open
the session in Tokenograph.

![The legend panel](legend/sample.png)

There is a port to the **Claude desktop app** as well (macOS): an overlay draws the same hole
over the Claude window, one for each Code-tab session, with the same read-outs and the same
hover legend. See [Claude desktop overlay (macOS)](#claude-desktop-overlay-macos).

## Contents

- [A real session](#a-real-session)
- [Caught live](#caught-live)
- [Status](#status)
- [Requirements](#requirements)
- [Try it without installing anything](#try-it-without-installing-anything)
- [Install](#install)
- [Hover legend (macOS)](#hover-legend-macos)
- [Claude desktop overlay (macOS)](#claude-desktop-overlay-macos)
- [Drive it by hand](#drive-it-by-hand)
- [How it works](#how-it-works)
- [Tuning](#tuning)
- [Known limits](#known-limits)
- [Files](#files)
- [Credits and licence](#credits-and-licence)

## A real session

Everything in this section comes from one conversation: the Claude Code session this
instrument was built in, on 16 November 2026. It made 177 model calls and 270 tool calls,
and its 1M-token window ended 59% full. The prompts and replies are quoted as written.

It is a replay, not a recording. The session ran in the Claude desktop app before the
overlay existed, so nobody saw this hole at the time. To make the pictures, the transcript
was cut at each moment, the bridge derived the read-outs from what was left (the numbers
`blackhole_instrument.py show` prints), and the browser preview drew them. The terminal
behind the hole is real too, but from a different conversation: it is a screenshot of an
unrelated Claude Code session in Ghostty, part-way through a smoke test, taken with the
hole hidden.

![Four moments from the session: working, a small rebuild, idle, and the cache expiring](docs/session.jpg)

Top row: working, then a small rebuild eight seconds later. Bottom row: idle three hours on,
then the first call after the cache expired.

| Time | Fill | Output | Burn | Heat | Flare |
|---|---|---|---|---|---|
| 11:43:51 | 21% | 134 tok/s | 0.76 | 0.98 | |
| 11:43:59 | 23% | 134 tok/s | 0.76 | 0.25 | Rebuild, 173,821 tokens |
| 11:47:09 | 23% | 123 tok/s | 0.71 | 0.91 | |
| 14:42:49 | 57% | Turn over | 0 | 0.99 | |
| 16:49:08 | 57% | 132 tok/s | 0.75 | 0.00 | Rebuild, 574,645 tokens |
| 16:50:00 | 58% | Turn over | 0 | 0.76 | |
| 22 Nov, 16:58 | 59% | Turn over | 0 | 0.30 | Rebuild, 588,399 tokens |

Heat is cache health: 1 is a cache that is hitting, 0 is a cache that is gone.

**11:38, working.**

> **Claude:** Which idea should I spike first?
>
> **Prompt:** Live instrument

The other option was "Fleet sky". Claude then worked for 23 minutes:
45 model calls and 73 tool calls. Five minutes in, the window held 206,085 tokens and
output was running at 134 tokens a second. The hole is small and sits in its corner, and
the disk is bright, white and spinning fast.

**11:43:59, a rebuild in the middle of the work.** Nothing was typed. The next request
found that the start of its window no longer matched the cache, and 173,821 tokens were
computed again. Tokenograph could not name the cause (its words: "prefix changed: tool set,
system prompt, or history edit") and prices the event at about $3.30 at API list price.
Heat fell from 0.98 to 0.25 in one call and a flare went out through the disk. It was a
small one, because the rebuild was 17% of the window. Heat then climbed back as each
call hit the new cache: 0.47, 0.63, 0.74, 0.82, 0.87, 0.91. Three minutes later the disk
was white again.

**12:23, no colours.** This exchange is about the hole in a Ghostty tab that was open
beside the session, a quarter of an hour after the instrument was first switched on:

> **Prompt:** I'm watching the black hole carefully and I'm not seeing any colors yet that
> would indicate the new tokenograph-bridge is in effect. can you tell?
>
> **Claude:** Yes, it's in effect. You're not seeing colour because your session's cache is
> healthy, and I made the colour response too insensitive to show anything short of a
> near-total cache loss. […] At 91% the disk is at about 12,400 K, which looks the same as
> fully healthy. In practice you'd only see amber for two or three calls after a full cache
> rebuild.

Claude had read the bridge's state file for that tab: 115 tokens a second, shown as burn
0.68, and cache health 0.91.

> **Claude:** Retune the shader so cache health tints the disk much sooner?
>
> **Prompt:** Leave it

It is still tuned that way. [Tuning](#tuning) says which dials change it.

**14:42, turn over.**

> **Prompt:** Write the brief
>
> **Claude:** The brief is written at docs/PORTING.md. It's uncommitted, so nothing has
> gone to the public repo. […]

By now the window held 574,004 tokens, so the hole is large. The turn has ended, so burn is
0 and the disk is a dim, slow ember. The cache is still healthy (0.99), so the little light
there is stays white.

**16:48, back after the cache expired.** This is the animation at the top of the page.

> **Prompt (15:24):** Commit the working tree changes with a sensible message.
>
> **Claude:** You've hit your 5-hour limit · resets 3:50pm (America/Chicago)
>
> **Prompt (16:48):** I hit my usage limit while you were working, but it has reset now.
> Please continue from where you left off.

The last model call had finished two hours and five minutes earlier, and the cache lives
for one hour. The first request computed the whole window again: 574,645 tokens. Heat went
to 0.00, the disk turned amber, and a larger flare went through it. As the following calls
hit the rebuilt cache, heat came back to 0.51, 0.66 and 0.76, and then the turn ended.

**Six days later.**

> **Prompt:** Yes, it's back

"It" is the black hole, which had gone missing from a Ghostty tab until a config reload.
After 144 hours idle, this three-word reply cost another full rebuild: 588,399 tokens. The
turn ended one call later with heat at 0.30, and that is where the transcript still stands:

```sh
$ ./blackhole_instrument.py show ~/.claude/projects/<project>/<session>.jsonl
{
  "tok_s": 138.32960477102068,
  "heat": 0.30000000000000004,
  "working": false,
  "rebuilds": 3,
  "compactions": 0,
  "rebuild_frac": 0.588399,
  "burn": 0.773
}
```

`show` reports the output speed even when the turn is over. The live bridge sends burn 0
whenever `working` is false.

## Caught live

The pictures above are replays. This one is a screenshot of the instrument running: a
different Claude Code session, in Ghostty, on 5 December 2026.

![A screenshot of Ghostty with the black hole over a Claude Code session whose status line reads 610k of 1M tokens](docs/live.jpg)

The status line at the bottom reads `610k/1m (60%)`, and the hole is that size because of
it. The spinner says the model is thinking, so the turn is still running and the disk is
bright and turning. The red `hook failed` lines in the terminal belong to another tool,
whose local server was not running. They are not this instrument's hooks.

Tokenograph was not on screen, but it reads the transcript, so its panel can be built for
any moment afterwards. Here the transcript was cut at 21:41:08, the second the screenshot
was taken, and the panel built from what was left:

![Tokenograph's Stats card and context chart for the same session, cut at the moment of the screenshot](docs/live-panel.png)

| Read-out | At 21:41:08 | Where the panel shows it |
|---|---|---|
| **Fill** | 61% | The ring in the Stats header, and "610k in window": 609,502 of 1M tokens |
| **Burn** | 0.76 | Output was running at 135 tok/s and the turn was not over |
| **Heat** | 0.97 | The prompt cache was hitting again, ten calls after the last rebuild |
| **Flare** | None | The two red marks on the context chart are earlier rebuilds, each of which set one off |

By then the session was 4h51m old: 10 prompts, 84 model calls and 131 tool calls. The two
rebuilds were 414,460 tokens at request 47, cause unknown, and 567,775 tokens at request 74,
after 1h50m idle with a one-hour cache.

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

One hole, in the top-right corner of the Claude window, for the Code-tab session you have
on screen: sized by that session's context fill, with the same burn, heat and flare
read-outs. Switch to another session and the hole becomes that one's. (`"show": "all"`
draws one for every running session at once instead; see below.) It treats the
Claude window as Ghostty treats a terminal: sizes are fractions of the window, the bottom
third (where you type) is left alone, and nothing outside the window is touched. It shows
only while Claude is the frontmost app; switch to anything else and it is gone, and the
screen is no longer being captured.

```sh
scripts/signing-identity.sh                               # once, optional: keeps the permission across rebuilds (below)
overlay/build.sh                                          # builds overlay/BlackholeOverlay.app
scripts/switch.py on                                      # installs it as a login item and starts it
scripts/switch.py restart-overlay                         # after a rebuild, or after granting the permission
scripts/switch.py overlay off                             # hide the hole (on, toggle); see "The switch" below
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
item that now does is judged on its own name.

macOS gives the permission to a signature, not to a name. Signed ad hoc, every build is a
different app as far as macOS can tell: after a rebuild the switch in System Settings still
shows on, the overlay is refused anyway, and switching it off and on again does not help.
The way out is `tccutil reset ScreenCapture com.blackholeinstrument.overlay`, then allow it
again and restart it.

`scripts/signing-identity.sh` ends that. Run once, it puts a self-signed code-signing
certificate ("Blackhole Instrument Local Signing") in your login keychain, and
`overlay/build.sh` signs with it whenever it is there. Each build is then the same app to
macOS (the bundle id plus that certificate), and the permission stays. The first build
signed this way still needs the reset and one fresh grant, because it is not the app the
old grant was given to. The certificate vouches for nothing, and no Mac trusts it, yours
included; to remove it, delete it and its private key in Keychain Access, and the build
goes back to ad hoc.

The login item is the LaunchAgent `com.blackholeinstrument.overlay`; `scripts/switch.py
status` shows it and `scripts/switch.py off` removes it. `pkill -x BlackholeOverlay` stops
it until the next login or `scripts/switch.py restart-overlay` (it exits cleanly, so launchd
leaves it stopped; a crash is restarted).

**The switch.** The overlay puts an icon in the menu bar: a filled ring while the hole is
allowed to show, a dashed one while it is switched off. Its menu has **Show Black Hole**,
and Control-Option-Command-B flips the same switch from anywhere. So does
`scripts/switch.py overlay off` (or `on`, or `toggle`), which takes effect within a second.
Off means no hole, no screen capture (so the recording indicator goes too) and no looking
for sessions; the helper stays running, idle, so switching back on needs no new permission.
The switch is `enabled` in the settings file, so it is still where you left it after a
restart. It is the overlay's alone: Ghostty's holes are not touched.

**Whose hole it is.** Every running Code-tab session is tracked, and the hole shown is
the one for the session in view. The menu lists each tracked session by the title it has
in the app's sidebar, with its context fill, and ticks the one whose hole is up; choosing
one opens it in Tokenograph. The hover legend carries the same title at its top. **Only
for the Session in View** in the menu, or `"show": "all"` in the settings, turns that off:
then every running session has a hole at once, in its own corner, and the menu says which
corner. That is how the overlay first worked; with three sessions running it buried the
window.

Which session is in view is read from the app's own session records, which it stamps
(`lastFocusedAt`) when a session is brought up; the overlay follows within a second or two.
The app does not stamp anything when you leave the Code tab or open a page that is not a
session, so the last session you looked at keeps its hole there. A session whose process
is not running has no hole, in view or not.

**Hover legend.** Hold the pointer on the hole and the same panel the Ghostty legend shows
appears, headed by the session's title, with that session's live numbers; one click opens
it in Tokenograph. The panel is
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

- A Code-tab session is a `claude` process the desktop app starts from one of its own
  copies under `~/Library/Application Support/Claude/` (`claude-code/`, and since late 2026
  `claude-code-fixed/` as well), with no terminal. The overlay looks for those every two
  seconds and takes the session id from `--resume` / `--session-id`.
- A session's title and folder come from the app's own record of it, the file under
  `~/Library/Application Support/Claude/claude-code-sessions/` whose `cliSessionId` is that
  id. A session with no record (one pinned from a terminal, say) is called by the start of
  its id.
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
{"enabled": true, "menu_bar": true, "shortcut": true, "show": "focused",
 "surface": "window", "only_when_active": true, "size_scale": 0.6, "lens_reach": 4,
 "tunables": {"TOKEN_REACH": 0.45},
 "fps": 60, "alpha": [0.012, 0.06], "max_holes": 6}
```

- `enabled` is the switch. `menu_bar: false` takes the icon out of the menu bar and
  `shortcut: false` gives Control-Option-Command-B back; `scripts/switch.py overlay on|off`
  works either way.
- `show` is `"focused"` (a hole for the session in view only) or `"all"` (one for every
  running session).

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

With `"show": "all"`, a second session gets the top-left corner and their fields add up; a
third shares the first one's corner. To see what the helper is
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
  and saves its position; the switch from `scripts/switch.py overlay off`, from the
  shortcut and from the settings file, and that it is remembered; the menu's list of
  sessions against three real ones (with `--menu-test`, which prints the menu); that the
  session marked in view is the one the app's records say was focused last; that a build
  signed with the fixed certificate keeps its Screen Recording permission (two rebuilds
  with different binaries, each restarted under launchd and not refused).
- **Not checked:** the menu bar icon and its menu with a real pointer; the title at the top
  of the hover legend; the hole changing hands on screen as the session in view changes; the hole over the real Claude window (the window tests used whichever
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

`demo` and `set` send made-up values, so they show every read-out without waiting for a
session to produce it. This clip was made the same way:

![Made-up values: the disk waking up, a rebuild flare, and the cache warming back](docs/demo.gif)

`show` is the one that reads a real session. [A real session](#a-real-session) has its
output for the conversation described there.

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
looks warm once cache health falls below about half. In the [real session](#a-real-session)
that meant a healthy 0.91 looked the same as 1.0, and amber showed only for the few calls
after each rebuild. Lower `DISK_TEMP`, or raise `HEAT_COLD_K`, if you want smaller cache
misses to show.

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
| `docs/` | The pictures on this page, and `PORTING.md`, the brief for porting to other harnesses |
| `tests/` | `python3 -m unittest discover -s tests` |

## Credits and licence

- The shader is a fork of [ghostty-blackhole](https://github.com/s0xDk/ghostty-blackhole) by
  s13k (MIT, `shader/LICENSE.ghostty-blackhole`), itself after Eric Bruneton's
  [black hole shader](https://ebruneton.github.io/black_hole_shader/). The geodesic tracing,
  the lensing and the cursor-colour channel are all upstream's work.
- The numbers come from [Tokenograph](https://github.com/AI-et-al/Tokenograph).

MIT. See `LICENSE`.
