# Verification

## Live, on the branch `live`, 23 December 2026

Live is not in a release yet. All measurements are from an M2 Pro that was also busy with other work (load average 9 to 24).

**Why Live has its own renderer.** Core Image needed these times for one finished picture, in milliseconds, under heavy load.

| Size | Median | 99th percentile |
| --- | ---: | ---: |
| 1920 × 1080 | 7.5 | 25.1 |
| 2560 × 1440 | 11.2 | 30.7 |
| 2560 × 1440, Flow | 22.9 | 36.1 |
| 3840 × 2160 | 23.2 | 55.5 |

A frame at 60 per second has 16.7 ms, and a change between two pictures would need two of them.

**Frame times of the Metal renderer.** `--live-benchmark` with 8 seconds per line, 480 frames, paced at 60 per second. The times are for the whole frame, from the start of the work to the end of the drawing.

| Size | Median | 99th percentile | Frames over 16.7 ms |
| --- | ---: | ---: | ---: |
| 1920 × 1080 | 5.34 | 11.73 | 0 of 480 |
| 2560 × 1440 | 8.68 | 12.98 | 0 of 480 |
| 3024 × 1964 | 8.32 | 10.87 | 1 of 480 |
| 3840 × 2160 | 11.53 | 14.57 | 1 of 480 |

**An hour.** `--live-benchmark <folder> --soak 3600` plays an hour at 1080p with nine photographs, faster than real time and with ten of the 60 frames a second drawn. It showed 329 pictures and passed over none, with no problems. Each picture was on for 3 to 20 seconds. Memory was 164 MB at the start, 193 MB after a quarter of an hour, 214 MB at the end and 226 MB at its peak. This hour has no window. Driving the real window in the self-test used to add about 2.5 GB, because no frame was let go before the next event. Now it adds about 130 MB.

**Flashes.** `--live-benchmark <folder> --flashes 16` plays the worst case at 60 frames a second: the wildest setting, Next every second, and either silence or three beats a second. It counts general and saturated red flashes in the finished frames, as WCAG 2.2 defines them, in squares of 1/160 of the width. The number is the largest share of any field of ten degrees that flashed more than three times within one second. A field is a third of the picture each way, and the usual limit is 25%. Each cell shows general flashes and then red ones, in percent.

| Seed | Before, silent | After, silent | Before, beat | After, beat |
| --- | ---: | ---: | ---: | ---: |
| 1 | 98.6 / 0.0 | 1.3 / 0.0 | 99.4 / 4.1 | 0.9 / 0.1 |
| 2 | 100.0 / 0.0 | 0.6 / 1.8 | 100.0 / 0.1 | 0.7 / 2.8 |
| 3 | 77.5 / 0.0 | 0.5 / 0.1 | 76.2 / 0.9 | 0.4 / 1.2 |
| 4 | 99.8 / 0.0 | 0.8 / 0.0 | 98.3 / 0.0 | 1.0 / 0.0 |
| 5 | 95.0 / 3.6 | 1.7 / 0.0 | 95.7 / 9.0 | 0.9 / 1.1 |
| 6 | 100.0 / 0.3 | 0.2 / 0.1 | 100.0 / 0.6 | 0.5 / 1.5 |
| 7 | 99.7 / 10.7 | 0.5 / 0.0 | 99.9 / 22.8 | 0.7 / 0.0 |
| 8 | 99.5 / 2.3 | 0.6 / 0.1 | 99.2 / 5.3 | 0.8 / 0.3 |
| 9 | 79.2 / 0.0 | 0.5 / 0.0 | 81.1 / 0.6 | 0.9 / 0.2 |
| 10 | 70.1 / 0.1 | 0.3 / 0.0 | 62.5 / 0.3 | 1.3 / 0.0 |
| 11 | 93.7 / 4.3 | 0.8 / 0.0 | 91.6 / 3.3 | 0.5 / 0.5 |
| 12 | 83.7 / 23.6 | 1.8 / 0.2 | 89.5 / 87.9 | 1.1 / 0.3 |

In all 56 runs after the change, with seeds 1 to 20 of ten paintings and seeds 1 to 8 of nine water photographs, the largest share was 2.8% for general flashes and 2.8% for red. In square fields of a third, a half and all of the height it stayed below 4.4%. Twenty seeds of the self-test's own photographs, which are hard patterns, reached 3.6% in 40 more runs, and 5.4% in the squares. With Black and Palette pressed as well, and a sound that beats 7.5 times a second, the self-test measured 4.7%. The finished clips have 0.1%, 0.1% and, with music at 60, 1.7%. An independent review measured 33% and 54% before the change, with larger squares. Smaller squares give larger numbers: at 1/320 of the width, which is less than the 0.1 degrees that WCAG leaves out as fine pattern, up to 57% of a field still flickers. Pictures were 640 × 360, other photographs can give other numbers, and none of this says that Live is safe for anyone.

