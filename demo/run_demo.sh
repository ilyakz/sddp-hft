#!/bin/bash
# Показ работы модели на записи прошлых торгов.
#   ./run_demo.sh              открыть страницу; если нет data.js, сначала посчитать его
#   ./run_demo.sh --rebuild    посчитать data.js заново (около минуты) и открыть страницу
# Расчёт идёт через ../code/safe_run.sh с пределом памяти 3 ГБ. Самой странице ни Julia, ни сеть не нужны.
set -eu
here=$(dirname "$(readlink -f "$0")")

if [ "${1:-}" = --rebuild ] || [ ! -s "$here/../docs/data.js" ]; then
    log=$(mktemp --suffix=.sddp-demo.log)
    echo "Считаю запись, журнал: $log"
    cd "$here/../code"
    ./safe_run.sh demo 3G bash -c "export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1; ./jl.sh ../demo/export_trace.jl > '$log' 2>&1" ||
        { tail -n 20 "$log"; echo "Расчёт не удался, data.js не изменён"; exit 1; }
    tail -n 1 "$log"
fi
xdg-open "$here/../docs/index.html"
