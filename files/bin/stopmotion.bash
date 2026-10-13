#!/usr/bin/env bash
set -euo pipefail

# stopmotion - turn a named sequence of stills into a stop motion movie.
#
#   stopmotion shots/frame_*.jpg -o take1.mp4
#   stopmotion shots/ --fps 8 --hold 2 -o take1.gif
#   stopmotion a.png b.png c.png --boomerang -o wiggle.gif
#
# Frames are natural-sorted (frame_2 before frame_10), so any consistent
# naming scheme works.

prog=${0##*/}

usage() {
  cat <<EOF
Usage: $prog [options] <frames...|directory>

Options:
  -o, --output FILE   Output file; extension picks the format (default: stopmotion.mp4)
  -f, --fps N         Frames per second of the finished film (default: 12)
      --hold N        Show each still for N frames - "on twos" is --hold 2 (default: 1)
      --width PX      Scale output to PX wide, keeping aspect (default: first frame's width)
      --reverse       Play the sequence backwards
      --boomerang     Play forwards, then backwards
      --loop N        GIF loop count: 0 = forever, -1 = play once (default: 0)
      --no-sort       Keep the frames in the order given instead of natural-sorting
  -h, --help          Show this help

Output format follows the extension: .mp4 .mov .mkv .webm for video, .gif for a
two-pass palette GIF. Needs ffmpeg.
EOF
}

die() { echo "$prog: $*" >&2; exit 1; }

output=""
fps=12
hold=1
width=""
reverse=0
boomerang=0
gif_loop=0
sort_frames=1
inputs=()

need_value() { [[ $# -ge 2 ]] || die "$1 needs a value"; }

while [[ $# -gt 0 ]]; do
  case $1 in
    --*=*)       set -- "${1%%=*}" "${1#*=}" "${@:2}"; continue ;;
    -o|--output) need_value "$@"; output=$2; shift 2 ;;
    -f|--fps)    need_value "$@"; fps=$2; shift 2 ;;
    --hold)      need_value "$@"; hold=$2; shift 2 ;;
    --width)     need_value "$@"; width=$2; shift 2 ;;
    --loop)      need_value "$@"; gif_loop=$2; shift 2 ;;
    --reverse)   reverse=1; shift ;;
    --boomerang) boomerang=1; shift ;;
    --no-sort)   sort_frames=0; shift ;;
    -h|--help)   usage; exit 0 ;;
    --)          shift; inputs+=("$@"); break ;;
    -*)          die "unknown option: $1 (try --help)" ;;
    *)           inputs+=("$1"); shift ;;
  esac
done

