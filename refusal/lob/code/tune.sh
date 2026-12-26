#!/bin/bash
cd "$(dirname "$0")"; (for d in 05 06 07 08 09 10 11 12; do echo bybit BTCUSD 2026-$d-01; done; for d in 2025-01 2025-04 2025-07 2025-10 2025-12 2026-02 2026-03 2026-04; do echo bybit XRPUSD $d-01; done) | xargs -P4 -L1 ./one_tune.sh
