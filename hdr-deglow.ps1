<#
.SYNOPSIS
  HDR -> SDR conversion that removes the camera glow (bloom) around bright text,
  using the HDR source itself to tell real strokes from glow.

.DESCRIPTION
  S = SDR tonemap of the source (libplacebo, BT.709)
  L = local minimum of S luma (erosion x R)  -> "background" around each pixel
  H = HDR source luma (10-bit)
  D = local maximum of H (dilation x R)     -> brightest stroke nearby
  M = clip((H - (D - d)) / d, 0, 1)         -> 1 on stroke cores, 0 on glow / gaps / background
  Y = L + M * (S - L)                        -> strokes kept, glow replaced by the local background

  Flat areas are unchanged (there H = D, so M = 1 and Y = S).

.EXAMPLE
  .\hdr-deglow.ps1 -InputFile in.MOV -OutputFile out.mp4
.EXAMPLE
  .\hdr-deglow.ps1 -InputFile in.MOV -OutputFile test.mp4 -Start 10 -Duration 5 -D 130
#>
param(
  [Parameter(Mandatory)][string]$InputFile,
  [Parameter(Mandatory)][string]$OutputFile,
  [int]$D = 180,              # glow threshold in 10-bit code values: smaller = stronger removal, thinner text
  [int]$R = 3,                # search radius in 3x3 passes (3 = 7x7 px at 1080p)
  [double]$Start = 0,         # seconds to skip
  [double]$Duration = 0,      # seconds to process (0 = whole file)
  [int]$Crf = 16,
  [string]$Preset = 'slow',
  [int]$Threads = 0,          # 0 = ffmpeg default; e.g. 8 keeps the PC responsive
  [switch]$Denoise,           # add hqdn3d=2:1:3:3 (useful before AI upscaling)
  [switch]$LowPriority        # run ffmpeg at below-normal CPU priority
)
$ErrorActionPreference = 'Stop'
if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) { throw 'ffmpeg not found on PATH (needs libplacebo + Vulkan).' }
if ($LowPriority) { [Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'BelowNormal' }

$tm  = 'libplacebo=colorspace=bt709:color_primaries=bt709:color_trc=bt709:range=tv:format=yuv420p'
$ero = (@('erosion=threshold1=0:threshold2=0') * $R) -join ','
$dil = (@('dilation=threshold1=0:threshold2=0') * $R) -join ','
$graph = "[0:v:0]split[h][s];[s]$tm,split[s1][s2];[s2]$ero[L];" +
         "[h]format=yuv420p10le,split[h1][h2];[h2]$dil[Dm];" +
         "[h1][Dm]blend=c0_expr='clip((A-B+$D)/$D\,0\,1)*1023':c1_expr=512:c2_expr=512,format=yuv420p[M];" +
         "[L][s1][M]maskedmerge=planes=1"
if ($Denoise) { $graph += ',hqdn3d=2:1:3:3' }
$graph += '[v]'

$fps = (& ffprobe -v error -select_streams v:0 -show_entries stream=r_frame_rate -of csv=p=0 $InputFile).Trim()
$seek = @(); if ($Start -gt 0) { $seek = @('-ss', "$Start") }
$lim  = @(); if ($Duration -gt 0) { $lim = @('-t', "$Duration") }
$thr  = @(); if ($Threads -gt 0) { $thr = @('-threads', "$Threads") }

& ffmpeg -hide_banner -y -init_hw_device vulkan @seek -i $InputFile @lim -filter_complex $graph `
  -map '[v]' -map '0:a:0?' -fps_mode cfr -r $fps -c:v libx264 -crf $Crf -preset $Preset @thr -c:a copy $OutputFile
if ($LASTEXITCODE -ne 0) { throw "ffmpeg failed (exit $LASTEXITCODE)" }
