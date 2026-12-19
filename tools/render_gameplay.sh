#!/usr/bin/env bash
# Render the desktop-mode gameplay capture: the real main.tscn scene driven by
# the real scope model and session log, through external preview -> endoscopic
# navigation to RB6 -> external path overview.
#
#   ./tools/render_gameplay.sh              # 1920x1080, 30 fps, ~10 s
#   W=1280 H=720 INTRO=8 NAV=40 END=8 FRAMES_REL=/tmp/frames OUT=/tmp/test.mp4 \
#       POSTER=/tmp/test.png ./tools/render_gameplay.sh
#
# Requires Godot 4.7+ and ffmpeg, plus a display (real or virtual) because this
# captures the rendered viewport. Frames go under video/gameplay (git-ignored).
# Set GODOT_BIN if the engine is not on PATH.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

GODOT_BIN="${GODOT_BIN:-godot}"
W="${W:-1920}"
H="${H:-1080}"
FPS=30
INTRO="${INTRO:-45}"
NAV="${NAV:-190}"
END="${END:-75}"
SPEED="${SPEED:-0.6}"
OUT="${OUT:-media/desktop-gameplay.mp4}"
POSTER="${POSTER:-media/desktop-gameplay-poster.png}"
FRAMES_REL="${FRAMES_REL:-video/gameplay}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
  echo "error: '$GODOT_BIN' not found. Install Godot 4.7+ or set GODOT_BIN." >&2
  exit 1
fi
if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "error: ffmpeg not found." >&2
  exit 1
fi

case "$FRAMES_REL" in
  /*) CAP_OUT="$FRAMES_REL"; FRAMES_PATH="$FRAMES_REL" ;;
  *)  CAP_OUT="res://$FRAMES_REL"; FRAMES_PATH="$FRAMES_REL" ;;
esac

mkdir -p "$FRAMES_PATH" "$(dirname "$OUT")" "$(dirname "$POSTER")"
rm -f "$FRAMES_PATH"/frame_*.png

TOTAL=$((INTRO + NAV + END))
echo "capturing $TOTAL frames at ${W}x${H} ($INTRO intro, $NAV nav, $END end) ..."
CAP_OUT="$CAP_OUT" CAP_INTRO="$INTRO" CAP_NAV="$NAV" CAP_END="$END" CAP_SPEED="$SPEED" \
  "$GODOT_BIN" --path . --resolution "${W}x${H}" --script src/demo/gameplay_capture.gd

duration=$(awk "BEGIN { printf \"%.2f\", $TOTAL / $FPS }")
fade_out=$(awk "BEGIN { printf \"%.2f\", $duration - 0.75 }")

echo "encoding ${duration}s at ${FPS}fps ..."
ffmpeg -y -loglevel error -framerate "$FPS" -i "$FRAMES_PATH/frame_%05d.png" \
  -vf "fade=t=in:st=0:d=0.5,fade=t=out:st=${fade_out}:d=0.75,format=yuv420p" \
  -c:v libx264 -preset medium -crf 18 -movflags +faststart "$OUT"

# Poster: a frame from the external path overview (25 frames into the end phase).
poster_frame=$((INTRO + NAV + 25))
if [ "$poster_frame" -ge "$TOTAL" ]; then
  poster_frame=$((TOTAL - 1))
fi
poster_src="$FRAMES_PATH/$(printf 'frame_%05d.png' "$poster_frame")"
if [ -f "$poster_src" ]; then
  cp "$poster_src" "$POSTER"
else
  ffmpeg -y -loglevel error -ss 8 -i "$OUT" -frames:v 1 "$POSTER"
fi

echo "wrote $OUT ($(du -h "$OUT" | cut -f1)) and $POSTER"
