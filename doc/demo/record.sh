#!/bin/sh
# Record doc/demo.gif: the README's demonstration of bragi.
#
# The recording is made in a headless Wayland output, so nothing of the
# desktop it runs on is in the picture: `cage' is the compositor,
# `wf-recorder' captures the output, `ffmpeg' turns what it captured into a
# GIF, and the Emacs in the middle is this checkout, started on
# `doc/demo/init.el'.
#
#   doc/demo/record.sh [OUTPUT]
#
# Needs cage, wf-recorder and ffmpeg, a Wayland session for the first two,
# and an Emacs with the package's dependencies on its `load-path'.  The
# output is 1280x720, scaled to 960 for the GIF; BRAGI_DEMO_FPS and
# BRAGI_DEMO_SECONDS move the frame rate and the length of the capture.

set -e

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../.." && pwd)
out=${1:-"$root/doc/demo.gif"}
fps=${BRAGI_DEMO_FPS:-18}
seconds=${BRAGI_DEMO_SECONDS:-11.5}
lead=${BRAGI_DEMO_LEAD:-2.5}
export BRAGI_DEMO_LEAD=$lead

if [ -z "${BRAGI_DEMO_INSIDE:-}" ]; then
  : "${XDG_RUNTIME_DIR:?set XDG_RUNTIME_DIR, the session's runtime directory}"
  for tool in cage wf-recorder ffmpeg; do
    command -v "$tool" >/dev/null || {
      printf 'record.sh: %s is not on PATH\n' "$tool" >&2
      exit 1
    }
  done
  exec env BRAGI_DEMO_INSIDE=1 \
    WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=pixman \
    cage -- "$0" "$@"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The frame is painted before the capture opens, and the script in it starts
# at the same moment: `init.el' reads the same BRAGI_DEMO_LEAD, and shows the
# first file while it waits, so the first frame of the capture is a drawn
# editor rather than the empty output the compositor had before Emacs.
"${EMACS:-emacs}" -Q -l "$here/init.el" &
interface=$!
sleep "$lead"

# `-D' is the one option the recording depends on: with damage tracking on, a
# screen that is not changing sends wf-recorder no frames, and it does not
# answer the interrupt that ends the capture.  Without it the capture is a
# constant rate, which is also what the GIF wants.
wf-recorder -D -f "$tmp/demo.mp4" -r "$fps" >"$tmp/wf.log" 2>&1 &
recorder=$!
sleep "$seconds"

# The capture is stopped before the frame it captures: a GIF that ends on the
# black of an empty compositor looks as broken as one that begins on it.
kill -INT "$recorder" 2>/dev/null || true
tries=0
while kill -0 "$recorder" 2>/dev/null && [ "$tries" -lt 50 ]; do
  sleep 0.1
  tries=$((tries + 1))
done
kill -9 "$recorder" 2>/dev/null || true
wait "$recorder" 2>/dev/null || true
kill "$interface" 2>/dev/null || true

ffmpeg -v error -y -i "$tmp/demo.mp4" -vf \
  "fps=$fps,scale=960:-1:flags=lanczos,split[s0][s1];\
[s0]palettegen=max_colors=128:stats_mode=diff[p];\
[s1][p]paletteuse=dither=none:diff_mode=rectangle" \
  -loop 0 "$out"

printf 'wrote %s\n' "$out"
