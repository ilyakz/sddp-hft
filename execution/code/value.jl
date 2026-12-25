# Функция ценности остатка по одному дню: средние затраты лучшего простого правила при сроке n периодов и остатке q.
# julia value.jl ДЕНЬ ЧАСТЬ ИЗ (части — по срокам)  ->  results/value_ДЕНЬ.csv
include("runs.jl")
const VN = [0, 15, 30, 60, 120, 240, 480, 900]       # секунд до срока
const BEST = split(read(joinpath(ROOT, "results", "selected_rule.txt"), String))      # выбран на 1 мая: вид, параметры
best_rule(Q, N) = BEST[1] == "peg" ? peg(Q, N, parse(Int, BEST[2]), Inf) : split_peg(parse(Int, BEST[2]), parse(Int, BEST[3]))
const VQ = [50.0, 150.0, 300.0, 600.0, 1000.0]
function fit_value(day, W, K)
    d = load_day(day); ph = phantom_mask(d)
    open(joinpath(ROOT, "results", "value_$(day)_$W.csv"), "w") do io
        println(io, "n,q,cost_bp,se,starts")
        for (j, n) in enumerate(VN), q in VQ
            j % K == W - 1 || continue
            len = max(n, 300)                          # начала каждые 5 минут
            x = Float64[]
            for T0 in windows(d, len, 300.0)
                c = 0.0
                for side in 1:2
                    st, mid = n == 0 ? run_exec(at_once, d, ph, T0, 2, side, q; lat = 0) : run_exec(best_rule(q, 1), d, ph, T0, round(Int, n / DT), side, q)
                    c += 1e4 * st.cost / mid / 2
                end
                push!(x, c)
            end
            println(io, join((n, q, round(mean(x); digits = 5), round(std(x) / sqrt(length(x)); digits = 5), length(x)), ","))
        end
    end
end
# Наклоны: затраты на добавочный лот; по остатку не убывают (иначе ЛП взял бы дальний отрезок раньше ближнего), со сроком не растут
function read_value(days)
    tot = zeros(length(VQ), length(VN))
    for day in days
        files = filter(f -> startswith(f, "value_$(day)_"), readdir(joinpath(ROOT, "results")))
        lines = reduce(vcat, [readlines(joinpath(ROOT, "results", f))[2:end] for f in files])
        length(lines) == length(VN) * length(VQ) || error("функция ценности за $day неполна")
        for l in lines
            f = split(l, ","); tot[findfirst(==(parse(Float64, f[2])), VQ), findfirst(==(parse(Int, f[1])), VN)] += parse(Float64, f[3]) / 1e4 / length(days)
        end
    end
    T = tot .* VQ
    s = [i == 1 ? T[1, j] / VQ[1] : (T[i, j] - T[i-1, j]) / (VQ[i] - VQ[i-1]) for i in eachindex(VQ), j in eachindex(VN)]
    for j in eachindex(VN); s[:, j] .= accumulate(max, s[:, j]); end
    for j in length(VN)-1:-1:1; s[:, j] .= max.(s[:, j], s[:, j+1]); end
    return Value(VN, VQ, s)
end
abspath(PROGRAM_FILE) == @__FILE__() && fit_value(ARGS[1], parse(Int, ARGS[2]), parse(Int, ARGS[3]))
