# Обучающий день: из чего складываются затраты заявки у лучшей цены сверх комиссии. Для каждой пассивной сделки:
# цена сделки (середина ячейки) минус середина стакана сразу после неё, через 1, 5, 30 и 120 секунд, б.п. Плюс — сделка невыгодна.
include("runs.jl")
d = load_day(ARGS[1]); ph = phantom_mask(d); Q = parse(Float64, ARGS[2]); off = parse(Int, ARGS[3])
midat(t) = (i = min(searchsortedfirst(d.t, t), length(d)); while !goodrow(d, i); i -= 1; end; (d.bb[i] + d.ba[i]) / 2)
LOGS = Tuple{Float64,Int,Float64,Float64}[]
src = read(joinpath(@__DIR__, "exec.jl"), String); ex, _ = Meta.parse(src, first(findfirst("function run_exec(", src)))
eval(Meta.parse(replace(string(ex), "run_exec" => "run_logged", "return (st, mid0)" => "(append!(LOGS, [(d.t[x[1]], side, x[3], x[4]) for x in log.idx]); return (st, mid0))")))
for T0 in windows(d, 900.0), side in 1:2; run_logged(peg(Q, 180, off, Inf), d, ph, T0, 180, side, Q); end
println("сделок ", length(LOGS), ", лотов ", sum(x[4] for x in LOGS))
for h in (0.0, 1.0, 5.0, 30.0, 120.0)
    s = sum(x -> x[4] * 1e4 * (x[2] == 1 ? 1 : -1) * (x[3] + (x[2] == 1 ? EDGE : -EDGE) - midat(x[1] + h + 1e-6)) / x[3], LOGS) / sum(x[4] for x in LOGS)
    println("через ", h, " с: ", round(s; digits = 3), " б.п.")
end
