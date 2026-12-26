#!/bin/bash
# Запуск Julia нового окружения; старая Julia 1.6 и ~/.julia не затрагиваются.
export JULIA_DEPOT_PATH="$HOME/.julia-sddp/depot"
exec "$HOME/.julia-sddp/julia-1.13.3/bin/julia" --project="$(dirname "$(readlink -f "$0")")" --startup-file=no "$@"