**Checks.** The 826 checks of 0.9 and 119 for Live passed on the release build, in seven parts. The checks for Live cover the sound analysis, a stalled and a replaced microphone, the same seed giving the same frames, saved performances of both formats, lost photographs that come back, a slow drive, the likeness to Meld's own renderer in 16 recipes, tempo, cuts between recipes of six layers, flashes, memory over 89 pictures, the keys, a drawing failure, paused music, and the command with its videos, mistakes and Control-C. With the old way of making room for sheets put back, one frame changed by 17.5% more than the frames beside it. Now it is 0.5%. When a drive hung after two pictures, the video used to go on to 14 where the window had stayed with 2. Now it waits too.

**The faults of the first version.** An independent review found them, and the same commands were run with the old build and the new one.

| | Before | After |
| --- | --- | --- |
| Control-C before the first still | crash, exit 133, a hidden folder is left | exit 3 with JSON, nothing left |
| Mono sound at 8, 11.025, 16 and 22.05 kHz | exit 1, no video | AAC at 48 or 44.1 kHz |
| A link that leads nowhere as the target | the finished video is thrown away | refused before drawing |
| White symbols over a white picture | 2.3 : 1, measured by the review | 9.7 : 1, text and symbols |

**Not checked.** Nobody has played Live in full screen on a real display, so the frame times come from drawing without a window. The real microphone, music heard through the speakers, a second display or projector, a drive that is really unplugged, VoiceOver and the Reduce Motion setting of macOS were not tried. Tests stand in for the microphone and the drive. A disk that fills while the video is being encoded still loses that video, and Meld says so.

## Version 0.9, 22 December 2026

All 826 rendering and session checks passed on the release build, in one run. The 0.8 code passed 651. 129 of the new checks run the command line.

**Interface.** `--ui-snapshot` photographed the real window in 64 states, light and dark, and every picture was looked at. With every panel open the window still fits in 900 × 652 points. The self-test reads the names, identifiers and actions of the main controls from the real accessibility tree, and sends real key events for F, D and V.

**Review fixes.** An independent review found twelve faults. Most of the faults in behaviour were reproduced before they were fixed. Three small ones (Reset to Original, the missing “Updating…” and the silent stop while photos are read) were confirmed in the code only. The one that lost work, a second Start Fresh that replaced adjusted previews, has a check of its own. Clicks on a layer, its eye button and the start of a drag were simulated in a window that was never in front. Reordering starts the same way with and without the new click on a selected layer.

**A crash in the self-test.** One run of the session checks crashed, because a session store was released by its own last save. The app keeps its store until it quits, so this could only happen in tests. It is fixed, and the session checks have passed in every run since.

**Speed.** Main-thread time from two alternating runs of `--ui-benchmark` per build, medians in milliseconds.

| Action | 0.8 | 0.9 |
| --- | ---: | ---: |
| Slider tick | 6.9 | 6.5 |
| Next preview | 36 | 28 |
| Open a preview | 297 | 311 |
| Set of 36 | 281 | 311 |
| Back to the grid | 128 | 165 |
| Launch with 36 previews saved | 115 | 155 |

Most of the extra time in the grid comes from the choice between all previews and picks in the toolbar, which takes about 30 ms to build.

**Not checked.** VoiceOver itself was not run, so nobody has heard the announcements. No one has used this version by hand: a real mouse drag of a layer, the export panels and the active window's teal controls were not tried. The optional RAW check was not run. The arrows beside Make 36 Previews and Make 12 Variations have no name for VoiceOver, because SwiftUI can't give them one.

## Version 0.8, 22 December 2026

All 651 rendering and session checks passed on the optimized build. The 0.7 code passed 472. The new checks cover session recovery. Each code commit was built and passed the self-test on its own. Source photos were only read, as copies.

**Alex's own session.** The self-test, both benchmarks and the snapshots ran in a sandbox that kills Meld if it opens the real session folder or its preferences file, and refuses its preferences. All finished. As a control, a process that opened the real session folder in the same sandbox was killed. The self-test starts one launch and its control in a sandbox of their own, which guards the test photos instead. After all runs the real session folder still did not exist and the preferences file was unchanged.

**Killed and quit.** Separate Meld processes are killed at four steps of a save (after one thumbnail, after all thumbnails, after the new file and after the rename) and at 12 random moments. The next launch always finds a complete session, either the old or the new one. Quitting during generation or export keeps the picks and the previews made so far.

**Start Fresh and swapping.** Meld is also killed at six steps of Start Fresh and five steps of Bring Back Previous Session. Both sessions were complete on disk every time, and the next launch opened one of them, or the empty start screen once Start Fresh had finished. An older session with picks that Start Fresh sets aside was put in place of the `Session` folder and opened completely.

