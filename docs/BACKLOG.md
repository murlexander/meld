# Meld backlog

Meld turns a folder of photographs and textures into many abstract images, then helps narrow them to a few painting references. Meld is a personal tool for Alex; there are no plans to distribute it. The core loop is generate, cull, vary, refine and export. Each direction below should make that loop faster or its results more useful to a painter.

## Live, on a branch, December 2026

- Play Live turns picks or a folder into one moving picture for a screen or a wall, played with a few keys and with sound.
- A performance can be saved, repeated and rendered as a video (`meld live`).

## 0.9, December 2026

- The interface is simpler: one bar for messages, an inspector with the tabs Adjust, Canvas and Layer, the choice between all previews and picks in the toolbar, and menus with the same words as the buttons.
- A new set keeps adjusted previews as well as picks. Start Fresh never replaces an older session that has either.
- An export says when it can't run, and exports the picture that was open when its panel was opened.
- VoiceOver and agents can use the whole window: controls have names, fixed identifiers and actions.
- A command line for agents makes, varies, adjusts and renders pictures without opening the app (`meld help`, [AGENTS.md](../AGENTS.md)).

## 0.8, December 2026

- Session recovery: Meld saves the session by itself and reopens with it after quitting, a crash or a force quit. There are no documents and no prompts.
- Restored pictures read their photographs when they are first used. A picture whose photograph is missing or changed stays, says why, and works again once the photograph is back.
- Start Fresh clears the session, and Bring Back Previous Session swaps the current and the previous one.

## 0.7, December 2026

- Recipe cards: each exported PNG has a JSON file beside it, and Open Recipe turns cards back into editable picks.
- Exports at 4800 pixels that read the original photographs again, and say when they enlarge them.
- Variation focus: a row of 12 that varies only the composition, the colour or the pattern.
- Three new styles: Halftone, Slits and Mosaic. Each set of 36 has two of each beside six of every earlier style, and any preview can get one of these structures in Refine.
- The gradient map family from the earlier plan was dropped. A gradient map is already a stage in about a quarter of ordinary previews, in every style, so a family of its own would look like existing previews. Halftone gives the flat two-colour look it was meant for.

## 0.6, October 2026

- Picks stay when a new set is generated. Preview numbers are unique for the session.
- Variations: 12 relatives of any preview, including its adjustments, without decoding the photos again.
- Photos-style grid with keyboard culling (arrows, Return, F/D, V) and previous/next in refinement.
- Values and Notan views, palette swatches with hex copy, palettes on contact sheets.
- Copy Image and drag-out at 2400 pixels; grid thumbnail sizes (⌘+ / ⌘−).
- About 2.7× faster generation and export through parallel decoding, rendering and PNG encoding, at a lower memory peak.

## Decisions for Alex

- **Is Meld a tool, or is its output a work?** Live is there to answer this. If the answer is a work, the next steps are a chosen order of pictures with their own lengths, and a title and end for a showing.
- **Wave in stills.** The Wave setting hardly does anything: Core Image reads the wave map in another way than the code expects, and moves the picture by a few pixels at most. Live shows how it was meant to look. Fixing it for stills would change every existing Flow recipe, so it needs a new renderer version. Worth it?
- **Louppe bridge.** Make Meld previews from Louppe's Yes items, and send Meld exports back into the Louppe archive. This is the "broader archive" direction in the README; it needs a shared file convention before code.
- **Original photographs for 2400-pixel exports.** A 2400-pixel export uses the working copies, at a median of 0.27 photograph pixels per exported pixel. Reading 40-megapixel originals again would raise that to 0.87, about three times the detail. It would also take about a second per picture instead of 0.1, need the photographs to still be in place, and make exports sharper than the 100% view. Worth it?

## Not planned

- Brush painting, masks and selection tools. Meld generates references, and the painting happens elsewhere.
- Signed, notarised or public builds: Meld stays a local, ad hoc signed app.
