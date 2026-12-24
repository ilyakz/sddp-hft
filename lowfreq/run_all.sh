#!/bin/bash
# Полное воспроизведение: тесты, проверки первого окна, бэктест, сводка.
# Готовые файлы results/paths/ не пересчитываются: удалите их, чтобы считать заново.
# На этой машине запускать только с пределом памяти:
#   ../code/safe_run.sh lowfreq 5G ./run_all.sh 2
cd "$(dirname "$(readlink -f "$0")")" || exit 1
JL=../code/jl.sh
WORKERS=${1:-2}
mkdir -p results

export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
OPTS="--gcthreads=1 --heap-size-hint=2G"

"$JL" test_lowfreq.jl 2>&1 | grep -v '^│\|Warning: Found a cut\|^└ @ SDDP' > results/test_lowfreq.out
"$JL" $OPTS run_checks.jl 2>&1 | grep -v '^│\|Warning: Found a cut\|^└ @ SDDP' > results/run_checks.out

pids=()
for i in $(seq 1 "$WORKERS"); do
    "$JL" $OPTS run_backtest.jl "$i" "$WORKERS" >> "results/worker$i.log" 2>&1 &
    pids+=($!)
done
wait "${pids[@]}"

"$JL" $OPTS analyze.jl > results/analysis.out 2>&1
echo "готово: results/analysis.out"
