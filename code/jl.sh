#!/bin/bash
# Запуск Julia нового окружения; старая Julia 1.6 и ~/.julia не затрагиваются.
# Если отдельной установки нет, берётся julia из PATH. / Falls back to the julia found in PATH.
JL=julia
if [ -x "$HOME/.julia-sddp/julia-1.13.3/bin/julia" ]; then
    export JULIA_DEPOT_PATH="$HOME/.julia-sddp/depot"
    JL="$HOME/.julia-sddp/julia-1.13.3/bin/julia"
fi
exec "$JL" --project="$(dirname "$(readlink -f "$0")")" --startup-file=no "$@"
