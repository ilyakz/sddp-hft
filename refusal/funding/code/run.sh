#!/bin/bash
# run.sh ИМЯ СКРИПТ [аргументы] — через safe_run, вывод в results/ИМЯ.log
cd "$(dirname "$0")/.."; n=$1; shift; export OPENBLAS_NUM_THREADS=1; exec ../../code/safe_run.sh "fund-$n" 3G bash -c 'export OPENBLAS_NUM_THREADS=1; f=$1; shift; exec python3 -I -W ignore "$@" > "$f" 2>&1' _ "results/$n.log" "$@"
