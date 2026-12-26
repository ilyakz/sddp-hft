#!/bin/bash
cd "$(dirname "$0")"; mkdir -p ../results/eval ../results/desc
for m in 03 09 06 12 01 07 04 10 02 08 05 11; do for y in 2022 2024 2021 2023; do for x in "bybit XRPUSD" "bybit BTCUSD" "bitmex ETHUSD" "bitmex XBTUSD" "bybit ETHUSD"; do echo $x $y-$m-01; done; done; done | xargs -P4 -L1 ./day.sh
