#!/bin/sh
# Render the README media from the app's own drawing code:
#   docs/media/demo.gif     mock Kiro windows side by side answering, then piled up and
#                           spread out with ⌘ (App Exposé) and the minimized-window shelf
#   docs/media/icon.png     the app icon (also copied to extension/media/icon.png)
# The scenes are drawn by Demo.swift. For icon work, `KiroMeter --render-icon-sheet <png>`
# draws the app icon sizes and every menu-bar icon state on one sheet.
#
#   scripts/render-demo.sh          (from helper/; needs ffmpeg, and a bundle.sh build)
set -eu
cd "$(dirname "$0")/.."
app="build/Kiro Meter.app"
[ -x "$app/Contents/MacOS/KiroMeter" ] || { echo "error: build the app first (scripts/bundle.sh)" >&2; exit 1; }
command -v ffmpeg >/dev/null || { echo "error: ffmpeg is needed (brew install ffmpeg)" >&2; exit 1; }

fps=20
frames=build/demo-frames
rm -rf "$frames"
"$app/Contents/MacOS/KiroMeter" --render-demo "$frames"

out=../docs/media
mkdir -p "$out"
sips -Z 256 "$frames/icon.png" --out "$out/icon.png" >/dev/null

# Scale first, as its own pass, then a two-pass palette. Scaling inside the same filter
# graph as paletteuse makes ffmpeg 9 abort part-way ("Internal bug, should not have
# happened"), which -loglevel error hides and which cut the GIF to its first seconds,
# so the length is checked below. 960 px wide at 15 fps keeps it small enough for a README.
gif() {  # <frames dir> <out.gif>
    src=$1
    gifout=$2
    small="$src/small"
    mkdir -p "$small"
    ffmpeg -loglevel error -y -framerate "$fps" -i "$src/frame-%03d.png" \
        -vf "fps=15,scale=960:-1:flags=lanczos" "$small/s-%03d.png"
    ffmpeg -loglevel error -y -framerate 15 -i "$small/s-%03d.png" \
        -vf "palettegen=stats_mode=diff" "$src/palette.png"
    ffmpeg -loglevel error -y -framerate 15 -i "$small/s-%03d.png" -i "$src/palette.png" \
        -lavfi "[0:v][1:v]paletteuse=dither=sierra2_4a:diff_mode=rectangle" \
        -loop 0 "$gifout"
    want=$(ls "$src"/frame-*.png | wc -l | tr -d ' ')
    got=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$gifout")
    echo "$(basename "$gifout"): $want frames rendered; GIF lasts ${got}s"
    awk -v g="$got" -v w="$want" -v f="$fps" 'BEGIN { if (g + 0.1 < w / f) { print "error: the GIF is shorter than " w / f "s"; exit 1 } }'
    # The frames are only needed for the GIF, and take a few hundred MB.
    rm -rf "$small" "$src"/frame-*.png "$src/palette.png"
}
gif "$frames" "$out/demo.gif"
rm -rf "$frames"
cp "$out/icon.png" ../extension/media/icon.png

ls -lh "$out/demo.gif" "$out/icon.png"
