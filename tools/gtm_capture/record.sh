#!/usr/bin/env bash
# Runs the Ironvale footage driver (capture.gd) in an offscreen Summer instance.
#   tools/gtm_capture/record.sh <plan.json> <dest_dir> <movie.avi | -> [game args...]
# With a movie path it renders with Movie Maker (60 fps, MJPEG + PCM in an AVI) and the driver writes
# <dest_dir>/cues.json with the frame range of every shot; with "-" it runs without recording (stills,
# checks). Window size comes from GTM_W / GTM_H (default 1920x1080) through a temporary override.cfg,
# which is removed on every exit path. Nothing shows on screen and nothing plays aloud. --nosave is
# always passed, so the player's save and settings are never read or written.
set -euo pipefail
PROJ="$(cd "$(dirname "$0")/../.." && pwd)"
SUMMER="${SUMMER:-/Applications/Summer.app/Contents/MacOS/Summer}"
PLAN="$1"
DEST="$2"
MOVIE="$3"
shift 3
if [ -e "$PROJ/override.cfg" ]; then
	echo "override.cfg already exists in $PROJ; move it away first" >&2
	exit 3
fi
trap 'rm -f "$PROJ/override.cfg"' EXIT
cat > "$PROJ/override.cfg" <<EOF
[display]

window/size/window_width_override=${GTM_W:-1920}
window/size/window_height_override=${GTM_H:-1080}

[editor]

movie_writer/video_quality=0.95
movie_writer/disable_vsync=true
EOF
mkdir -p "$DEST"
ARGS=(--summer-offscreen --summer-no-publish --audio-driver Dummy --disable-crash-handler --path "$PROJ" --log-file "$DEST/engine.log")
if [ "$MOVIE" != "-" ]; then
	ARGS+=(--write-movie "$MOVIE")
else
	ARGS+=(--fixed-fps 60)
fi
nice -n 10 "$SUMMER" "${ARGS[@]}" -s res://tools/gtm_capture/capture.gd -- plan="$PLAN" dest="$DEST" --nosave "$@"