**Full disk.** The checks simulate a disk that runs out during a save. The same code also ran on a real 12 MB APFS volume filled to three levels. With room for `session.json` but not for the new thumbnails, all 18 pictures and 8 picks were there after reopening. With no room for either, Meld said so and the last saved session stayed intact. No partial files were left. A session folder deleted while Meld runs is written again when Meld quits.

**Damage.** Broken, half-written, empty and newer session files are copied aside byte for byte, and Meld starts empty with one message. With one damaged picture, the others return. A damaged row or photograph entry loses no picture and no pick. 150 sessions with random damage loaded or were refused without a crash.

**Missing photos.** Moved, changed and unplugged photos leave the picture in place with a message that names the photo and the reason. The picture works again when the photo is back. An export writes the other picks and names the ones it left out. The warning marks go away after an export or a new source folder finds the photos. The unplugged drive is a path under `/Volumes` that doesn't exist, and the check posts the system's drive notification itself. No real drive was unplugged.

**Memory.** The footprint after every tenth of 60 restored picks, each with its own photo, stayed between 0.9 and 1.0 GB in a run of the session checks alone. Before the fix it grew to 1.8 GB, because the export kept every photo.

**Tests that can fail.** 29 parts of the feature, and then 26 parts of the fixes after review, were broken one at a time in a copy of the code, and the session checks failed for each. Six were missed at first. Four have checks now, and two breaks were corrected because they changed nothing a check could see. The message while refining has no check, only a snapshot. The changed-photo check exists before and after decoding, so both had to be removed to make a check fail.

**Unchanged output.** The 0.7 and 0.8 builds rendered the same seeds from a folder of Fuji JPEG and RAW files and a folder of JPEG files: every style at 480 and 2400 pixels, default and focused variations, a set of 36, and exports at 2400 and 4800 pixels with cards and contact sheets. All 514 results per folder were identical in three runs each. In an earlier run 0.7 differed from its own later runs in 2 and 4 of the 2400-pixel renders. 0.8 matched the later runs every time. After the review fixes the comparison was repeated with two runs of each build on both folders, all identical. Eight picks restored in another process, one of them edited, exported byte-identical PNGs at both sizes.

**Size and speed.** Measured on the same two folders.

| Saved session | On disk | Settings | Restored in | One change saved in |
| --- | ---: | ---: | ---: | ---: |
| 36 previews | 2.1 to 2.4 MB | 96 KB | 27 to 62 ms | 4 ms |
| 200 picks and 4 other previews | 15.4 to 15.7 MB | 556 KB | 82 to 137 ms | 17 to 24 ms |

Start Fresh keeps one earlier session, which can double this. Each `Set aside` folder adds the size of its session.

The time from creating the session to the first laid out window, offscreen, median of three runs: 31 ms in 0.7, 33 ms in 0.8 with nothing saved, 132 ms with 36 previews and 163 ms with 204. Opening a restored preview for the first time reads its photos, which took 332 to 584 ms with RAW files and 106 to 147 ms with JPEG files. After that it took about 40 ms.

`Meld --benchmark`, 0.7 and 0.8 run in turn, median of three rounds. Other work was running on the Mac, and single rounds of the same build differed by up to about 60%, so the differences are noise.

| Operation | Fuji 0.7 | Fuji 0.8 | JPEG 0.7 | JPEG 0.8 |
| --- | ---: | ---: | ---: | ---: |
| First preview | 1155 ms | 1419 ms | 155 ms | 141 ms |
| All 36 previews | 2911 ms | 3114 ms | 585 ms | 519 ms |
| Open a preview | 41 ms | 43 ms | 73 ms | 53 ms |
| Export one picture | 211 ms | 228 ms | 147 ms | 128 ms |
| Export 6 picks and contact sheet | 657 ms | 762 ms | 679 ms | 590 ms |
| 12 variations | 57 ms | 56 ms | 52 ms | 52 ms |
| Export 6 picks at 4800 pixels | 9391 ms | 9844 ms | 3956 ms | 3675 ms |
| Peak memory footprint | 3619 MB | 3444 MB | 2080 MB | 2074 MB |

The interface was checked with `--ui-snapshot` in light and dark: the restored grid, a missing photo and its message, a second copy of Meld, also while refining, and the start screen after Start Fresh. The File menu items can't be captured offscreen. A live window, the real menu, quitting from the Dock, and unplugging a real drive were not checked. On a memory card formatted as FAT, a time zone change can shift file dates, and Meld would then say the photos have changed.

## Version 0.7, 22 December 2026

All 472 rendering and session checks passed on the optimized build. The 0.6 code passed 341. The new checks cover recipe cards, 4800-pixel exports, focused variations, the three new styles, and the fixes from two reviews (below). Each code commit was built and passed the self-test on its own. Source files were only read.

