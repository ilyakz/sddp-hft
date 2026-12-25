#!/bin/bash
# Отложенные дни. Сначала записываются контрольные суммы плана, кода и данных, потом считается.
#   ./run_final.sh value | main | extra
set -eu
cd "$(dirname "$(readlink -f "$0")")"; R=../results; J=../../code/jl.sh; export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
six() { local tag=$1; shift; local pids=(); for w in 1 2 3 4 5 6; do "$J" --heap-size-hint=1500M "${@//@W/$w}" > "$R/log_${tag}_$w.txt" 2>&1 & pids+=($!); done; for p in "${pids[@]}"; do wait "$p" || { echo "ошибка в $tag"; exit 1; }; done; echo "$(date +%T) $tag"; }
case $1 in
value) for m in 05 06 07 08 09 10 11; do six "value_$m" value.jl 2026-$m-01 @W 6; done ;;
main)
  if [ ! -f $R/opened.txt ]; then { date '+открыто %F %T'; sha256sum ../PLAN.ru.md *.jl *.py *.sh $R/selected_rule.txt $R/value_2026-05-01_?.csv ../bin/*.gz ../../code/btc26/*.gz ../../code/{fast_lp,replay,engine,pools,sddp_strategy,real_data,btc_data,btc26_data,model_real,scenarios}.jl; } > $R/opened.txt; fi
  for m in 06 07 08 09 10; do six "main_$m" exp_exec.jl 2026-$m-01 @W 6 main --holdout; done ;;
extra)
  for m in 11 12; do six "main_$m" exp_exec.jl 2026-$m-01 @W 6 main --holdout; done
  for s in back slow qty; do for m in 06 07 08 09 10; do six "${s}_$m" exp_exec.jl 2026-$m-01 @W 6 $s --holdout; done; done ;;
esac
