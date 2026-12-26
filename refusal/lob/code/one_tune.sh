#!/bin/bash
cd "$(dirname "$0")"; e=$1 s=$2 d=$3; [ -s ../data/raw/${e}_${s}_book_$d.csv.gz ] || ./fetch.sh $e $s $d ../data/raw
[ -s ../data/win/${e}_${s}_$d.bin.gz ] || ./jl.sh --heap-size-hint=2G build.jl $e $s $d > ../results/tune/desc_${e}_${s}_$d.txt 2>&1
[ -L ../data/raw/${e}_${s}_book_$d.csv.gz ] || rm -f ../data/raw/${e}_${s}_*_$d.csv.gz
./jl.sh tune.jl $e $s $d ../results/tune/${e}_${s}_$d.csv > ../results/tune/log_${e}_${s}_$d.txt 2>&1