**Unchanged output.** A build of the 0.6 code (ac12cbc) and the 0.7 build rendered the same seeds from both photo folders: the five core styles at 480 and 2400 pixels, and default variations. All 585 images from each folder were byte-identical and every recipe matched. Only the style mix of a set of 36 differs, because Halftone, Slits and Mosaic take two places each.

**4800-pixel exports.** No style left transparent or background pixels. An export differs from its preview by 0.2 to 5.8 of 255 on average, and fine lines have 2.5 times the contrast of an enlarged 2400-pixel export. Pictures reopened from their recipe cards exported with no difference. Renders above 2400 pixels need a 1024 MB Core Image memory target: smaller targets made some renders fail, and none of 700 failed at this one.

**New styles.** The table gives average differences out of 255. The self-test requires at least 8 from every other style and 2.5 from the same picture without the structure. Mosaic keeps the average colour of each area, so its second figure is low.

| Style | From the nearest other style | From the same picture without it | 480 against 2400 pixels |
| --- | ---: | ---: | ---: |
| Halftone | 40.5 | 37.0 | 6.1 |
| Slits | 43.7 | 36.7 | 2.1 |
| Mosaic | 21.2 | 3.0 | 0.6 |

**Focused variations.** The closest two pictures in a row differ by 5.9 for composition, 4.4 for colour and 4.6 for pattern. The self-test requires 3.0, 1.5 and 3.0. Pattern was 1.5 before its patterns were made plain. With real photos from both folders, the closest pair in a pattern row differed by at least 5.2 in every style.

**Fixes after review.** 21 of the fixes were undone one at a time in a copy of the code, and the self-test failed each time.

- Slits added by hand to other styles failed to render at 2400 pixels in 30 of 180 recipes, and a mosaic in 1 of 180. With a 256 MB memory target none of 540 failed.
- Damaged recipe cards that crashed or hung Meld are refused. 5,448 generated, varied and slider-extreme recipes pass the same range check.
- A pick that can't be rendered, a full disk, an existing recipe card and a repeated 2400-pixel fallback are each covered by a check.
- The parallel export check was unreliable: it compared a halftone with a render on another memory target, where some edge pixels differ. It now uses the export's own target.
- The second check of each photo's size and date, after decoding, has no test. A photo would have to change during the decode.

`Meld --benchmark` on the same Mac, 0.6 and 0.7 builds run in turn, before the review fixes. Each figure is the median of three rounds of three runs. Other work was running, and each run samples photos at random.

| Operation | Fuji 0.6 | Fuji 0.7 | Canada 0.6 | Canada 0.7 |
| --- | ---: | ---: | ---: | ---: |
| First preview | 350 ms | 337 ms | 135 ms | 131 ms |
| All 36 previews | 1597 ms | 1318 ms | 453 ms | 438 ms |
| Open a preview | 36 ms | 29 ms | 29 ms | 22 ms |
| Export one picture | 81 ms | 134 ms | 89 ms | 91 ms |
| Export 6 picks and contact sheet | 414 ms | 417 ms | 406 ms | 374 ms |
| 12 variations | 39 ms | 36 ms | 37 ms | 35 ms |
| Export 6 picks at 4800 pixels | none | 6358 ms | none | 2434 ms |
| Peak memory footprint | 1385 MB | 3284 MB | 944 MB | 2115 MB |

The two sets of 36 contain different styles, so their times don't compare the same work. Exporting one Fuji picture takes about 50 ms longer because Meld hashes each source photo for the recipe card. The higher peak comes from the 4800-pixel exports in the 0.7 benchmark. The highest peak in any benchmark was 3346 MB. After the review fixes, three more rounds peaked at 3283 to 3287 MB (Fuji) and 2112 to 2118 MB (Canada), with times within the usual variation.

The interface was checked with `--ui-snapshot`: the Variations menu button, the smallest window, colour variations, the export size menu, refinement and the structure controls (also in the smallest window), with dark versions of most. Some inspector labels are black in the dark snapshots. That comes from switching appearance offscreen, and a live window shows them correctly. The arrow menu's header and shortcuts and the Variations button's accessibility label were read from the offscreen window's controls. Dropping files on a live window, live pointer and menu interaction, the save panels, Liquid Glass and reopening a card on another Mac were not checked.

## Version 0.6, 30 October 2026

298 rendering and session checks passed on the merged optimized build: the 224 earlier checks, 20 for the concurrent pipeline (below) and 54 for the 0.6 workflow. Product checks cover kept picks across sets and unique numbering, grid order, keyboard selection across rows and clamped columns, F/D picks, hidden-selection recovery, previous/next in refinement (including with Picks shown and after unpicking the open preview), thumbnail sizes without touching saved preferences, Values and Notan studies that never change the artwork, palette extraction and hex values, variations (12 distinct, same recipe and shape, from refined adjustments, reproducible by seed, made with the source folder disconnected, cancellable), unique export names across rows, Copy Image on a private pasteboard, and drag-out files at 2400 pixels.

