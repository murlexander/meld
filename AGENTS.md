# Meld for agents

Meld is a native macOS app that makes abstract pictures from a folder of photographs, as references for painting. It belongs to one person, who may have it open while you work.

## Never open the app

Don't run `open Meld.app` or the executable without a command. That shows a window, takes the focus and uses the owner's real session in `~/Library/Application Support/studio.meld.draft`. Never read or change that folder either. The commands and test modes below keep out of the session and never take the focus.

## Work in the open window

Use the commands below for everything they can do. Touch the app's window only for what they can't, such as the owner's own picks, layers and session, and only when the owner asks for it. The controls have names and fixed identifiers in the accessibility tree. The list is under "Accessibility and agents" in `docs/DEVELOPMENT.md`, so you need no coordinates.

## Make pictures

`./meld` runs the installed app's command line. To use a build instead, set `MELD_APP`:

```sh
MELD_APP=./Meld.app ./meld help
```

`meld help` is complete: options, ranges, output fields, exit codes and the settings in a recipe. The usual way:

```sh
./meld make <folder of photographs> --out /tmp/set
# Look at /tmp/set/contact-sheet.png and choose by number.
./meld vary /tmp/set/07-*.recipe.json --out /tmp/vary-7
./meld adjust /tmp/set/07-*.recipe.json --out /tmp/calmer-7 --distortion 50
./meld render /tmp/set/{07,22}-*.recipe.json --out /tmp/final --size 4800
```

- Standard output is one JSON object. Exit code 3 means that pictures were made but something was skipped, so read `problems`.
- `--out` must be a new or empty folder outside the photographs.
- Recipes contain full file paths. Check them before sharing one.
- The owner opens a result in the app with File > Open Recipe.

## Make videos

```sh
./meld live <folder, recipes or performance.json> --render /tmp/film.mp4 --seconds 40 --size 1080p --seed 26
# Look at /tmp/film.frames.png: twelve frames with their times.
```

Always give `--render`. Without it, `meld live` opens a window that fills the owner's screen, and `--sound microphone` can bring up a permission question. Do that only when the owner asks. To choose a seed, render several at `--size 640x360 --fps 24`, which takes a few seconds each, and compare their frames. The same seed gives the same film at any size with the same proportions.

## Change Meld

```sh
zsh build.sh   # builds and signs Meld.app in this folder
./Meld.app/Contents/MacOS/Meld --self-test /private/tmp/meld-checks   # about a minute
```

- The output folder of the self-test must be under `/private/tmp` and new each time, because files from an earlier run make a check fail. The test needs the graphics system, so run it from a normal terminal, and never two full ones at once. `MELD_SUITES` runs parts of it, which can go side by side.
- To look at the interface, use `--ui-snapshot`. It photographs a window that stays behind all others, and needs the Screen Recording permission. For timing, use `--benchmark`, `--ui-benchmark` and `--live-benchmark`. All are described in `docs/DEVELOPMENT.md`.
- Don't install a build over the owner's app unless asked.
- The default for a change is no test. Add one only when a break would go unnoticed and cost the owner something. The few there are protect the photographs, sessions, recipes, exports and the limit on flashing in Live.
- Tests give `SessionStore` a folder of their own. Only the normal launch uses `SessionStore.standard`.
- Don't rename an accessibility identifier. Add new controls to the list in `docs/DEVELOPMENT.md`.
- If an existing recipe would render differently, raise `RecipeCard.currentRenderer`.
- A new recipe setting needs a default, a range in `RecipeCard.usable` and a line in `Sources/CommandHelp.swift`.

## Where things are

- `README.md`: what the app does, for its owner
- `docs/DEVELOPMENT.md`: how it works and why, including sessions, recipes, exports and tests
- `docs/BACKLOG.md`: versions, open decisions and what is not planned
- `docs/VERIFICATION.md`: what was checked for each version
- `Sources/Live*.swift`: Live. `LiveShow.swift` decides what happens, `LiveShaders.swift` draws it, and nothing else in Meld depends on them.
- `Sources/Command*.swift`: the command line. `Generation.swift` makes recipes, `Renderer.swift` draws them, and `Model.swift` is the app's state.
