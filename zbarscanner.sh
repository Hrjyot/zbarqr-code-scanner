#!/bin/bash

# 0) Collect all candidate PNGs
mkdir -p out_scanned logs
find . -type f -name '*.png' \
  \( -path './out/*' -o -path './work/out/*' -o -name 'cand_*.png' -o -name 'grid_*.png' -o -name 'xor_*.png' \) \
  -print > logs/candidate_list.txt

# 1) Normalize: ensure quiet zone and make inverted clones before decode
#    Output goes to out_scanned/, preserving original names with suffixes
while IFS= read -r p; do
  [ -f "$p" ] || continue
  base=$(basename "$p" .png)
  # add white border and a clean 800px size for scanners
  convert "$p" -colorspace Gray -bordercolor white -border 80 -resize 800x800 -filter Point "out_scanned/${base}_qz.png" || true
  convert "$p" -colorspace Gray -negate -bordercolor white -border 80 -resize 800x800 -filter Point "out_scanned/${base}_qz_neg.png" || true
done < logs/candidate_list.txt

# 2) First pass: zbarimg (fast, CLI)
> logs/qr_hits_zbar.txt
for img in out_scanned/*.png; do
  [ -f "$img" ] || continue
  res=$(zbarimg --raw "$img" 2>/dev/null || true)
  if [ -n "$res" ]; then
    printf '%s\t%s\n' "$img" "$res" | tee -a logs/qr_hits_zbar.txt
  fi
done

# 3) Second pass: pyzbar (more tolerant)
python3 - << 'PY'
import os, glob, sys
from PIL import Image
hits=[]
try:
    from pyzbar.pyzbar import decode, ZBarSymbol
except Exception as e:
    print("pyzbar not available; skipping.", file=sys.stderr)
    sys.exit(0)
for p in glob.glob('out_scanned/*.png'):
    try:
        d = decode(Image.open(p), symbols=[ZBarSymbol.QRCODE])
        if d:
            s = d[0].data.decode('utf-8','ignore')
            print(p+"\t"+s)
            hits.append(p+"\t"+s)
    except Exception as e:
        pass
open('logs/qr_hits_pyzbar.txt','w').write("\n".join(hits))
PY

# 4) Optional retry on “border picky” cases: add extra border then rescan with zbar
> logs/qr_hits_zbar_retry.txt
for img in out_scanned/*.png; do
  [ -f "$img" ] || continue
  tmp="out_scanned/__retry.png"
  convert "$img" -bordercolor white -border 60 "$tmp" || true
  res=$(zbarimg --raw "$tmp" 2>/dev/null || true)
  if [ -n "$res" ]; then
    printf '%s\t%s\n' "$img" "$res" | tee -a logs/qr_hits_zbar_retry.txt
  fi
  rm -f "$tmp"
done

# 5) Summarize unique results
printf '\n=== Unique decodes (zbar) ===\n'
awk -F'\t' '{print $2}' logs/qr_hits_zbar.txt logs/qr_hits_zbar_retry.txt 2>/dev/null | sort -u

printf '\n=== Unique decodes (pyzbar) ===\n'
awk -F'\t' '{print $2}' logs/qr_hits_pyzbar.txt 2>/dev/null | sort -u

echo "Done. Check logs/qr_hits_zbar.txt, logs/qr_hits_zbar_retry.txt, logs/qr_hits_pyzbar.txt"
