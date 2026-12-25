#!/bin/bash
# Обучающий день: функция ценности и модель при разной частоте решений
cd "$(dirname "$(readlink -f "$0")")"; J=../../code/jl.sh; export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
timeout 300 $J --heap-size-hint=1500M value.jl 2026-05-01 3 5 > ../results/value.log 2>&1
for dt in 5 2 1; do for w in 1 2 3 4 5 6; do echo "$dt $w"; done; done | xargs -P7 -L1 bash -c 'timeout 1500 '$J' --heap-size-hint=1200M dev_model.jl 2026-05-01 900 1000 $0 $1 6 V > ../results/dev_model_dt$0_$1.log 2>&1'
