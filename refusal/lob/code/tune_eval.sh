#!/bin/bash
cd "$(dirname "$0")"; xargs -P4 -L1 bash -c './jl.sh eval.jl $0 $1 $2 ../results/tune_eval/$0_$1_$2.csv' < $1
