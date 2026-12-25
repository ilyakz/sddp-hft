# Проверка на отложенных днях. Все настройки записаны в PLAN.ru.md до запуска.
#   julia exp_exec.jl ДЕНЬ ЧАСТЬ ИЗ НАБОР --holdout     НАБОР: main | qty | back | slow
# Для дня k: пул сценариев — предыдущий день списка, функция ценности — среднее по всем предыдущим. Сам день стратегии видят только по ходу окна.
include("value.jl")
const MAIN_Q = 1000.0
const LEN = 900.0
const STEP = 300.0
function main(day, W, K, set)
    "--holdout" in ARGS || error("отложенный день: нужен --holdout")
    k = findfirst(==(day), DAYS); k > 1 || error("1 мая — обучающий день")
    V = read_value(DAYS[1:k-1])
    pool = full_day_pool(load_day(DAYS[k-1]), DT)
    d = load_day(day); ph = phantom_mask(d); N = round(Int, LEN / DT)
    out = joinpath(ROOT, "results", "final_$(set)_$(day)_$W.csv")
    isfile(out) && error("$out уже есть")
    open(out * ".part", "w") do io
        println(io, HEAD)
        qs = set == "qty" ? (100.0, 300.0, 3000.0) : (MAIN_Q,)
        kw = set == "back" ? (; cx = :back) : set == "slow" ? (; lat = 1.0) : (;)
        for (i, T0) in enumerate(windows(d, LEN, STEP)), Q in qs, side in 1:2
            i % K == W - 1 || continue
            go(name, seed, f) = row(io, day, name, Q, T0, side, seed, run_exec(f, d, ph, T0, N, side, Q; seed = 1000seed + i, kw...))
            go("равномерно", 0, twap(Q, N, N ÷ 15))
            go("у лучшей цены", 0, peg(Q, N, 0, Inf))
            go("лучшее правило", 0, best_rule(Q, N))
            for s in (set == "main" ? (1:2) : (1:1)); go("модель", s, model(pool, V, Q)); end
            set == "main" && go("близорукая", 1, model(pool, nothing, Q))
            set == "main" && go("сразу", 0, at_once)
        end
    end
    mv(out * ".part", out)
end
main(ARGS[1], parse(Int, ARGS[2]), parse(Int, ARGS[3]), ARGS[4])
