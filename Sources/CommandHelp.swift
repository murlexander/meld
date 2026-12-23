/// The text of `meld help`. An agent should need nothing else, so it names every option, range,
/// default, output field and recipe setting. `CommandTests` compares it with the code.
enum CommandHelp {
    static let commands = ["make", "vary", "adjust", "render", "info", "live", "help"]

    /// The help on one command or on recipes, or all of it. Nil for an unknown topic.
    static func text(_ topic: String?) -> String? {
        guard let topic, topic != "help" else { return [intro, make, vary, adjust, render, info, live, answer, recipe].joined(separator: "\n\n") }
        guard let part = ["make": make, "vary": vary, "adjust": adjust, "render": render, "info": info, "live": live, "recipe": recipe][topic] else { return nil }
        return topic == "recipe" ? part : part + "\n\nRun `meld help` for the answer, the exit codes and the recipe settings."
    }

    static let intro = """
        Meld makes abstract pictures from a folder of photographs. These commands never touch the
        owner's session, and photographs are only read. Only `meld live` without --render opens
        a window, and it fills the screen: use it only when the owner asks for it.

        The usual way
          meld make ~/Photos/Canada --out /tmp/set          36 small pictures
          (look at /tmp/set/contact-sheet.png and choose by number)
          meld vary /tmp/set/07-*.recipe.json --out /tmp/vary-7
          meld adjust /tmp/set/07-*.recipe.json --out /tmp/calmer-7 --distortion 50 --contrast 110
          meld render /tmp/set/{07,22}-*.recipe.json --out /tmp/final --size 4800

        Every picture is a PNG with a recipe beside it: 07-flow.png and 07-flow.recipe.json. The
        recipe is the input of the other commands. The owner can open it in the app with File >
        Open Recipe. Each output folder also gets contact-sheet.png and set.json.

        --out <folder>   Required. It must be new or empty, and outside the folders that hold
                         the photographs. Nothing is ever overwritten. For a recipe, Meld finds
                         those folders through the set.json beside it. If you move a recipe away
                         from its set.json, only the folder right above each photograph is safe,
                         so then keep --out away from the photographs yourself.
        --size           preview (480 pixels on the longest side), 2400 or 4800. 2400 prints
                         20 cm wide at 300 dpi, and 4800 prints 41 cm. 4800 reads the original
                         photographs again and is slower. Choose from previews, then render.
        --seed <number>  0 to 9007199254740991. The same photographs, options and seed give
                         pictures that look the same. The files may not be identical, because a
                         few pixels can differ by one level of 255. Without it Meld picks one and
                         reports it.
        """
    static let make = """
        meld make <folder of photographs> --out <new folder>
            [--count 1-48] [--format square|portrait|landscape] [--seed N]
            [--size preview|2400|4800]
          Makes a new set. Defaults: 36 pictures, square, preview. Subfolders and RAW files are
          included. A set uses up to 12 photographs, chosen by the seed. Every six pictures have
          one each of Flow, Vortex, Blocks, Detail and Tiles, and one Halftone, Slits or Mosaic.
        """
    static let vary = """
        meld vary <recipe.json> --out <new folder>
            [--only composition|colour|pattern] [--count 1-48] [--seed N]
            [--size preview|2400|4800]
          Makes relatives of one picture, from close (1) to bold (the last). Defaults: 12
          pictures, preview, everything varies. --only changes one thing and keeps the rest.
          Only the photographs in the recipe are used.
        """
    static let adjust = """
        meld adjust <recipe.json> --out <new folder>
            [--distortion 0-175] [--pattern 0-150] [--colour 0-200] [--contrast 50-150]
            [--size preview|2400|4800]
          Moves the four sliders of the app and makes one picture. Values are percentages, and at
          least one is needed. Default size: preview.
          --distortion, --pattern and --colour scale what the recipe has, so 100 changes nothing.
          Distortion scales warps, stretch and blur, and 0 also switches the mirror off. Pattern
          scales patterns, grain and halftone. Colour 0 is greyscale.
          --contrast sets the contrast itself, and 100 is neutral. `meld info` shows the
          recipe's own.
          For anything finer, edit a copy of the recipe and render it (`meld help recipe`).
        """
    static let render = """
        meld render <recipe.json>... --out <new folder> [--size preview|2400|4800]
          Renders recipes as they are. Default size: 2400. Pictures keep their numbers, unless
          two recipes have the same one; then they are numbered in the order given.
        """
    static let info = """
        meld info <recipe.json or folder>
          Describes a recipe, or every recipe in an output folder, without rendering. Fields:
          pictures     recipe, picture (its PNG, if there), title, style, format, width, height,
                       contrast in percent, canRender, meld (version), exported
          photographs  path and state: found, missing, changed or unverified (it had already
                       changed when the recipe was written). A recipe can only be rendered when
                       all its photographs are found.
          madeBy       for a folder made by a command: what is in its set.json
        """
    static let live = """
        meld live <folder, recipe.json... or performance.json> --render <new .mp4 or .mov>
            [--seconds 1-14400] [--size 1080p|1440p|4k|WIDTHxHEIGHT] [--fps 24|25|30|50|60]
            [--seed N] [--change 5-600] [--wild 0-100] [--motion full|slow]
            [--sound <sound file>|none] [--cues "12:next 30:palette"]
          Makes a video of pictures that keep turning into each other, without a window.
          Defaults: 60 seconds, 1080p, 60 frames a second, no sound. It takes a folder of
          photographs, or recipes, which play in the order given and then return changed.
          --size      numbers must be even, from 128 to 8192.
          --change    how many seconds a picture lasts, about 30 if not given.
          --wild      how fast and how far everything moves, 40 if not given.
          --motion    slow is calmer and changes less often.
          --sound     the picture follows this file, and the video gets it as its sound.
          --cues      what a player would press, with the second it happens: next, hold (and go
                      on), calmer, wilder, palette, black (and back), sound (off and on).
          .mp4 is H.264, or HEVC above 4096 pixels. .mov is a ProRes 422 HQ master. Beside the
          video come NAME.performance.json, which `meld live` takes to make the same again in
          any size, and NAME.frames.png with twelve frames: look at that first. The answer has
          drawing, the milliseconds per frame on the graphics card; flashesPerSecond, of the
          whole picture in its worst second; and flashingArea, the largest part of any ten-degree
          field of view, in percent, that flashed more than three times in a second (WCAG 2.2
          sets the limit at 25). They are measurements, not a promise of safety. When the video
          can't get the name you gave, file and problems say where it is.
        meld live <the same> [--seed N] [--change 5-600] [--wild 0-100] [--motion full|slow]
            [--sound <sound file>|microphone|none] [--cues "..."]
          Plays on the screen until it is closed. Keys: right arrow or N for the next picture,
          space to hold, up and down for wilder and calmer, P palette, B black, S sound, F full
          screen, Command-S to save the performance, Esc to end. A performance that wasn't
          saved is kept, and the answer has its place in performance. macOS asks before the
          microphone is used for the first time. Follows the Reduce Motion setting of the Mac.
        """
    static let answer = """
        The answer
          Standard output is always one JSON object. Progress and this help go to standard error.
          command, status, folder, size, seed
          from          the folder or recipe the pictures were made from
          contactSheet  one image of all pictures with their numbers
          pictures      number, file, recipe, style and format of each picture. `render` adds
                        from. 2400 and 4800 add detail: photograph pixels per picture pixel;
                        below 1 the photographs are enlarged.
          problems      what was skipped or ignored: file and why
          notes         other things worth knowing
          error         instead of all that, when nothing was made
          File names are relative to folder. set.json holds the same, with the photographs of
          each picture (sources) and the arguments of the command.

        Exit codes and status
          0  done
          1  failed      nothing was made. The error says why.
          2  wrong use   nothing was started: a wrong option or value, a path that doesn't
                         exist, or an --out that can't be used.
          3  partial     pictures were made, but something was skipped or ignored. See problems.
             unfinished  stopped with Ctrl-C or a request to end. The finished pictures are
                         complete and listed. A second Ctrl-C ends at once, without a contact
                         sheet. A set.json that says unfinished belongs to a
                         command that is still running or was stopped.
        """
    static let recipe = """
        Editing a recipe
          Copy the .recipe.json, change numbers under "art", and run `meld render` on the copy
          (--size preview for a quick look). A setting that is left out takes its default. Leave
          "sources" alone, because a recipe only works with exactly the same photographs. If they
          moved, change their "path". Angles are in degrees. Colours are {"r":0-1,"g":0-1,"b":0-1}.

          art.aspect      Square, Portrait (4:5) or Landscape (7:5)
          art.background  colour behind the layers
          art.layers      bottom to top. Each has source, an index into sources counted from
                          0 (photographs only), and settings:
            name, material (image, or a pattern: stripes, dots, checker, rings, noise), visible
            opacity 0-1
            blend         normal, multiply, screen, overlay, softLight, hardLight, colorDodge,
                          colorBurn, difference, exclusion, luminosity, color
            scale         1 just fills the canvas unturned. If it is too small for the rotation,
                          the background shows.
            rotation, x, y    x and y move the layer by a share of the canvas, right and down
            tiles 1-16    mirrored repeats of a photograph
            stretch 1-4.5, stretchAngle    pulls a photograph into bands
            mask          none, bright, dark (show it where the layers below are bright or
                          dark), linear or radial (a soft fade)
            maskPosition  threshold 0-1, or -0.5 to 0.5 (linear), or radius 0.05-0.8 (radial)
            maskSoftness 0.01-0.5, maskAngle (linear), maskX, maskY 0-1 (radial centre)
            frequency 1-100, ink, paper    of a pattern: repeats and its two colours
          art.warp        wave 0-1, wavelength 1-12, twist -5 to 5, bulge -0.9 to 0.9,
                          pixel 0-1 (blocks), saturation 0-2, contrast 0.5-1.5,
                          centerX, centerY 0-1 (of twist and bulge)
          art.effects
            symmetry      none, vertical (left and right mirrored), horizontal, both
            splitX, splitY 0.25-0.75    where the mirror stands
            colour        none, gradientMap, paletteSwap (both use colours, dark to light),
                          posterize (levels 2-8) or hue (hue -180 to 180)
            colourMix 0-1    strength of that
            blur          none, motion (blurAngle) or zoom
            blurAmount 0-0.1, blurMix 0-1
            grain 0-0.3, grainBlend
          art.structure   rebuilds the whole picture
            kind          none, halftone, slits, mosaic
            cell 0.012-0.1    size of a dot, strip or cell as a share of the long side
            angle
            amount 0-1, lines (true or false), inks [ink, paper]    halftone
            reach 0-0.5, waves 0.3-4    slits: how far strips slide, and how many waves
            squeeze 0.2-1    slits: how much of its width a strip shows. mosaic: cell width
        """
}
