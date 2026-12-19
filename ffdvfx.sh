#!/usr/bin/env bash
set -euo pipefail

INPUT="$1"
if [ -z "$INPUT" ]; then
  echo "Usage: ./ffdvfx.sh input.mkv"
  exit 1
fi

BASENAME="${INPUT%.*}"
TEMP_DV="${BASENAME}_temp_dv.avi"

OUT_YT="${BASENAME}_yt4k.mp4"
OUT_UHD_BD="${BASENAME}_uhd_bd.m2ts"
OUT_HD_BD="${BASENAME}_1080p_bd.m2ts"
OUT_PHONE="${BASENAME}_mobile.mp4"

# --- Unified 8-bit platform & hardware acceleration detection ---
OS="$(uname -s)"
VAAPI_INIT=""

if [ "$OS" = "Darwin" ]; then
  HW_MODE="Apple Silicon 8-bit (VideoToolbox)"
  HEVC_YT="-c:v hevc_videotoolbox -profile:v main -pix_fmt nv12 -b:v 55M -maxrate 80M -bufsize 80M -r 25 -g 50 -tag:v hvc1"
  HEVC_BD="-c:v hevc_videotoolbox -profile:v main -pix_fmt nv12 -b:v 50M -maxrate 65M -bufsize 65M -r 25 -g 25 -bf 0 -tag:v hvc1"
  HEVC_MOBILE="-c:v hevc_videotoolbox -profile:v main -pix_fmt nv12 -b:v 10M -maxrate 16M -bufsize 20M -r 25 -g 50 -tag:v hvc1"
  V_YT_FILTER="format=nv12"
  V_UHD_FILTER="format=nv12"
  V_MOBILE_FILTER="format=nv12"

elif [ "$OS" = "Linux" ] && [ -e "/dev/dri/renderD128" ]; then
  HW_MODE="Linux GPU 8-bit VA-API (AMD / Intel)"
  VAAPI_INIT="-vaapi_device /dev/dri/renderD128"
  HEVC_YT="-c:v hevc_vaapi -profile:v main -b:v 55M -maxrate 80M -bufsize 80M -r 25 -g 50 -tag:v hvc1"
  HEVC_BD="-c:v hevc_vaapi -profile:v main -b:v 50M -maxrate 65M -bufsize 65M -r 25 -g 25 -bf 0 -tag:v hvc1"
  HEVC_MOBILE="-c:v hevc_vaapi -profile:v main -b:v 10M -maxrate 16M -bufsize 20M -r 25 -g 50 -tag:v hvc1"
  V_YT_FILTER="format=nv12,hwupload"
  V_UHD_FILTER="format=nv12,hwupload"
  V_MOBILE_FILTER="format=nv12,hwupload"

else
  HW_MODE="CPU 8-bit Fallback (libx265)"
  HEVC_YT="-c:v libx265 -profile:v main -pix_fmt yuv420p -preset fast -b:v 55M -maxrate 80M -bufsize 80M -r 25 -g 50 -x265-params aq-mode=3 -tag:v hvc1"
  HEVC_BD="-c:v libx265 -profile:v main -pix_fmt yuv420p -preset fast -b:v 50M -maxrate 65M -bufsize 65M -r 25 -g 25 -x265-params uhd-bd=1:level-idc=5.1:high-tier=1:keyint=25:min-keyint=1:open-gop=1:aq-mode=3"
  HEVC_MOBILE="-c:v libx265 -profile:v main -pix_fmt yuv420p -preset slow -crf 21 -maxrate 12M -bufsize 24M -r 25 -g 50 -x265-params aq-mode=3 -tag:v hvc1"
  V_YT_FILTER="format=yuv420p"
  V_UHD_FILTER="format=yuv420p"
  V_MOBILE_FILTER="format=yuv420p"
fi

echo "----------------------------------------------------"
echo "Platform:       $HW_MODE"
echo "Input:          $INPUT"
echo "----------------------------------------------------"

echo "Step 1: Creating 25fps PAL DV intermediate (720x576)..."
ffmpeg -y -ignore_editlist 1 -i "$INPUT" \
  -vf "fps=25,scale=720:576:flags=lanczos:out_color_matrix=bt709,noise=c0s=5:c1s=2:c2s=2:allf=t,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709:chroma_location=topleft" \
  -c:v dvvideo -pix_fmt yuv420p -r 25 -an \
  "$TEMP_DV"

