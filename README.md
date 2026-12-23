# Meld

Meld is a small native macOS app that turns a folder of photographs and textures into abstract patterns and painting references. Generate a set, refine the promising images, and export your picks as PNGs.

Meld is an experimental side project next to [Louppe](https://github.com/murlexander/louppe-media-culler). It is a standalone app that works in one session at a time. It has no projects or documents, and it reopens with your last session.

Future updates may bring Meld and Louppe together in a broader archive for artwork and creative material. The current app does not do this.

## Current workflow

1. Choose a folder of photos, or drop one on the start screen. Pick square, portrait or landscape. RAW files and subfolders are included.
2. **Make 36 Previews** (⌘R). Each set has eight styles.
3. Browse like Photos: click to select, double-click or Return to refine, arrow keys to move. **F** adds a preview to your picks and **D** removes it, as in Louppe.
4. **Make 12 Variations** (V or ⌥⌘R) adds a row of 12 relatives of the selected preview, from close to bold, using photos already in memory. The arrow beside the button, or ⌥⌘1 to ⌥⌘3, varies only the composition, the colour or the pattern and keeps the rest.
5. Refine a preview. The inspector has three tabs. **Adjust** has distortion, pattern amount, colour and contrast. **Canvas** has the format, structure (halftone, slits or mosaic), distortion, colour with Recolour, mirror, blur and grain. **Layer** has the blend, mask and placement of one layer, and opens the layer sidebar. Step through previews with ⌘[ and ⌘]. Esc returns to the grid. Your edits stay with each preview.
6. Check composition with the **Values** and **Notan** views (⌘2, ⌘3), and copy the preview's palette as hex values.
7. **Export Picks** (⌘E) writes PNGs at 2400 or 4800 pixels on the longest side, with a contact sheet and palettes. 4800 pixels prints 41 cm wide at 300 dpi and reads the original photos again for more detail. Copy Image (⇧⌘C) or drag a preview into another app for a single 2400-pixel PNG.
8. Each exported PNG has a recipe card beside it, a small JSON file. **Open Recipe** (⇧⌘O) turns cards back into editable picks, as long as the original photos are unchanged. Cards include the full file paths of your photos, so delete the card before sharing a picture if that matters.

A new set keeps your picks and the previews you adjusted, in their own rows, and replaces the rest. You can choose the folder for the next set at any time without leaving the grid. Meld remembers the last folder and doesn’t scan it at startup.

Meld saves the session by itself and reopens with it after you quit, or after a crash or force quit. Your picks return with their edits, numbers and rows, and so do the previews you adjusted and the newest 200 others. Meld reads the photos again when you first open, vary, copy or export a restored picture. If a photo is missing, changed or on a drive that isn't connected, the picture stays with a warning sign, and it works again once the original photo is back. If you moved your photos, choose their new folder.

**Start Fresh** in the File menu clears everything and keeps the session as the previous one. **Bring Back Previous Session** swaps the two. If you start fresh again, the older session goes to a `Set aside` folder, described below, if it has picks or previews you adjusted. Otherwise it is replaced.

The saved session holds small previews and the file paths of your photos, never the photos themselves. It is in `~/Library/Application Support/studio.meld.draft` and takes about 2 MB for a set of 36. Next to it, folders named `Set aside` with a date hold older sessions with picks or adjusted previews, and sessions that Meld couldn't read. Meld never deletes these folders. To open one, quit Meld, move the `Session` folder somewhere else and put the `Set aside` folder in its place, renamed `Session`.

Double-click a slider to return it to the value the preview was made with. **Reset to Original** does that for the whole preview, and undo brings your edits back.

Meld generates abstract art ideas for painting. Every group of six previews shows five styles: Flow, Vortex, Blocks, Detail, and mirrored Tiles. The sixth preview takes turns between Halftone (large dots or lines in two inks from the photos), Slits (strips that slide along each other) and Mosaic (flat, irregular cells). Every photo is placed full-bleed as a rotated and often strongly zoomed crop that never shows its edges. Colours are sampled from the source images. Each preview adds a few independent stages that simplify it into colour and shape: mirror symmetry or stretch, double exposures and soft fades between photos, a gradient map, palette swap or value bands, and motion or zoom blur. A set mixes quiet and bold previews and never repeats a combination. Meld starts showing previews while it gathers the remaining material. RAW files use the macOS decoder. Meld works on smaller previews and keeps the developed images for export. Embedded camera previews are a fallback when native development is unavailable.

The interface uses native macOS controls, Liquid Glass on macOS 26 or later, and a teal accent. Image processing runs locally; original source files are not modified.

## Live

**Play Live** (⌘L) turns your picks into one moving picture that fills the screen. Without picks it plays the whole folder. If a second display or a projector is connected, it opens there. A picture lasts about half a minute and soaks into the next one. Some come quickly and go, and others stay for a minute and only drift. It goes on until you end it. If a drive with your photos is disconnected, Live goes on with the photos it still has and uses the others again when they are back.

No controls are on the screen unless the pointer moves. The keys work all the time:

| Key | |
| --- | --- |
| → or N | Next picture |
| Space | Hold this picture, which keeps drifting, and go on |
| ↑ and ↓ | Wilder and calmer |
| P | Another palette from the photos on screen |
| B | Fade to black and back |
| S | Sound on and off |
| F | Full screen on and off |
| ⌘S | Save the performance |
| Esc | End |

Live can follow sound. Choose the microphone or a music file in its Sound menu. Low notes swell and twist the picture, the middle moves the flow, high notes brighten the colour, and loudness sets the pace. Sound is off when Live starts, and macOS asks before Meld first uses the microphone. Meld never stores the sound, only how loud it was.

A saved performance is a small file with the seed, the settings, the keys you pressed and what Live heard. `./meld live "<file>"` plays it again, and with `--render` it becomes a video in any size, up to a ProRes master. It contains the file paths of your photos. If you end Live without saving, Meld keeps the performance in `~/Library/Application Support/Meld Live` and tells you. The last ten are there.

Live limits flashing. The whole picture brightens only slowly. Where many small parts of it flicker at once, each of them may become clearly lighter or redder only about twice a second. Measured at the wildest setting with a new picture every second, at most 6% of any ten-degree field of view flashed more than three times in a second. The usual limit is 25%. This is a measurement and not a promise for people who are sensitive to flashing light. [Verification](docs/VERIFICATION.md) has the numbers.

If Reduce Motion is on in System Settings, Live moves at about a third of the speed and changes less often.

## Command line

Agents can use Meld without opening it. `./meld make <folder> --out <new folder>` makes a set with a numbered contact sheet, and other commands vary, adjust and render its pictures. `./meld live <folder> --render film.mp4` makes a video. No window opens, and your session stays as it is. Every picture has a recipe card, which you can open in the app. Run `./meld help` for everything, or see [AGENTS.md](AGENTS.md).

Planned work is in the [backlog](docs/BACKLOG.md).

## Build

Requires an Apple Silicon Mac running macOS 14 or later. Building requires Apple command-line developer tools with a macOS 26 or newer SDK.

```sh
zsh build.sh
open Meld.app
```

There is no packaged release yet. Build, test, and format details are in [Development](docs/DEVELOPMENT.md).

No open-source license is included.
