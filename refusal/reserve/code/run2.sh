#!/bin/bash
# Все варианты после рецензии, 9 процессов
cd "$(dirname "$0")/.."; J=../../code/jl.sh
for v in штраф750 день пятая штраф375 наценка покупка правила; do for N in 321 81; do for a in DK1 DK2; do y=2009; [ $v = правила ] && y=2008; echo "$a $N $v $y 2022 results/part2/${v}_${a}_$N.csv"; done; done; done | xargs -P 9 -L 1 $J code/hist2.jl
