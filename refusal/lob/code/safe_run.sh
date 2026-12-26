#!/bin/bash
# Запуск тяжёлого расчёта отдельно от приложения и с жёстким пределом памяти.
# Без этого systemd-oomd при нехватке памяти убивает приложение и GNOME Shell (случилось 07.11.2026 дважды).
# С пределом при перерасходе завершается только сам расчёт, а после падения приложения он продолжает работать.
#
#   ./safe_run.sh <имя> <предел памяти> <команда...>
#   ./safe_run.sh rts 12G bash -c 'N=6 ./run_real.sh calib'
#
# Команда ждёт завершения расчёта и возвращает его код. Состояние: systemctl --user status sddp-<имя>
# Журнал: journalctl --user -u sddp-<имя>. Остановить: systemctl --user stop sddp-<имя>
set -eu
name=$1
limit=$2
shift 2
exec systemd-run --user --wait --collect --same-dir --quiet \
    --unit="sddp-$name" \
    -p MemoryMax="$limit" \
    -p MemorySwapMax=0 \
    -p Nice=10 \
    "$@"