Merged build, `Meld --benchmark`, median of three runs, same Mac:

| Operation | Fuji JPEG + RAF | Canada JPEG |
| --- | ---: | ---: |
| First preview | 0.38 s | 0.20 s |
| All 36 previews | 1.73 s | 0.59 s |
| Export 6 picks and contact sheet | 0.62 s | 0.62 s |
| 12 variations | 0.05 s | 0.07 s |
| Peak memory footprint | 1.22 GB | 1.13 GB |

Baseline before both changes: 1.07 s, 4.75 s and 1.64 s on the Fuji folder at a 1.83 GB peak. Runs sample sources at random and other work on the Mac adds noise.

The interface was checked with `--ui-snapshot` in light and dark appearance: source selection, a grid with two rows, a variations row, refinement with palette and View control, and Notan. An independent code review found no high-severity issues; its seven medium/low findings (hidden selections driving commands, F/D/V with Caps Lock or a Russian layout, navigation resetting panels, scroll-to-selection, column counting with scrollers, Esc while renaming a layer, ⌘+ without Shift) were fixed. Live pointer, drag-and-drop into other apps, and menu interaction were not exercised; snapshots don't render Liquid Glass.

## Performance update, 30 October 2026

All 244 rendering and session checks passed on the optimized build, and 256 with the public Nikon NEF fixture (`MELD_RAW_FIXTURE`). The 224 earlier checks are unchanged; 20 new checks and waits cover the concurrent pipeline. Recipes, seeds, 480-pixel previews, 2400-pixel PNG exports, contact sheets, cancellation and late-callback guarantees are unchanged. Source files were only read.

Measured with `Meld --benchmark` on Apple M2 Pro / 16 GB, macOS 27.2. Each figure is the median of three processes × three runs, run interleaved with a build of the previous commit (fba8664). Peak footprint comes from `/usr/bin/time -l` on one run, measured three times. Each run samples sources at random, so individual runs vary, and other work on the Mac added noise.

September shoot (23 Fuji shots, 40 MP JPEG + RAF, 2.2 GB):

| Operation | Before | After |
| --- | ---: | ---: |
| First preview | 1.05 s | 0.37 s |
| All 36 previews | 3.63 s | 1.60 s |
| Open a preview | 51 ms | 36 ms |
| Export 6 picks and contact sheet | 1.51 s | 0.52 s |
| Peak memory footprint | 1.80–2.14 GB | 1.14–1.20 GB |

Canada previews (16 JPEGs):

| Operation | Before | After |
| --- | ---: | ---: |
| First preview | 0.30 s | 0.13 s |
| All 36 previews | 1.49 s | 0.45 s |
| Export 6 picks and contact sheet | 1.50 s | 0.53 s |

The first generation after launch is slower, because the first RAW development in a process costs about 0.55–0.6 s. Cold first runs on the Fuji folder took 0.46–0.77 s to the first preview and 1.6–2.0 s for all 36, versus 0.76–1.28 s and 2.6–3.9 s before.

Where the time went before: decoding was about 85% of generating 36 previews. A 40 MP JPEG takes about 150 ms to reach 2400 pixels; a RAF took 370–480 ms. Rendering a 480-pixel preview takes 3–20 ms, a 2400-pixel export 35–110 ms, and PNG compression about 180 ms per export. Everything ran one item at a time.

- **Mirrored tiles** made Core Image hold the whole mirrored cell at source resolution (up to 4800 × 3200, even for a 480-pixel preview). Twelve Tiles previews added 1.6 GB of footprint with the Fuji JPEGs and 2.8 GB with synthetic sources; other styles stayed flat. The cell is now scaled to its on-canvas size, in whole pixels, before mirroring and tiling. Placement is the same and Tiles previews render about 4× faster. Output differs only by resampling order (mean 3–5/255); preview and export renders were inspected side by side. A new check bounds the footprint of twelve tiled previews; the old renderer grew by 2.76 GB on the same check.
- **RAW development** ran under the 128 MB render-task memory target. Core Image then developed the RAW in tiles, taking about 2× longer and leaving a higher footprint (1.46 vs 0.99 GB after eight RAFs). The decoding context no longer has a target. Developed pixels are effectively unchanged (mean difference 0.002/255). Render contexts keep the 128 MB target. The first RAW development in a process adds a fixed ~600 MB, independent of concurrency.
- **Decoding** now runs three at a time, ahead of rendering (`Sources/Pipeline.swift`). The pool keeps sampled order: each group gets exactly the first 3, 5, 7… usable candidates, as a one-at-a-time decode would. No more than 12 decodes succeed, and unreadable files are counted as before.
- **Previews** render three at a time on the shared batch context and are delivered in number order. The first group of six still appears early, and the first result still clears the previous set.
- **Batch export** encodes up to four PNGs at a time with ImageIO (same bytes as `NSBitmapImageRep`), while their 2400-pixel renders take turns. The Flow displacement map is enlarged by Core Image instead of a CPU-side 2400-pixel copy (35 ms and 23 MB per export; mean difference about 1/255). Cancellation still stops new work and is checked before encoding and before writing.
- The export folder name sets `en_US_POSIX`, so a 12-hour clock setting no longer produces names like "5.34.34 PM".

