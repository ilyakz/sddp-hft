# Обучающий день: модель на части окон. Пул — тот же день без самого окна и двух соседних. julia dev_model.jl ДЕНЬ ДЛИНА Q ПЕРИОД ЧАСТЬ ИЗ [вариант...]
include("value.jl")
day, len, Q, dt, W, K = ARGS[1], parse(Float64, ARGS[2]), parse(Float64, ARGS[3]), parse(Float64, ARGS[4]), parse(Int, ARGS[5]), parse(Int, ARGS[6])
d = load_day(day); ph = phantom_mask(d); N = round(Int, len / dt); full = full_day_pool(d, dt); V = read_value([day])
W == 1 && (println("наклоны, б.п.:"); show(stdout, "text/plain", round.(1e4 .* V.slope; digits = 2)); println())
shift(V, x) = Value(V.n, V.q, V.slope .+ x / 1e4 .* min.(1, V.n ./ 120)')     # терпеливее (x < 0) или торопливее; у самого срока поправки нет
variants = Dict("V-3" => (shift(V, -0.3), (;)), "V-6" => (shift(V, -0.6), (;)), "V-10" => (shift(V, -1.0), (;)), "V+3" => (shift(V, 0.3), (;)), "B50" => (V, (; B = 40)),
    "V" => (V, (;)), "myopic" => (nothing, (;)), "V24" => (V, (; B = 24)), "V6" => (V, (; B = 6)), "H3" => (V, (; B = 5, H = 3)), "VL8" => (V, (; layers = 8)))
io = open(joinpath(ROOT, "results", "dev_model_$(Int(len))_$(Int(Q))_dt$(Int(dt))$(get(ENV, "RTAG", ""))_$W.csv"), "w"); println(io, HEAD)
for (i, T0) in enumerate(windows(d, len))
    i % K == W - 1 || continue
    pool = without_interval(full, d, T0 - len, T0 + 2len)
    for name in ARGS[7:end], side in 1:2
        v, kw = variants[name]
        row(io, day, name, Q, T0, side, 1, run_exec(model(pool, v, Q; kw...), d, ph, T0, N, side, Q; dt, seed = i))
    end
    flush(io)
end
close(io)
