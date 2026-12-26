#!/bin/bash
# Размеры файлов Tardis без скачивания: sizes.sh биржа символ день...
e=$1; s=$2; shift 2
for d in "$@"; do for k in incremental_book_L2 trades; do
 z=$(curl -sSI -m 20 "https://datasets.tardis.dev/v1/$e/$k/$(echo $d | tr - /)/$s.csv.gz" | tr -d '\r' | awk 'tolower($1)=="content-length:"{l=$2} /^HTTP/{c=$2} END{printf "%s %.0f", c, l/1e6}')
 echo "$e $s $d $k $z"; done; done
