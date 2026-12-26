#!/bin/bash
# 20 наборов × 3 значения связи, 10 частей одновременно
cd "$(dirname "$(readlink -f "$0")")"; export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
for w in $(seq 10); do ../../code/safe_run.sh hyd-$w 2G ../../code/jl.sh --heap-size-hint=1G hydro.jl $w 10 1 20 & done; wait