New checks: ordered delivery and stopping of concurrent work; the ordered, bounded material pool with unreadable files; cancelled gathering; tiled-preview footprint; tile layout at both sizes; full-size wave map; progressive, numbered, distinct and balanced concurrent previews; parallel export identical to serial rendering (max one level per channel) in chosen order; mid-batch export cancellation with no late writes; and 24-hour folder names.

Tried and not kept:

- One RAW development at a time, with JPEGs alongside: slower in a controlled A/B over six fixed samples (cold all-36 median 1.77 s vs 1.18 s). Earlier slow outliers came from other load on the Mac.
- Four decode workers: no faster than three for all 36, slower first previews, and up to 90 MB more footprint. Two workers were slower.
- More preview renders at once: little effect on the Fuji folder, where decoding is the limit. Three beat one on the Canada folder (0.44 vs 0.53 s).
- Six exports at once: 0.43 s for 6 picks, but exporting all 36 picks peaked at 2.4–2.6 GB. Four at a time, with renders taking turns, exported 36 picks in 2.6–2.9 s at a 1.78–2.0 GB peak. The previous serial code took 8.7–8.9 s and peaked at 2.14–2.24 GB on the same workload.
- PNG row filters: none was faster than the default adaptive filter (174–235 ms vs 186 ms), and several made larger files.
- Decoding a smaller working copy first and the 2400-pixel copy later: RAW development costs about the same at 1000 pixels (~370 ms), and a later decode would reread sources after loading. That would break the guarantee that exports are independent of the source folder once loaded.
- A half-float working format for RAW development: no gain.

Profiling helpers and logs are in `/private/tmp/meld-perf-prof/`; the NEF fixture was downloaded to `/private/tmp/meld-perf-raw-fixture/` only. The GUI was not launched or installed.

## Performance update, 7 October 2026

236 rendering and session checks passed on the final local build, including the public Nikon NEF fixture and 40 additional checks/waits covering the performance changes. The original 196 checks continue to pass. Product code was built with the normal optimized arm64 build. The temporary signed bundle passes strict signature verification, and its executable hash matches the local `Meld.app`. Finder/iCloud can reattach metadata to the local app after a successful verification; the signed staging copy printed by `build.sh` stays outside that directory. The installed app and running session were not replaced or restarted.

- Recipes, originals, edits and undo share immutable decoded source images; there is no unbounded global cache or intermediate PNG compression during import. Full working images remain bounded to 2400 pixels for generation, 3200 for direct import. Reusable 1000-pixel sources serve the gallery and adjustment drafts; small sidebar thumbnails avoid repeated decoding in view bodies.
- The first group of six renders after three usable sources, then the pool grows to at most 12. All 36 previews, balanced styles, source preservation, corrupt input handling, failure preservation, stars, edits and contact sheets still pass. Each generation rescans the folder to include files added since selection.
- Continuous adjustment tests publish multiple previews during a gesture and settle to the latest pixels at 1000 pixels, or 2400 when magnified. Navigation resets Fit resolution and rejects results from previous refinement visits; comparison likewise rejects pending adjustment drafts.
- Single and batch exports use their own serial queue and renderer. Tests verify export snapshot accuracy while adjustments continue, cancellation, and contact sheets containing completed exports. Obsolete folder scans and material gathering now honour cancellation.
- Wide-gamut RGB colour and partial/transparent alpha survive preview resizing. RAW gallery rendering does not replace the developed export source, and RAW rendering/export remains valid after removing a temporary copy of its source file. Embedded camera previews remain a fallback, not a different-colour primary path.
- Core Image renders are materialized on their worker queues. Contexts use a 128 MB render-task memory target, disabled intermediate caching, and release batch/export caches after completion. Decoded source retention trades some memory for speed: measured whole-process peak footprints were about 1.37 GB for synthetic material and 1.71 GB for the repeated-NEF set, versus 1.25/1.45 GB before. The task memory target is not a total process cap. The uncapped faster implementation peaked near 2–2.7 GB in these runs and was not retained.

Bounded timings on Apple M2 Pro / 16 GB, macOS 27.0.1, optimized builds with normal graphics access and warm filesystem caches:

