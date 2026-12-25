#!/bin/bash
# Сборка дней из файлов Tardis: по три сразу, ~1–2 мин и до 3 ГБ на день
cd "$(dirname "$(readlink -f "$0")")"; export OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
printf '%s\n' 2026-05-01 2026-06-01 2026-07-01 2026-08-01 2026-09-01 2026-10-01 | xargs -P3 -I{} ../../code/jl.sh --heap-size-hint=2G convert.jl {}
