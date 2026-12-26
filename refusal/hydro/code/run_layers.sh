#!/bin/bash
# Слои по изломам в SDDP на проверочном периоде, твёрдая цена; ждёт конца главного прогона
cd "$(dirname "$0")/.."; J=../../code/jl.sh; S=../../code/safe_run.sh
while systemctl --user list-units 'sddp-hydrotest*' --no-legend | grep -q .; do sleep 5; done
for x in "SE1 1" "SE1 3" "SE1 10" "SE2 1" "SE2 3" "SE2 10"; do set -- $x; $S hydrolay-$1-$2 2G $J code/sddp_real.jl $1 $2 изломы test 60 твёрдая > results/part/layers_$1_$2.txt 2>&1 & done; wait
cat results/part/layers_*.txt > results/layers_test.txt