[[ ${#inputs[@]} -gt 0 ]] || { usage >&2; exit 2; }
command -v ffmpeg >/dev/null 2>&1 || die "ffmpeg not found (brew install ffmpeg)"
[[ $fps =~ ^[0-9]+$ && $fps -gt 0 ]] || die "--fps must be a positive integer"
[[ $hold =~ ^[0-9]+$ && $hold -gt 0 ]] || die "--hold must be a positive integer"
[[ -z $width || ( $width =~ ^[0-9]+$ && $width -gt 1 ) ]] || die "--width must be a positive integer"
[[ $gif_loop =~ ^-?[0-9]+$ ]] || die "--loop must be an integer"

# Collect frames; a directory expands to the images directly inside it.
raw=()
for input in "${inputs[@]}"; do
  if [[ -d $input ]]; then
    while IFS= read -r f; do raw+=("$f"); done < <(
      find "$input" -maxdepth 1 -type f \
        \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.heic' \
           -o -iname '*.tif' -o -iname '*.tiff' -o -iname '*.webp' \)
    )
  elif [[ -f $input ]]; then
    raw+=("$input")
  else
    die "no such file or directory: $input"
  fi
done

[[ ${#raw[@]} -gt 0 ]] || die "found no frames"

frames=()
if [[ $sort_frames -eq 1 ]]; then
  while IFS= read -r f; do frames+=("$f"); done < <(printf '%s\n' "${raw[@]}" | sort -V)
else
  frames=("${raw[@]}")
fi

if [[ $reverse -eq 1 ]]; then
  reversed=()
  for (( i = ${#frames[@]} - 1; i >= 0; i-- )); do reversed+=("${frames[i]}"); done
  frames=("${reversed[@]}")
fi

if [[ $boomerang -eq 1 && ${#frames[@]} -gt 2 ]]; then
  for (( i = ${#frames[@]} - 2; i > 0; i-- )); do frames+=("${frames[i]}"); done
fi

[[ ${#frames[@]} -ge 2 ]] || die "need at least 2 frames to make a movie"

output=${output:-stopmotion.mp4}
ext=$(printf '%s' "${output##*.}" | tr '[:upper:]' '[:lower:]')

# ffmpeg's concat demuxer only accepts stills that share a size and pixel
# format, so probe them all up front.
probe() {
  ffprobe -v error -select_streams v:0 -show_entries stream=width,height,pix_fmt \
    -of csv=p=0:s=x "$1" 2>/dev/null
}

first=$(probe "${frames[0]}")
[[ $first =~ ^[0-9]+x[0-9]+x ]] || die "could not read ${frames[0]} as an image"
frame_w=${first%%x*}
frame_h=$(printf '%s' "$first" | cut -d x -f2)

odd=0
for frame in "${frames[@]}"; do
  [[ $(probe "$frame") == "$first" ]] || { odd=1; break; }
done

# Everything is sized off the first still unless --width says otherwise; -2 in
# the scale filter keeps the aspect ratio and an even height for yuv420p.
[[ -n $width ]] || width=$frame_w
(( width % 2 == 0 )) || width=$(( width - 1 ))

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
list=$tmp/frames.txt

if (( odd )); then
  # Letterbox every still onto the first one's frame so they all match.
  echo "$prog: frames differ in size or format - fitting them to ${frame_w}x${frame_h}" >&2
  fit="scale=${frame_w}:${frame_h}:force_original_aspect_ratio=decrease"
  fit="${fit},pad=${frame_w}:${frame_h}:(ow-iw)/2:(oh-ih)/2:color=black"
  for i in "${!frames[@]}"; do
    fitted=$(printf '%s/fitted_%05d.png' "$tmp" "$i")
    ffmpeg -hide_banner -loglevel error -y -i "${frames[i]}" \
      -vf "$fit" -pix_fmt rgb24 -frames:v 1 "$fitted"
    frames[i]=$fitted
  done
fi

# Concat demuxer, one entry per still, each held for hold/fps seconds. The
# per-file framerate gives the entries a fine timebase - the default 25fps one
# rounds every still to the nearest 40ms.
duration=$(awk -v h="$hold" -v f="$fps" 'BEGIN { printf "%.6f", h / f }')
runtime=$(awk -v n="${#frames[@]}" -v h="$hold" -v f="$fps" 'BEGIN { printf "%.6f", n * h / f }')
abspath() { (cd "$(dirname "$1")" && printf '%s/%s' "$PWD" "$(basename "$1")"); }
for frame in "${frames[@]}"; do
  abs=$(abspath "$frame")
  printf "file '%s'\noption framerate 90000\nduration %s\n" \
    "${abs//\'/\'\\\'\'}" "$duration" >>"$list"
done

echo "$prog: ${#frames[@]} frames at ${fps}fps (hold ${hold}) -> $output" >&2

# fps= in the filter chain rather than -r: it is the one that keeps the final
# still on screen for its full hold.
chain="fps=${fps},scale=${width}:-2:flags=lanczos"

if [[ $ext == gif ]]; then
  palette=$tmp/palette.png
  ffmpeg -hide_banner -loglevel error -y -f concat -safe 0 -i "$list" \
    -vf "${chain},palettegen=stats_mode=diff" -update 1 -frames:v 1 "$palette"
  ffmpeg -hide_banner -loglevel error -y -f concat -safe 0 -i "$list" -i "$palette" \
    -lavfi "${chain} [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=3" \
    -t "$runtime" -loop "$gif_loop" "$output"
else
  ffmpeg -hide_banner -loglevel error -y -f concat -safe 0 -i "$list" \
    -vf "${chain},format=yuv420p" -t "$runtime" -movflags +faststart "$output"
fi

echo "$prog: wrote $output" >&2
