# Working on Kontor

Read [README.md](README.md) first for how the game is played and tested. If you are testing as a first-time player, stop there and play.

## How the code is arranged

| Path | What it holds |
| --- | --- |
| `scripts/sim/` | The world, markets, houses, letters and campaign. It never touches the screen. |
| `scripts/ui/` | The screens. `view_model.gd` decides what they say. |
| `data/` | Cities, routes, goods, letters, scripted events and endings |
| `tests/` | Headless tests |
| `docs/` | The web version, built by the owner |

## Rules

- `scripts/sim/events.gd` is the only source of chance. A seed must always give the same world.
- Goods are conserved. Any new flow must leave `world.conservation_residual()` at zero.
- Every answer to a letter must gain on one ledger and lose on another.
- The keys a letter may use are listed at the top of `scripts/sim/dilemmas.gd`.
- Never widen a balance gate to make it pass.
- The license is changed by the owner.
- Some comments cite design documents (ROADMAP, DESIGN and others) that aren't in this repository. Ask in an issue if you need what one says.
- Leave `docs/` out of pull requests. The owner rebuilds it after merging.
- Add no analytics, accounts or network calls.
- Use only characters that the default font or `fonts/` can draw. A browser has no other fonts to borrow from, so anything else shows as an empty box.

## Before you submit

Run the tests listed in the README and report the results. If you changed a screen, open it in Godot and look at it.
