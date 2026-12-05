# yHexEmpire_Qwen4

A small turn-based **4X** strategy game (e**X**plore, e**X**pand, e**X**ploit,
e**X**terminate) built with **Godot 4.7 / GDScript**, driven and verified through
the **Godot MCP Toolkit** addon. The world is a hexagonal map stored in a
**cube coordinate system**, and every tunable game asset lives in a **YAML**
file read and written by a hand-rolled YAML subset parser.

![hex map](icon.svg)

## Playing

Run the game (F5 in the editor, or):

```sh
godot --path .
```

The test session is launched on the second monitor (DP-4) under Hyprland:

```sh
godot --path . &
A=$(hyprctl clients -j | jq -r '.[] | select(.class=="yHexEmpire_Qwen4") | .address')
hyprctl dispatch "hl.dsp.window.resize({window='address:' + '$A' + ', x=1900, y=1060'})"
hyprctl dispatch "hl.dsp.window.move({window='address:' + '$A' + ', x=1370, y=10'})"
```

(DP-4 sits at x=1366 on this Hyprland setup, next to the laptop panel eDP-1.)

### Controls

| Input | Action |
| --- | --- |
| Left click a unit | Select it (yellow hexes = reachable, red hex = attack range) |
| Left click a hex | Move there, or attack if an enemy is on it |
| Left click a city | Open its production menu (train with hammers or buy with gold) |
| Right click / `Esc` | Clear selection |
| `WASD` / arrows | Push the map (inverted pan: `W` slides the map up) |
| Mouse wheel | Zoom |
| `F` | Found a city with the selected settler |
| `Space` / `Enter` / keypad `Enter` | End turn |
| `Y` / `G` | Toggle yield labels / hex grid |
| `T` | Open the technology panel and pick research |
| `Save` / `Open` | Write or read the world as `.heb` (binary) or `.hea` (YAML) |
| Shift-click, or `P` | Plan a multi-turn route to a hex instead of moving |
| `N` | Generate a new world |

The keyboard always reaches the map: no HUD control takes focus, so a button
that was just clicked (Save, say) cannot swallow the next `Space`.

### The four X's

* **Explore** - fog of war with three states (unseen / explored / visible).
  Scouts see 4 hexes, cities 3, other units 2. Scouted enemy cities stay in memory.
* **Expand** - settlers found cities; a city claims the hexes within radius 2 and
  works up to 4 of them (its own hex plus the three richest neighbours).
* **Exploit** - terrain and resources (berries, wheat, timber, iron, silver, gems,
  fish) produce food / production / gold / science. Food grows the city, hammers
  build units, gold buys units instantly at double price, science funds research.
* **Technology** - a seven-node tree (assets/techs.yaml) gates stronger units
  (spearman, crossbowman) and raises terrain yields everywhere the empire plays.
* **Exterminate** - warriors, spearmen and scouts fight with terrain defence bonuses
  and counter-attacks; cities have walls and can be stormed and captured.

A game ends when one empire is the last one standing, or after `Game.MAX_TURNS`
(150) when the highest score wins.

### Routing over several turns

Click a unit, then **shift-click** (or press `P` for plan mode and click) any hex
on the map. The game draws the shortest path there across as many turns as it
takes: one polyline per turn, bright for the turn being played and fading towards
cyan, a marker and a turn number on every hex the unit will camp on, and the
total at the destination.

```
Route: 3 turns, 6 hexes, 6 movement points
```

`Game.plan_path(unit, goal)` is the search behind it: a movement Dijkstra run once
per turn, the first turn using whatever movement the unit has left and later turns
its full allowance, marching towards the goal whenever the goal is out of reach.
Planning never mutates the game, and the route is recomputed after every move and
across the turn boundary, so a route planned on turn 7 is still on screen on
turn 8.

## Layout

```
project.godot            main scene + window settings
scenes/main.tscn         root Node2D with scripts/main.gd attached
assets/terrain.yaml      tiles: names, colours, yields, movement, defence
assets/resources.yaml    map improvements, their bonus yields and spawn weight
assets/units.yaml        unit roster, stats and technology prerequisites
assets/techs.yaml        technology tree: costs, prerequisites, unlocks, bonuses
assets/game.yaml         global rules, colours, city names, build order
scripts/yaml.gd          the YAML reader/writer (see below)
scripts/save_format.gd   saved games: .heb binary and .hea ASCII containers
scripts/hex_util.gd      cube-coordinate maths: neighbours, distance, rounding,
                         pixel conversion, area/ring queries
scripts/game_data.gd     loads and validates the YAML assets, typed accessors
scripts/tile.gd          one hex: terrain, resource, borders, yields
scripts/unit.gd          unit state (hp, movement points)
scripts/city.gd          city state (population, food, production)
scripts/player.gd        empire state (gold, science, techs, fog, scout memory)
scripts/game.gd          the rules engine: map generation, pathfinding, routing,
                         economy, research, victory, and the rival AI
scripts/main.gd          the view: canvas drawing, mouse/keyboard input, HUD
tests/yaml_test.gd       headless test: parser, writer, round trips, assets
tests/save_test.gd       headless test: .heb/.hea round trips, corrupt files
tests/plan_test.gd       headless test: multi-turn route planning
tests/ui_test.gd         headless test: shortcuts and HUD keyboard focus
tests/smoke.gd           headless test: hex maths, 150-turn games, mechanics
```

