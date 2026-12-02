#!/usr/bin/env bash
# Encode a rendered PNG loop (art/out/<name>/f_0001.png...) to the app's HEVC 10-bit 60 fps background video.
#   bash art/encode_loop.sh home home_bg
set -euo pipefail
cd "$(dirname "$0")/.."
name="$1"; out="$2"; crf="${3:-22}"
mkdir -p Orbit/Resources/Media
ffmpeg -y -loglevel error -framerate 60 -i "art/out/$name/f_%04d.png" \
  -c:v libx265 -preset slow -crf "$crf" -pix_fmt yuv420p10le -tag:v hvc1 \
  -x265-params "keyint=60:min-keyint=60:no-open-gop=1:log-level=error" -movflags +faststart \
  "Orbit/Resources/Media/$out.mp4"
python -I -c "
from PIL import Image
Image.open('art/out/$name/f_0001.png').convert('RGB').save('Orbit/Resources/Media/$out.jpg', quality=88, optimize=True)"
ls -la "Orbit/Resources/Media/$out.mp4" "Orbit/Resources/Media/$out.jpg"
ffprobe -v error -show_entries stream=codec_name,profile,width,height,r_frame_rate,nb_frames,pix_fmt -of compact "Orbit/Resources/Media/$out.mp4"
