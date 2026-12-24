# Results / Результаты

| File | What it is | Что это |
|---|---|---|
| `example_summary.txt` | synthetic example: old and new formulation | искусственный пример: старая и новая постановка |
| `rts_summary.txt`, `rts_calib.log` | RTS index future, 1 July 2014 | фьючерс РТС, 1 июля 2014 года |
| `btc_final_stats.txt` | BTCUSD, 22 October 2020, independent test | BTCUSD, 22 октября 2020 года, независимая проверка |
| `btc26/btc_final_stats.txt` | BTCUSD, 1 December 2026, independent test | BTCUSD, 1 декабря 2026 года, независимая проверка |
| `curse_table.txt` | promised and actual profit by tree size | обещанная и настоящая прибыль при разном размере дерева |
| `plan_sha256.txt`, `code_sha256_before_runs.txt` | checksums of the plan and of the code before the tests | контрольные суммы плана и кода до проверок |
| `tests/` | logs of all checks | журналы всех проверок |

The summaries are in Russian. Window-by-window tables are not included. Sources in comments that point to `results/evidence/` refer to working logs outside this repository.
Сводки на русском. Таблиц по отдельным окнам здесь нет. Ссылки в комментариях на `results/evidence/` ведут к рабочим журналам, которые в репозиторий не вошли.

After the tests, file paths were changed for this repository in `real_data.jl`, `btc_data.jl` and `check_replay.py`, one comment in `exp_btc.jl`, plus `run_tests.sh` and `jl.sh`. Their checksums therefore differ from the recorded ones.
После проверок для этого репозитория изменены пути в `real_data.jl`, `btc_data.jl` и `check_replay.py`, один комментарий в `exp_btc.jl`, а также `run_tests.sh` и `jl.sh`. Поэтому их контрольные суммы отличаются от записанных.
