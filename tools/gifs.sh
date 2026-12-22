#!/bin/sh
# Rebuild the README animations.
set -e
cd "$(dirname "$0")/.."
tools/film.sh >/dev/null
make_gif() { # name scene cat keyboard
  dir=$(mktemp -d)
  build/film frames "$dir" "$2" "$3" "$4"
  ffmpeg -v error -y -framerate 30 -i "$dir/%04d.png" -vf \
    "fps=20,crop=iw*0.86:ih*0.92:iw*0.06:ih*0.05,scale=400:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=160:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
    "docs/media/$1.gif"
}
make_gif follow follow siamese buttermilk &
make_gif pet pet orange "sakura milk" &
make_gif hunt hunt lihua graphite &
wait
make_gif type type devonRex "matcha ceramic" &
make_gif sleep sleep ragdoll "glacier glass" &
make_gif lift lift maineCoon "walnut studio" &
wait
