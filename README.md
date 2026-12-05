# yHexEmpire_Qwen4

A small turn-based **4X** strategy game (e**X**plore, e**X**pand, e**X**ploit,
e**X**terminate) built with **Godot 4.7 / GDScript**, driven and verified through
the **Godot MCP Toolkit** addon. The world is a hexagonal map stored in a
**cube coordinate system**.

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
| `WASD` / arrows | Pan the camera |
| Mouse wheel | Zoom |
| `F` | Found a city with the selected settler |
| `Space` | End turn |
| `Y` / `G` | Toggle yield labels / hex grid |
| `N` | Generate a new world |

### The four X's

* **Explore** - fog of war with three states (unseen / explored / visible).
  Scouts see 4 hexes, cities 3, other units 2. Scouted enemy cities stay in memory.
* **Expand** - settlers found cities; a city claims the hexes within radius 2 and
  works up to 4 of them (its own hex plus the three richest neighbours).
* **Exploit** - terrain and resources (berries, wheat, timber, iron, silver, gems,
  fish) produce food / production / gold. Food grows the city, hammers build units,
  gold buys units instantly at double price.
* **Exterminate** - warriors, spearmen and scouts fight with terrain defence bonuses
  and counter-attacks; cities have walls and can be stormed and captured.

A game ends when one empire is the last one standing, or after `Game.MAX_TURNS`
(150) when the highest score wins.

## Layout

```
project.godot            main scene + window settings
scenes/main.tscn         root Node2D with scripts/main.gd attached
scripts/hex_util.gd      cube-coordinate maths: neighbours, distance, rounding,
                         pixel conversion, area/ring queries
scripts/game_data.gd     static tables: terrain, yields, resources, unit stats
scripts/tile.gd          one hex: terrain, resource, borders, yields
scripts/unit.gd          unit state (hp, movement points)
scripts/city.gd          city state (population, food, production)
scripts/player.gd        empire state (gold, fog, scouted city memory)
scripts/game.gd          the rules engine: map generation, pathfinding, combat,
                         economy, victory, and the rival AI
scripts/main.gd          the view: canvas drawing, mouse/keyboard input, HUD
tests/smoke.gd           headless test: hex maths, 200-turn games, mechanics
```

`Game` is pure logic with no nodes, so it runs headless:

```sh
godot --headless --path . -s res://tests/smoke.gd
```

The suite plays four full games against the AI and checks the invariants the
renderer relies on (units never stand on water or stack, cube coordinates always
satisfy `q + r + s = 0`, pixel/hex round-trips are lossless), plus targeted
checks of each 4X mechanic: fog reveal, city founding and borders, city income
and production completion, combat damage, and city capture.

## MCP workflow

Everything above was built through the Godot MCP Toolkit: `scene_create` for
`scenes/main.tscn`, `node_set_script` + `editor_save_scene` to wire up the root,
`script_check` for GDScript diagnostics, `game_start` to launch the playtest,
`execute_code` / `input_simulate` (including world-space clicks) to drive the
running game, and `runtime_screenshot` to inspect the result.