echo "Step 2: Blending PAL DV Texture + Bleak Grade + Optical Imperfections + Cooke Halos..."
ffmpeg -y $VAAPI_INIT -i "$TEMP_DV" -ignore_editlist 1 -i "$INPUT" \
  -filter_complex "\
    [0:v]scale=1920:1080:flags=bicubic:in_color_matrix=bt709:out_color_matrix=bt709:in_range=tv:out_range=tv,setsar=1/1,split=2[dv_a][dv_b]; \
    [dv_b]gblur=sigma=2.2[dv_blur]; \
    [dv_a][dv_blur]blend=all_mode=grainextract[dv_tex]; \
    [1:v]fps=25,scale=1920:1080:flags=lanczos:in_color_matrix=bt709:out_color_matrix=bt709:in_range=tv:out_range=tv,setsar=1/1,smartblur=lr=1.0:ls=-0.18,hue=s=0.72[orig_hd]; \
    [orig_hd][dv_tex]blend=all_mode=grainmerge:all_opacity=0.80,\
    scale=in_color_matrix=bt709:in_range=tv:out_range=pc,format=gbrp,extractplanes=r+g+b[r_ch][g_ch][b_ch]; \
    [r_ch]scale=1924:1082:flags=lanczos,crop=1920:1080:2:1,setsar=1/1[r_ca]; \
    [g_ch][b_ch][r_ca]mergeplanes=map0s=0:map0p=0:map1s=1:map1p=0:map2s=2:map2p=0:format=gbrp,\
    curves=all='0/0.04 0.25/0.24 0.50/0.50 0.75/0.77 1/0.94':r='0/0.03 0.20/0.195 0.60/0.625 1/0.95':g='0/0.04 0.50/0.505 1/0.94':b='0/0.05 0.20/0.22 0.75/0.71 1/0.90',\
    vignette=angle=PI/12,\
    split=2[base][g1]; \
    [g1]split=2[g1a][g1b]; \
    [g1a]lutrgb=r='pow(max(0,val-185)/70,1.8)*210':g='pow(max(0,val-195)/60,2.2)*90':b=0,gblur=sigma=3.5:sigmaV=1.8,format=gbrp[halo_core]; \
    [g1b]lutrgb=r='pow(max(0,val-192)/63,2.0)*190':g='pow(max(0,val-202)/53,2.5)*45':b=0,gblur=sigma=14:sigmaV=7,format=gbrp[halo_tail]; \
    [base][halo_core]blend=all_mode=screen:all_opacity=0.50,format=gbrp[step1]; \
    [step1][halo_tail]blend=all_mode=screen:all_opacity=0.20,\
    scale=out_color_matrix=bt709:in_range=pc:out_range=tv,format=yuv420p,\
    setsar=1/1,split=2[hd_split][to_4k]; \
    [hd_split]split=2[v_1080p_bd][phone_raw]; \
    [phone_raw]${V_MOBILE_FILTER}[v_phone]; \
    [to_4k]scale=3840:2160:flags=lanczos:in_color_matrix=bt709:out_color_matrix=bt709:in_range=tv:out_range=tv,setsar=1/1,split=2[yt_raw][uhd_raw]; \
    [yt_raw]${V_YT_FILTER}[v_yt]; \
    [uhd_raw]${V_UHD_FILTER}[v_uhd]" \
  `# --- Output 1: YouTube 4K (.mp4, H.265) ---` \
  -map "[v_yt]" -map 1:a? \
  $HEVC_YT -color_primaries bt709 -color_trc bt709 -colorspace bt709 \
  -c:a aac -b:a 320k -ar 48000 -ac 2 \
  -movflags +faststart \
  "$OUT_YT" \
  \
  `# --- Output 2: 4K UHD Blu-ray (.m2ts, BD-25 safe) ---` \
  -map "[v_uhd]" -map 1:a? \
  $HEVC_BD -color_primaries bt709 -color_trc bt709 -colorspace bt709 \
  -c:a pcm_bluray -ar 48000 -ac 2 \
  "$OUT_UHD_BD" \
  \
  `# --- Output 3: Standard 1080p Blu-ray (.m2ts, 1080i50 PsF compliant) ---` \
  -map "[v_1080p_bd]" -map 1:a? \
  -c:v libx264 -profile:v high -level:v 4.1 -preset slow -tune grain -pix_fmt yuv420p \
  -b:v 35M -maxrate 38M -bufsize 30M -r 25 \
  -x264-params "bluray-compat=1:fake-interlaced=1:keyint=25:min-keyint=1:open-gop=1:slices=4:colorprim=bt709:transfer=bt709:colormatrix=bt709" \
  -c:a pcm_bluray -ar 48000 -ac 2 \
  "$OUT_HD_BD" \
  \
  `# --- Output 4: Smartphone / Telegram / Cloud Drive (.mp4, H.265) ---` \
  -map "[v_phone]" -map 1:a? \
  $HEVC_MOBILE -color_primaries bt709 -color_trc bt709 -colorspace bt709 \
  -c:a aac -b:a 192k -ar 48000 -ac 2 \
  -movflags +faststart \
  "$OUT_PHONE"

#rm -f "$TEMP_DV"
echo "----------------------------------------------------"
echo "Done on $HW_MODE!"
echo " -> YouTube 4K:     $OUT_YT"
echo " -> 4K UHD-BD:      $OUT_UHD_BD"
echo " -> 1080p Blu-ray:  $OUT_HD_BD"
echo " -> Smartphone/TG:  $OUT_PHONE"
