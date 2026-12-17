# hdr-deglow

아이폰 등으로 **모니터·계기판 화면을 HDR로 촬영한 영상**을 SDR로 변환할 때, 어두운 배경 위의 밝은 글씨 주변에 생기는 **번짐(glow, bloom)을 HDR 원본을 기준으로 지워 주는** FFmpeg 필터 스크립트입니다.

> **English summary.** When you film a screen in HDR (e.g. iPhone HLG) and convert it to SDR, bright text on a dark background blooms: strokes merge and get a soft halo, and AI upscalers (Anime4K etc.) make it worse. In the 10-bit HDR data the strokes are still separated, so this script uses the HDR luma as a guide: wherever a pixel is much darker than the brightest pixel nearby, it is treated as glow and replaced with the local background of the SDR image. Strokes and flat areas are left as they are. Pure FFmpeg (`libplacebo`, `erosion`, `dilation`, `blend`, `maskedmerge`), no AI model.

## 왜 생기나

HDR 원본에서는 글씨 획과 그 사이 틈의 밝기 차이가 큽니다. SDR로 톤매핑하면 밝은 영역이 압축되면서 획과 번짐의 차이가 줄어들어 글씨가 두껍게 뭉칩니다. 여기에 샤프닝이나 AI 업스케일을 하면 번짐까지 "선명한 획"으로 강조돼서 더 심해집니다.

SDR 영상만 보고 번짐을 깎으면(일반 dehalo 필터) 진짜 획과 번짐이 구분되지 않아 글씨나 램프까지 같이 어두워집니다. 이 스크립트는 **아직 구분이 살아 있는 HDR 데이터**로 마스크를 만들어서 이 문제를 피합니다.

## 원리

```
S = SDR 톤매핑 결과 (libplacebo, BT.709)
L = S 밝기의 주변 최솟값 (erosion × R)        → 그 자리의 "배경"
H = HDR 원본 밝기 (10bit)
D = H의 주변 최댓값 (dilation × R)            → 근처에서 가장 밝은 획
M = clip((H − (D − d)) / d, 0, 1)             → 획 중심은 1, 번짐·틈·배경은 0
Y = L + M · (S − L)                           → 획은 그대로, 번짐은 주변 배경으로
```

- 평평한 영역(배경, 큰 면적의 밝은 부분)은 `H = D`라서 `M = 1`, 즉 **원래 톤매핑 결과 그대로**입니다.
- 밝기(Y)만 바꾸고 색(UV)은 톤매핑 결과를 그대로 씁니다.

## 필요한 것

- `libplacebo`가 포함된 FFmpeg (Vulkan 사용). Windows는 gyan.dev의 full 빌드, `winget install Gyan.FFmpeg`로 설치할 수 있습니다.
- Vulkan이 되는 GPU. 내장 그래픽(Intel UHD 등)도 됩니다.

## 사용법

Windows PowerShell:

```powershell
.\hdr-deglow.ps1 -InputFile in.MOV -OutputFile out.mp4

# 10초 지점부터 5초만, 조금 더 강하게
.\hdr-deglow.ps1 -InputFile in.MOV -OutputFile test.mp4 -Start 10 -Duration 5 -D 130

# 업스케일 전처리용 (노이즈 제거 추가, PC 덜 버벅이게)
.\hdr-deglow.ps1 -InputFile in.MOV -OutputFile pre.mp4 -Denoise -Threads 8 -LowPriority
```

Linux / macOS / Git Bash:

```bash
./hdr-deglow.sh in.MOV out.mp4            # d=180, R=3
./hdr-deglow.sh in.MOV out.mp4 130 3
START=10 DURATION=5 THREADS=8 DENOISE=1 ./hdr-deglow.sh in.MOV test.mp4
```

두 스크립트는 같은 필터를 쓰고, 같은 설정이면 결과가 비트 단위로 같습니다.

### 옵션

| 옵션 | 기본값 | 설명 |
|---|---|---|
| `D` (`-D`, 세 번째 인자) | 180 | 번짐으로 판단하는 기준(10bit 코드값). **작을수록 강하게 지우고 글씨가 가늘어집니다.** 130~180 권장 |
| `R` (`-R`, 네 번째 인자) | 3 | 주변을 살피는 반경(3×3을 R번). 1080p에서 3이면 7×7픽셀. 번짐이 넓으면 키웁니다 |
| `-Denoise` / `DENOISE=1` | 꺼짐 | `hqdn3d=2:1:3:3` 추가. AI 업스케일 전에 쓰면 좋습니다 |
| `-Crf`, `-Preset` / `CRF`, `PRESET` | 16, slow | libx264 화질 설정 |
| `-Threads` / `THREADS` | 자동 | 인코더 스레드 수 제한 |
| `-Start`, `-Duration` / `START`, `DURATION` | 전체 | 일부 구간만 테스트 |

오디오는 첫 번째 트랙을 그대로 복사하고, 프레임레이트는 원본 `r_frame_rate`로 고정(CFR)합니다.

## AI 업스케일과 같이 쓰기

번짐 제거는 업스케일 **전에** 해야 합니다. 업스케일 후에는 번짐이 이미 획처럼 강조돼서 구분이 어렵습니다. 예를 들어 [Video2X](https://github.com/k4yt3x/video2x)의 Anime4K로 2배 업스케일하려면 다음과 같이 합니다.

```powershell
.\hdr-deglow.ps1 -InputFile in.MOV -OutputFile pre.mp4 -Denoise -Crf 14
video2x -i pre.mp4 -o out_1440p.mp4 -p libplacebo --libplacebo-shader anime4k-v4-a+a -w 2560 -h 1440 -c libx264 -e crf=17 -e preset=slow
```

## 한계

- **HDR 원본이 있어야 합니다.** 이미 SDR로 바뀐 영상에는 쓸 수 없습니다. 아이폰 HLG(10bit HEVC) 영상으로만 시험했습니다. PQ(HDR10) 원본은 `D` 값을 다시 맞춰야 할 수 있습니다.
- **HDR에서도 이미 번진 글씨는 완전히 지우지 못합니다.** 화면 자체가 매우 밝게 빛나는 굵은 글씨는 번짐이 줄어들 뿐 약간 남습니다.
- **원래 흐린 글씨는 더 가늘고 약간 어두워집니다.** 이게 거슬리면 `D`를 키우세요.
- 프레임 사이 깜빡임이 아주 조금 늘어납니다(측정값 기준 0.1~0.2 수준으로 눈으로는 거의 구분되지 않음).
- 화면을 찍은 영상의 글씨를 위해 만들었습니다. 일반 풍경 영상에서는 가로등, 반사광 같은 작은 광원 주변도 같이 깎일 수 있습니다.

## 라이선스

MIT