| Actual model operation | Before | After |
| --- | ---: | ---: |
| First preview, 12 synthetic 2400×1600 JPEGs | 3.36 s | 0.22 s |
| All 36 previews, synthetic | 8.22 s | 0.91 s |
| First preview, 12 paths to the public NEF | 3.57 s | 0.49 s |
| All 36 previews, NEF paths | 7.46 s | 1.67 s |
| Six PNGs and contact sheet, synthetic | 2.46 s | 1.79 s |
| Six PNGs and contact sheet, NEF paths | 1.85 s | 1.37 s |

The RAW workload uses twelve paths to the same public fixture, not twelve distinct cameras or photographs. Recipes in model runs are randomized; these are bounded observations, not universal speed guarantees. About 21 draft renders completed during each one-second continuous slider test, versus no preview updates during the earlier trailing debounce. Final image settling was approximately 128–208 ms. An isolated queue check found comparable preview latency with and without a simultaneous single-image export; the earlier implementation approximately doubled it.

Synthetic and RAW contact sheets were visually inspected. Desktop inspection was attempted again and still failed with ScreenCaptureKit error -3811, so a live pointer/keyboard walkthrough remains unverified. Native controls and layout are preserved. Profiling helpers, source fixtures, timings and test logs are confined to `/private/tmp/meld-performance-implementation/`; earlier baseline evidence remains in `/private/tmp/meld-perf-review.JDphAh/`.

The build script now verifies the staged signature and removes leftover Finder/resource-fork metadata from the generated local app copy. Finder/iCloud reattached metadata during verification, so this cleanup is not a persistent fix for cloud-managed directories. Use the signed staging copy printed by the build script when verifying or distributing the app.

## Automatic playground, version 0.5, 7 October 2026

196 rendering and session checks passed with the real Nikon NEF fixture enabled. The default session now goes from source folder to 36 previews, then to refining and exporting picks. The gallery occupies the main window. Refinement offers distortion, pattern amount, colour, and contrast; the existing layer workspace is available through More controls. The established native toolbar, teal accent, and floating zoom controls remain.

- A session starts at source selection without a sample canvas. The remembered source is not scanned until requested. Square, portrait, and landscape are available before generation.
- All 36 previews are distinct, with six of each composition style. Recursive folders, corrupt-file handling, unchanged source bytes, and a real Nikon NEF-only batch are covered.
- Each preview retains its own adjustments. Navigation starts a separate undo history; undo/redo also restores refinement sliders. Reset and comparison use the generated original.
- Picked PNGs export at 2400 pixels on the longest side. Their pixels match the stored adjustments. The exported contact sheet uses freshly rendered adjusted images, even when the gallery thumbnail is stale.
- Cancellation preserves the previous set before the first result, or retains completed previews afterward. Refinement waits until generation finishes or stops, preventing a replaced preview from remaining active.
- Empty or unavailable folders preserve the previous set. The session remains temporary: export picks before replacing the set or closing Meld.

Synthetic and real-RAW contact sheets and adjusted exports were visually inspected. Core Image checks require the normal macOS graphics services outside the terminal sandbox. The desktop inspection service returned ScreenCaptureKit error -3811 during this session, so a complete live pointer/keyboard walkthrough remains unverified.

Version 0.5 was installed in `~/Applications/Meld.app`. Its ad hoc signature verifies, and the installed executable hash matches the tested build. Version 0.4 is retained in `Reference/Backups/Meld-before-workflow-0.4.app`; installation did not quit the running session. Reopen Meld after exporting current work to use the new workflow.

The current live smoke pass, when desktop inspection is available:

1. Choose a folder; change format and generate 36 previews.
2. Star previews and filter picks. Open a preview, adjust all four controls, compare, reset, and undo.
3. Return to the gallery, open another preview, then reopen the edited one.
4. Export picks through the folder panel and inspect both PNGs and contact sheet.
5. Generate a new set, stop partway, and refine a completed preview.
6. Check More controls, inspector recovery, zoom, and light/dark appearance.

## Earlier verification, 6 October 2026

The earlier audit passed 139 rendering and session checks, including a real Nikon NEF fixture. After adopting option 5, the standard rendering and session suite was rerun successfully; the optional real-RAW fixture was not repeated for this layout change. Fixtures and generated output are not bundled or committed.

## Generator update, version 0.4

178 checks passed with the real Nikon NEF fixture enabled. The generated 24-image contact sheets were inspected for composition variety using both synthetic material and a RAW-only source folder.

