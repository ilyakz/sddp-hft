#!/bin/bash
# Опыт на RTS, раздел А плана. Настройки замораживаются до первого чтения проверочной части.
#   ./exp_rts.sh calib    лесенки и настройки модели на калибровке, запись ../results/rts_frozen.toml
#   ./exp_rts.sh final    проверочная часть и сводка ../results/rts_summary.txt
#   ./exp_rts.sh report   только сводка
#   ./exp_rts.sh try      проба кода на 2 окнах и 2 зёрнах калибровки; вывод в папку RTS_TRY
# Запускать через предел памяти:
#   ./safe_run.sh rts 10G bash -c 'N=6 ./exp_rts.sh calib > ../results/rts_calib.log 2>&1'
#   ./safe_run.sh rts 10G bash -c 'N=6 ./exp_rts.sh final > ../results/rts_final.log 2>&1'
# calib и final можно прервать и запустить снова той же командой: готовые окна не считаются повторно.
# Если между запусками менялся код модели или симулятора, сначала удалить ../results/rts_*.csv: готовые строки остались бы от старого кода.
set -eu
cd "$(dirname "$(readlink -f "$0")")"
export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
N=${N:-6}                                       # число процессов
OUT=${RTS_TRY:-../results}
jl() { ./jl.sh --gcthreads=1 --heap-size-hint=1G exp_rts.jl "$@"; }

# Этап на N процессах; ошибка любого из них останавливает расчёт
par() {
    local start=$SECONDS pids=() w p
    for w in $(seq 1 "$N"); do jl "$1" "$w" "$N" & pids+=($!); done
    for p in "${pids[@]}"; do wait "$p" || { echo "этап $1: процесс завершился с ошибкой"; exit 1; }; done
    echo "этап $1: $((SECONDS - start)) с на $N процессах"
}

calib() {
    [ ! -f "$OUT/rts_frozen.toml" ] || { echo "настройки уже заморожены: $OUT/rts_frozen.toml"; return; }
    par ladder
    jl ladder_select
    par val
    jl freeze
    (cd "$OUT" && sha256sum rts_frozen.toml > rts_frozen.sha256)
}

final() {
    (cd "$OUT" && sha256sum --check --quiet rts_frozen.sha256) || { echo "нет замороженных настроек или файл изменён"; exit 1; }
    par final
    python3 exp_rts.py "$OUT"
}

case "${1:-}" in
calib) calib ;;
final) final ;;
report) python3 exp_rts.py "$OUT" ;;
try)
    [ -n "${RTS_TRY:-}" ] || { echo "укажите папку: RTS_TRY=/путь ./exp_rts.sh try"; exit 1; }
    mkdir -p "$RTS_TRY"
    calib
    final
    ;;
*) echo "использование: $0 calib|final|report|try" ;;
esac