## YAML assets

`scripts/yaml.gd` implements the subset of YAML the game needs, with no
dependencies:

```gdscript
var terrain := Yaml.parse_file("res://assets/terrain.yaml")   # Dictionary
var ok := Yaml.dump(terrain, "user://terrain_copy.yaml")      # writer
var text := Yaml.stringify(value)                             # to a String
```

Reading covers block mappings and sequences, `- key: value` items that open a
nested mapping, flow collections (`[1, 2, 3]`, `{a: 1}`), ints, floats, booleans,
`null`, quoted strings and `#` comments. `try_parse()` / `try_parse_file()`
return `{ok, value, error, line}` instead of printing, so a broken asset file is
reported rather than fatal.

Writing emits the same subset back, with short scalar lists as flow lists and
strings quoted only when they would otherwise read back as numbers or booleans -
so `parse(stringify(parse(text))) == parse(text)` holds for every asset file,
which the test suite asserts. `GameData.dump_assets("dir")` exports the whole
loaded database to `user://` as a round-trip check and as a starting point for
modding.

Assets are loaded once, lazily, by `GameData.ensure_loaded()` and validated:
unknown terrain references, missing keys, and prerequisites that point at
nonexistent units or technologies are reported on load.

## Saving and loading

`Save/Open` in the action bar writes or reads a whole world through a file
dialog rooted at `user://saves` (`~/.local/share/godot/app_userdata/
yHexEmpire_Qwen4/saves` on Linux). Two containers, one tree:

| | `.heb` | `.hea` |
|---|---|---|
| name | Hex Empire Binary | Hex Empire ASCII |
| encoding | compact typed fields, little-endian | the same tree as YAML |
| a 397-hex world | ~16 KB | ~38 KB |
| good for | loading, shipping | diffing, review, hand edits |

Both are produced from `Game.snapshot()`, a plain Dictionary of ints, Strings,
Dictionaries and Arrays, and `Game.restore()` takes that tree back. Because the
ASCII container is YAML, a `.hea` save can be opened in an editor and edited -
change a city's gold, move a unit, rename an empire - and loaded again.

`scripts/save_format.gd` owns the codecs and the file layout. The binary format
starts with the magic `HEB` and a version byte, then the state block (turn, map
radius, seed, current player, winner, next id), followed by players, tiles,
units, cities and the log. Integers are little-endian, strings are a u32 length
plus UTF-8, and hexes are written as their three cube components so a save reads
the same on any machine.

Failures are reported, not fatal: a missing file, a wrong extension, a bad magic
number, an unknown version, a truncated file or YAML that is not a save all come
back as `{ok: false, text: "..."}`, and `Game.restore()` rejects a snapshot it
cannot use before touching the running game.

```gdscript
SaveFormat.save(game.snapshot(), "user://saves/turn_12.heb")   # or .hea
var loaded := SaveFormat.load_game("user://saves/turn_12.hea")
if loaded["ok"]:
	game.restore(loaded["snapshot"])
```

`Game` is pure logic with no nodes, so everything runs headless:

```sh
godot --headless --path . -s res://tests/yaml_test.gd   # reader/writer/assets
godot --headless --path . -s res://tests/save_test.gd   # save/load round trips
godot --headless --path . -s res://tests/plan_test.gd   # route planning
godot --headless --path . -s res://tests/ui_test.gd     # shortcuts, HUD focus
godot --headless --path . -s res://tests/smoke.gd       # hex maths + gameplay
```

`yaml_test.gd` covers the parser against a fixture with every construct it
claims to support, writer round trips, quoting edge cases, malformed input, the
shipped asset files, and the exporter.

`save_test.gd` round-trips a lived-in world through both containers, checks that
a restored game keeps playing (turn counter, fog, production, AI), and feeds it
truncated files, a wrong magic number, an unknown version, an unknown extension
and unrelated YAML.

`smoke.gd` plays four full games against the AI and checks the invariants the
renderer relies on (units never stand on water or stack, cube coordinates always
satisfy `q + r + s = 0`, pixel/hex round-trips are lossless), plus targeted
checks of each 4X mechanic: fog reveal, city founding and borders, city income
and production completion, combat damage, city capture, and the technology tree
(gated units, research completion, yield bonuses).

## MCP workflow

Everything above was built through the Godot MCP Toolkit: `scene_create` for
`scenes/main.tscn`, `node_set_script` + `editor_save_scene` to wire up the root,
`script_check` for GDScript diagnostics, `game_start` to launch the playtest,
`execute_code` / `input_simulate` (including world-space clicks) to drive the
running game, and `runtime_screenshot` to inspect the result.
