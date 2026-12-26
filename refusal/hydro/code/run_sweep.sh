#!/bin/bash
# run_sweep.sh train|test [штраф] — четыре района параллельно, малые и большие водохранилища отдельно
cd "$(dirname "$0")/.."; P=$1; F=${2:-}; T=${F:+_$F}; J=../../code/jl.sh; S=../../code/safe_run.sh; mkdir -p results/part
for a in SE1 SE2 SE3 SE4; do ( $S hydro-$a$T 3G $J code/sweep.jl $a $P results/part/${P}${T}_${a}_1.csv 1,3,10,30 $F; $S hydro-$a$T 3G $J code/sweep.jl $a $P results/part/${P}${T}_${a}_2.csv 120 $F; cat results/part/${P}${T}_${a}_1.csv <(tail -n +2 results/part/${P}${T}_${a}_2.csv) > results/sweep_${P}${T}_$a.csv ) & done; wait
