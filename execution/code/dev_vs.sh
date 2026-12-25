#!/bin/bash
# Функция ценности лучшего правила за 1 мая и варианты модели с ней
cd "$(dirname "$(readlink -f "$0")")"; J=../../code/jl.sh; export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
for w in 1 2 3 4 5 6; do $J --heap-size-hint=1500M value.jl 2026-05-01 $w 6 > ../results/value_$w.log 2>&1 & done; wait
for w in 1 2 3 4 5 6; do TAG=vs timeout 1500 $J --heap-size-hint=1200M dev_final.jl $w 6 1000 > ../results/dev_vs_$w.log 2>&1 & done; wait
