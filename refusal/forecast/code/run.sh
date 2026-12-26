#!/bin/bash
# run.sh train|test — четыре процесса через safe_run
cd "$(dirname "$0")/.."; J=../../code/jl.sh; S=../../code/safe_run.sh
for a in DK1 DK2; do for n in 81 321; do $S fc-$a-$n 2G $J code/main.jl $a $n $1 & done; done; wait
