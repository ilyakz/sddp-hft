#!/bin/bash
# fetch.sh биржа символ день папка: стакан и сделки одного дня с Tardis.dev (первые числа месяцев отдаются без ключа)
set -eu
e=$1; s=$2; d=$3; out=$4; mkdir -p "$out"
for k in incremental_book_L2:book trades:trades; do
  f="$out/${e}_${s}_${k#*:}_$d.csv.gz"; [ -s "$f" ] && continue
  curl -sSfL --retry 3 -m 900 -o "$f.part" "https://datasets.tardis.dev/v1/$e/${k%:*}/$(echo "$d" | tr - /)/$s.csv.gz"; mv "$f.part" "$f"
done
