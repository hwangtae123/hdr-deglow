#!/usr/bin/env bash
# HDR -> SDR conversion that removes the camera glow (bloom) around bright text,
# using the HDR source itself to tell real strokes from glow. See README.md.
#
# usage: ./hdr-deglow.sh INPUT OUTPUT [D=180] [R=3]
#   env: START=<sec> DURATION=<sec> CRF=16 PRESET=slow THREADS=<n> DENOISE=1
set -euo pipefail

if [ $# -lt 2 ]; then
  echo "usage: $0 INPUT OUTPUT [D=180] [R=3]" >&2
  exit 1
fi
in=$1; out=$2; d=${3:-180}; r=${4:-3}
crf=${CRF:-16}; preset=${PRESET:-slow}

tm='libplacebo=colorspace=bt709:color_primaries=bt709:color_trc=bt709:range=tv:format=yuv420p'
rep() { local s="" i; for ((i = 0; i < r; i++)); do s+="${s:+,}$1"; done; printf '%s' "$s"; }
ero=$(rep 'erosion=threshold1=0:threshold2=0')
dil=$(rep 'dilation=threshold1=0:threshold2=0')

graph="[0:v:0]split[h][s];[s]$tm,split[s1][s2];[s2]$ero[L];"
graph+="[h]format=yuv420p10le,split[h1][h2];[h2]$dil[Dm];"
graph+="[h1][Dm]blend=c0_expr='clip((A-B+$d)/$d\\,0\\,1)*1023':c1_expr=512:c2_expr=512,format=yuv420p[M];"
graph+="[L][s1][M]maskedmerge=planes=1"
[ "${DENOISE:-0}" = "1" ] && graph+=",hqdn3d=2:1:3:3"
graph+="[v]"

fps=$(ffprobe -v error -select_streams v:0 -show_entries stream=r_frame_rate -of csv=p=0 "$in" | tr -d '\r')
args=()
[ -n "${START:-}" ] && args+=(-ss "$START")
args+=(-i "$in")
[ -n "${DURATION:-}" ] && args+=(-t "$DURATION")
thr=()
[ -n "${THREADS:-}" ] && thr=(-threads "$THREADS")

ffmpeg -hide_banner -y -init_hw_device vulkan "${args[@]}" -filter_complex "$graph" \
  -map '[v]' -map '0:a:0?' -fps_mode cfr -r "$fps" \
  -c:v libx264 -crf "$crf" -preset "$preset" "${thr[@]}" -c:a copy "$out"
