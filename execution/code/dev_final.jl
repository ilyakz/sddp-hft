# Обучающий день, начала каждые 5 минут: выбор простого правила-соперника и главная настройка модели. julia dev_final.jl ЧАСТЬ ИЗ Q
include("value.jl")
W, K, Q = parse(Int, ARGS[1]), parse(Int, ARGS[2]), parse(Float64, ARGS[3]); TAG = get(ENV, "TAG", ""); day = "2026-05-01"; len = 900.0; N = 180
d = load_day(day); ph = phantom_mask(d); full = full_day_pool(d, DT); V = read_value([day])
rules = Any[("стоять $off", peg(Q, N, off, Inf)) for off in 0:4]
for off in 0:2, m in 2:(5-off); push!(rules, ("поровну $m с $off", split_peg(m, off))); end
io = open(joinpath(ROOT, "results", "dev_final$(TAG)_$(Int(Q))_$W.csv"), "w"); println(io, HEAD)
for (i, T0) in enumerate(windows(d, len, 300.0))
    i % K == W - 1 || continue
    pool = without_interval(full, d, T0 - 300, T0 + len + 300)
    for side in 1:2
        TAG == "" && for (name, f) in rules; row(io, day, name, Q, T0, side, 0, run_exec(f, d, ph, T0, N, side, Q)); end
        for (name, kw) in (TAG == "" ? (("V", (;)),) : (("Vs", (;)), ("Vs слоёв 8", (; layers = 8)), ("Vs B24", (; B = 24)), ("Vs H3", (; B = 5, H = 3)), ("Vs слоёв 8 B24", (; layers = 8, B = 24))))
            row(io, day, name, Q, T0, side, 1, run_exec(model(pool, V, Q; kw...), d, ph, T0, N, side, Q; seed = i))
        end
    end
    flush(io)
end
close(io)
