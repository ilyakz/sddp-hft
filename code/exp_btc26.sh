#!/bin/bash
# Проверка на BTC 2026 года, раздел Г плана (../ПЛАН_ПРОВЕРКИ.md). Результаты — в ../results/btc26.
#   ./exp_btc26.sh ladder            1 ноября: сетка лесенок и их выбор
#   ./exp_btc26.sh dev               отладка всех прогонов на K окнах 1 ноября (K=12); выводов по ней не делать
#   ./exp_btc26.sh final --holdout   1 декабря: проверочный день, читается один раз; затем статистика
#   ./exp_btc26.sh report            только статистика по готовым прогонам final
# Запускать через предел памяти, около 1,4 ГБ на процесс:
#   ./safe_run.sh btc26 10G bash -c 'N=6 ./exp_btc26.sh ladder > ../results/btc26_ladder.log 2>&1'
# dev и final можно прервать и запустить снова: каждый прогон окна пишется на диск сразу, готовые не повторяются.
set -eu
cd "$(dirname "$(readlink -f "$0")")"
export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
export BTC_RES=${BTC_RES:-$(readlink -f ../results)/btc26}
mkdir -p "$BTC_RES"
N=${N:-6}
K=${K:-12}
seal="$BTC_RES/btc_final_opened.txt"

# N процессов режима $1; остальные аргументы идут после номера и числа процессов. Ошибка любого процесса останавливает скрипт.
par() {
    local mode=$1 pids=() ok=0
    shift
    for w in $(seq 1 "$N"); do
        ./jl.sh --heap-size-hint=1G exp_btc26.jl "$mode" "$w" "$N" "$@" &
        pids+=($!)
    done
    for p in "${pids[@]}"; do wait "$p" || ok=1; done
    [ $ok = 0 ] || { echo "режим $mode: есть процессы с ошибкой"; exit 1; }
}

case "${1:-}" in
ladder)
    rm -f "$BTC_RES"/btc_ladder_w*.csv
    par ladder
    ./jl.sh exp_btc26.jl ladder_select
    ;;
dev)
    par dev "$K"
    python3 -I exp_btc26.py dev
    ;;
final)
    [ "${2:-}" = --holdout ] || { echo "1 декабря — проверочный день. Запуск: $0 final --holdout"; exit 1; }
    [ -s "$BTC_RES/btc_ladder_selected.csv" ] || { echo "сначала $0 ladder"; exit 1; }
    [ -s btc26/btc_2026-12-01.bin.gz ] || { echo "сначала ./jl.sh btc26_data.jl 2026-12-01"; exit 1; }
    # Чем именно посчитан проверочный день: время первого запуска, план, код отчёта; ниже то, от чего зависят прогоны, —
    # код, данные и выбранные лесенки. Прогоны, посчитанные разным кодом, не смешиваются, повтор с другим кодом будет виден.
    now=$(sha256sum exp_btc26.jl btc26_data.jl exp_btc.jl pools.jl btc_data.jl fast_lp.jl sddp_strategy.jl model_real.jl scenarios.jl \
        replay.jl engine.jl real_data.jl bootstrap.jl Manifest.toml btc26/*.bin.gz; cd "$BTC_RES"; sha256sum btc_ladder_selected.csv)
    title=открыт
    if [ -f "$seal" ]; then
        title="ПОВТОР С ДРУГИМ КОДОМ"
        if [ "$(tail -n "$(wc -l <<< "$now")" "$seal")" = "$now" ]; then
            title=
        elif compgen -G "$BTC_RES/btc_final_w*.csv" > /dev/null; then
            echo "Код, данные или лесенки изменились после открытия проверочного дня, а готовые прогоны посчитаны прежними, см. $seal"
            echo "Верните прежний код или уберите btc_final_w*.csv, чтобы посчитать всё заново. Для одной статистики есть $0 report"
            exit 1
        fi
    fi
    [ -z "$title" ] || printf '%s %s\n%s\n%s\n' "$title" "$(date '+%F %T')" "$(sha256sum ../ПЛАН_ПРОВЕРКИ.md exp_btc26.py exp_btc.py)" "$now" >> "$seal"
    par final --holdout
    python3 -I exp_btc26.py final
    ;;
report)
    grep -qs "$(sha256sum exp_btc26.py)" "$seal" && grep -qs "$(sha256sum exp_btc.py)" "$seal" ||
        echo "ВНИМАНИЕ: код статистики не тот, что при открытии проверочного дня, см. $seal"
    python3 -I exp_btc26.py final
    ;;
*)
    echo "использование: $0 ladder | dev | final --holdout | report"
    exit 1
    ;;
esac
