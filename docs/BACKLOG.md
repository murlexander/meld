# Meld backlog

Meld turns a folder of photographs and textures into many abstract images, then helps narrow them to a few painting references. Meld is a personal tool for Alex; there are no plans to distribute it. The core loop is generate, cull, vary, refine and export. Each direction below should make that loop faster or its results more useful to a painter.

## 0.7, December 2026

- Recipe cards: each exported PNG has a JSON file beside it, and Open Recipe turns cards back into editable picks.
- Exports at 4800 pixels that read the original photographs again, and say when they enlarge them.

## 0.6, October 2026

- Picks stay when a new set is generated. Preview numbers are unique for the session.
- Variations: 12 relatives of any preview, including its adjustments, without decoding sources again.
- Photos-style grid with keyboard culling (arrows, Return, F/D, V) and previous/next in refinement.
- Values and Notan views, palette swatches with hex copy, palettes on contact sheets.
- Copy Image and drag-out at 2400 pixels; grid thumbnail sizes (⌘+ / ⌘−).
- About 2.7× faster generation and export through parallel decoding, rendering and PNG encoding, at a lower memory peak.

## Next

1. **Variation focus.** Let a variation row vary one thing: composition, colour, or pattern.
2. **New styles.** Halftone, gradient map, slit-scan and mosaic families, each tested for distinct output like the existing six.

## Decisions for Alex

- **Session recovery.** Meld is export-only by design, with no save prompt. Automatic recovery of the last session, with no documents and no prompt, would remove the main remaining way to lose picks. Worth doing?
- **Louppe bridge.** Use Louppe's Yes items as Meld material, and send Meld exports back into the Louppe archive. This is the "broader archive" direction in the README; it needs a shared file convention before code.

- **Original photographs for 2400-pixel exports.** A 2400-pixel export uses the working copies, at a median of 0.27 photograph pixels per exported pixel. Reading 40-megapixel originals again would raise that to 0.87, about three times the detail. It would also take about a second per picture instead of 0.1, need the photographs to still be in place, and make exports sharper than the 100% view. Worth it?

## Not planned

- Brush painting, masks and selection tools. Meld generates references, and the painting happens elsewhere.
- Signed, notarised or public builds: Meld stays a local, ad hoc signed app.
