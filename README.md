# Kontor

Lead a merchant house in Lübeck from 1360 to the Peace of Stralsund in 1370. Your captains trade on their own. You answer the letters, hold a council each winter and decide which of your four ledgers to spend: coin, household, standing or rivals.

**Play it:** https://financeprofessormckee.github.io/Kontor/

A campaign runs for ten years. It runs in a browser on a computer. The screens are too wide for a phone. The first visit downloads about 10 MB.

This is a **beta**. The campaign is complete, but it needs players. [Tell me what you think](https://github.com/financeprofessormckee/Kontor/issues), above all where you were bored, confused or stuck.

## How to play

1. Choose **New house**, then a difficulty, then **Start house**. The seed decides the world, so the same seed gives the same campaign.
2. Choose **Open the season**. The ships sail until something needs you.
3. Answer letters. The arrows under each answer show which ledgers gain and which lose.
4. To take over a voyage, select a docked cog and give it a cargo and a destination.
5. At the lay-up in November, read the year's account and hold the winter council.

Prices from other ports are as old as the letter that brought them. The map shows the age of each. **How the year runs**, on the title screen, explains the rest.

## Your save

The game saves by itself at the lay-up and again when spring opens. Choose **Continue** on the title screen to return to the last of these. There is one save. Your browser holds the save, so clearing its site data erases it.

## Known problems

- Some weeks bring several letters and notices at once, and a busy year can stop you more often than it should.
- The Easy setting is harder to win than intended.

## Privacy

The game has no accounts, ads or analytics, and it sends nothing from your browser. GitHub hosts the page and receives the usual visitor information, such as your IP address.

## How it was made

The code was written with AI coding agents in [Godot](https://godotengine.org) 4.6. The league of cities owes a debt to *Hansa*, a teaching game proposed by David Friedman. A few symbols come from a subset of [DejaVu Sans](fonts/LICENSE-DejaVu.txt).

## Run it from the source

1. Install [Godot 4.6.2](https://godotengine.org/download/archive/4.6.2-stable/), the standard version.
2. Download or clone this repository.
3. Open `project.godot` in Godot and press F5.

The web version in `docs/` needs a web server and won't run if you open `index.html` from a folder.

## Tests

After the first import (`godot --headless --path . --editor --import`), run:

```
godot --headless --path . --script res://tests/run_all.gd
godot --headless --path . --script res://tests/ui/run_ui_smoke.gd
godot --headless --path . --script res://tests/balance/run_balance_gate.gd
```

The first reports 648 passed. `run_policy_gate.gd` and `run_campaign_gate.gd`, also in `tests/balance/`, take about ten minutes each and are needed only when rules or letters change.

## Contributing

Bug reports and playthrough notes are welcome as issues. Please open an issue before changing rules, balance or the save format. [AGENTS.md](AGENTS.md) explains how the code is arranged and what must stay true.

## Permissions

The game is free to play. See [LICENSE.md](LICENSE.md) for what you can share and what needs permission, and [THIRD_PARTY.md](THIRD_PARTY.md) for the software it includes.
