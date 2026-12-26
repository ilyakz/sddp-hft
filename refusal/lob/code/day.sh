#!/bin/bash
# day.sh биржа символ день: скачать, посчитать, удалить исходное (кроме двух дней для второй программы)
cd "$(dirname "$0")"; e=$1 s=$2 d=$3; o=../results/eval/${e}_${s}_$d.csv; [ -s $o ] && exit 0
./fetch.sh $e $s $d ../data/raw || { echo "$e;$s;$d;НЕТ ФАЙЛА" > ../results/desc/${e}_${s}_$d.txt; exit 0; }
(cd ../data/raw && sha256sum ${e}_${s}_*_$d.csv.gz) >> ../results/test_sha256.txt
./jl.sh --heap-size-hint=2G build.jl $e $s $d > ../results/desc/${e}_${s}_$d.txt 2>&1
case "$e$s$d" in bybitXRPUSD2023-05-01|bitmexETHUSD2022-03-01) ;; *) rm -f ../data/raw/${e}_${s}_*_$d.csv.gz ;; esac
./jl.sh eval.jl $e $s $d $o.part > ../results/desc/log_${e}_${s}_$d.txt 2>&1 && mv $o.part $o