- A batch generates 24 distinct previews, with four examples of each of the six styles. Trials retain their editable source layers and the current canvas shape.
- Creating trials leaves the working canvas, layer selection, revision, and undo history unchanged. Opening a trial restores its layers, disables comparison, selects an image layer, and supports one-step undo/redo.
- Favourite selection, 2400-pixel portrait exports, and a contact sheet of the exported selection were checked. Batch export creates a unique subfolder.
- Immediate cancellation preserves the previous batch and favourites. Midway cancellation retains completed trials and rejects late callbacks. Disconnecting a source cancels generation. Empty or unavailable folders retain the previous trials.
- Corrupt files are skipped, nested sources are included, and all source bytes remain unchanged. A single real NEF produced 24 different trials.
- Mirrored image tiling and deterministic recipe reproduction were checked. Noise cell geometry now stays consistent across preview and export resolutions; colour checks allow one channel value of raster rounding.

Core Image cannot render inside the current terminal sandbox. Checks were therefore run with access to the normal macOS graphics services. The preview-resolution check uses the size of its CGImage-backed NSImage: obtaining a display CGImage can resample it for Retina and report a different size.

The new review sheet preserves the main app layout and uses native controls. The desktop inspection service still returns ScreenCaptureKit errors, so a complete live pointer/keyboard walkthrough of the gallery and native export panel remains pending. SwiftUI ImageRenderer can show the sheet header and detail pane but omits its native scroll view; that partial snapshot was not treated as gallery verification.

The final desktop connection reported that the Mac was locked. The 0.4 app was installed and its signature and executable hash verified against the tested build. The previous installed app was retained in `Reference/Backups/`; this update did not quit the running Meld session.

| Requested behavior | Implementation and verification |
| --- | --- |
| Comfortable native controls and familiar left panel | Layers, source folder, patterns, and Surprise me remain in the sidebar; regular/large native controls and macOS 26 glass styles with older-system fallbacks. |
| Restrained teal accent | Adaptive teal for app actions and zoom; ordinary glass buttons are neutral. Native system selection styling can still follow macOS appearance. |
| Icon-only toolbar, separate undo/redo group | Native navigation sidebar and system toggle restored. Undo/redo, comparison, and far-right Export use native toolbar spacers. Approved Lab option 5 uses a native sidebar and inspector with automatic full-height material. No forced toolbar background or artwork extension; toolbar size remains regular. Comparison and inspector visibility share a group. |
| Export only; no saved projects | No Save command, document type, restoration of artwork, or save-on-close prompt. PNG export validated at 2400 pixels on the longest side. |
| Add images in Layers | Button beside the Layers heading; image-import model tested. |
| Recoverable right controls (updated request) | Native inspector opens visible. A writable presentation binding connects divider collapse and the toolbar Show controls / Hide controls toggle. |
| Drag layers; remove action strip | Native List reordering; model order and undo/redo tested. Duplicate and Remove remain in the context menu. |
| Always include subfolders | Recursive scanning and mixing from images two folders deep tested; no checkbox. |
| Before distortions in toolbar | Toolbar toggle; renderer comparison validated for effects. |
| Floating glass zoom over the canvas | Fit, logarithmic slider, and percentage sit in a glass capsule over the full-height canvas, with no reserved bottom strip; scrolling and pinch handling remain available. Pixel geometry and full-resolution magnified previews tested. |
| Double-click sliders to reset | Native double-click handling; all declared defaults checked against the model. Zoom reset returns to Fit. |

## Fix found during the audit

Rapid Duplicate or Remove commands previously shared an undo step. Each command now creates its own undo entry. Visibility clicks also use independent entries. Regression checks cover repeated duplicate and remove commands.

## Live verification boundary

Earlier live checks confirmed adjustment and pattern double-click resets and zoom increments. The latest full live walkthrough could not be completed: the desktop inspection service returned ScreenCaptureKit capture errors, including for accessibility-only requests. Current source and automated checks therefore do not substitute for a complete pointer/keyboard and visual review.

When desktop inspection is available, finish this smoke pass:

1. Drag rows and use both layer context-menu actions; undo each.
2. Add and drop images, choose a folder with nested images, and use Surprise me.
3. Adjust and reset each slider; exercise presets and Before distortions.
4. Zoom, pan, pinch, and return to Fit at both minimum and larger window sizes.
5. Export through the native file panel and open the resulting PNG.
6. Check light/dark appearance and toolbar grouping; quit without a save prompt.
7. Make 24 trials, select several thumbnails, star/filter favourites, open a trial, and undo. Reopen review and export favourites through the folder panel.
8. Start a new batch, stop it midway, and check that completed trials remain reviewable. Check the review sheet at the minimum window size.

See [Development](DEVELOPMENT.md) for repeatable automated checks.

## Approved native layout

Option 5 is installed in the main app. Build, ad hoc signature verification, and the standard rendering/session checks passed. The experimental app was closed and archived locally with its sources and screenshots. Live inspector collapse/recovery verification is pending while the desktop capture service returns ScreenCaptureKit errors.
