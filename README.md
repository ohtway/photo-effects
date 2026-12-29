# Photo Effects

A collection of small, standalone photo effects. Each effect runs locally and saves a new image beside the original.

## Halftone

[Halftone](effects/halftone/Halftone.command) layers cyan, magenta, yellow and black dots to simulate a printed photo. Larger dots create shadows. Smaller dots let the paper show through.

| Original | Halftone |
| --- | --- |
| ![Illustrated sunset over a mountain lake](effects/halftone/examples/sunset.png) | ![The same sunset with overlapping colored ink dots](effects/halftone/examples/sunset-halftone.png) |

### Try it on macOS

You need Swift and the macOS SDK. If you don't already have Xcode or its Command Line Tools, run `xcode-select --install` first.

```sh
git clone https://github.com/ohtway/photo-effects.git
cd photo-effects
./effects/halftone/Halftone.command
```

Drag a photo into Terminal or paste its path, then press Return. You can also double-click `Halftone.command` in Finder or pass a path directly.

```sh
./effects/halftone/Halftone.command "$HOME/Pictures/My Photo.jpg"
```

The script accepts JPEG, HEIC, PNG and TIFF images. It applies the camera orientation and writes a full-resolution sRGB PNG. For `My Photo.jpg`, the first run creates `My Photo-halftone.png`, the next creates `My Photo-halftone-2.png`, and so on. Run the command again for each photo.

### Adjust the print

Edit the four settings at the top of [Halftone.command](effects/halftone/Halftone.command), save, and rerun the script.

| Setting | Default | What changes |
| --- | --- | --- |
| `dotsAcrossLongEdge` | `500` | Increase for finer dots. Try `280` for a coarser print. |
| `inkStrength` | `0.68` | Blend from the original at 0 to the full effect at 1. |
| `warmth` | `0.36` | Increase toward 1 for warmer paper. |
| `softness` | `0.42` | Increase toward 1 to soften dot edges. |

Dot spacing in pixels is the longer side divided by `dotsAcrossLongEdge`, with a 4 px minimum. A 4000 px photo starts at 8 px spacing. The small example above is already at the minimum. View the output at 100% to see the pattern clearly.

## Add an effect

Give each effect its own folder under `effects/`. Include a runnable script, its requirements, and a before-and-after example you have permission to publish. Keep the input file intact and save each result under a new name. Add a link here so people can find it.

Run `sh tests/halftone.sh` on macOS to check the first effect using the included sunset image.

## License

[MIT](LICENSE)
