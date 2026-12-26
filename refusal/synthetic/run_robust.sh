#!/bin/bash
cd "$(dirname "$(readlink -f "$0")")"; export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
for w in $(seq 10); do ../../code/safe_run.sh rob-$w 2G ../../code/jl.sh --heap-size-hint=1G robust.jl $w 10 4001 4160 & done; wait; echo готово
