#!/bin/bash
# Все проверки кода: по две одновременно, каждая отдельной службой с пределом памяти (safe_run.sh).
#   ./run_tests.sh                 все проверки
#   ./run_tests.sh engine real     только названные
# J — сколько проверок идёт одновременно, MEM — предел памяти одной, LOGS — папка журналов. По одной (J=1) все идут около 9 минут.
# Код возврата 0, только если прошли все. Данные: RTS до 14:00, BTC за 21 октября 2020 и 1 ноября 2026 года; проверочные части не читаются.
set -u
self=$(readlink -f "$0")
cd "$(dirname "$self")"
export J=${J:-2} MEM=${MEM:-3G} LOGS=${LOGS:-../results/tests}

# Имя и команда; долгие идут первыми
REPLAY='T=$(mktemp -d); trap "rm -rf $T" EXIT; ./jl.sh check_replay_ref.jl $T/ref.csv $T/fills.csv && python3 check_replay.py $T/ref.csv $T/fills.csv'
declare -A CMD=(
    [replay]="$REPLAY"                                  # независимый симулятор на Python, окна 12:00–14:00
    [replay_10h]="export START_HOUR=10; $REPLAY"        # то же, 10:00–12:00
    [fast_lp_equiv]='./jl.sh test_fast_lp.jl equiv'
    [fast_lp_unit]='./jl.sh test_fast_lp.jl unit'
    [real]='./jl.sh test_real.jl'
    [fast_lp_action]='./jl.sh test_fast_lp.jl action'
    [btc]='./jl.sh test_btc.jl'
    [pools]='./jl.sh pools.jl'
    [engine]='./jl.sh test_engine.jl'
    [btc26]='./jl.sh test_btc26.jl'                     # данные 1 ноября 2026
    [curse]='./jl.sh exp_curse.jl test'
    [theory]='./jl.sh check_theory.jl'                  # численные примеры к теоремам
    [lean]='../lean/check.sh'                           # доказательства в Lean, если он установлен
)
ALL=(replay replay_10h theory fast_lp_equiv fast_lp_unit real fast_lp_action btc btc26 curse pools engine lean)

# Одна проверка: журнал в файл, на экран — строка итога
if [ "${1:-}" = --one ]; then
    name=$2
    t0=$(date +%s)
    ./safe_run.sh "test-$name" "$MEM" bash -c "export JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1; exec > '$LOGS/$name.log' 2>&1; ${CMD[$name]}"
    code=$?
    [ $code = 0 ] && word="пройдена" || word="ОШИБКА  "
    printf '%s  %-15s %4d с   %s\n' "$word" "$name" $(($(date +%s) - t0)) "$LOGS/$name.log"
    [ $code = 0 ] || tail -n 15 "$LOGS/$name.log" | cut -c1-200 | sed 's/^/    /'
    exit $code
fi

[ $# = 0 ] && set -- "${ALL[@]}"
for name in "$@"; do
    [ -n "${CMD[$name]:-}" ] || { echo "нет проверки «$name»; есть: ${ALL[*]}"; exit 2; }
done
mkdir -p "$LOGS"
if printf '%s\n' "$@" | xargs -P "$J" -I{} bash "$self" --one {}; then
    echo "ИТОГ: пройдены все проверки, $#"
else
    echo "ИТОГ: ЕСТЬ ОШИБКИ"
    exit 1
fi
