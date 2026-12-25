# Обучающий день: простые правила. julia dev_rules.jl ДЕНЬ ДЛИНА Q ПЕРИОД ЧАСТЬ ИЗ
include("runs.jl")
day, len, Q, dt, W, K = ARGS[1], parse(Float64, ARGS[2]), parse(Float64, ARGS[3]), parse(Float64, ARGS[4]), parse(Int, ARGS[5]), parse(Int, ARGS[6])
d = load_day(day); ph = phantom_mask(d); N = round(Int, len / dt)
rules = Any[("сразу", at_once), ("равномерно", twap(Q, N, N ÷ 15))]
for off in 0:4; push!(rules, ("стоять $off", peg(Q, N, off, Inf))); end
for a in 0:2, b in (a+1):4, thr in (0.2, 0.4, 0.6); push!(rules, ("перекос $a $b $thr", peg_imb(Q, a, b, thr))); end
for off in 2:4, z in (0.0, 0.5, 0.8); push!(rules, ("срок $off $z", peg_time(Q, N, off, z))); end
io = open(joinpath(ROOT, "results", "dev_rules_$(Int(len))_$(Int(Q))_dt$(Int(dt))_$W.csv"), "w"); println(io, HEAD)
for (i, T0) in enumerate(windows(d, len)), (name, f) in rules, side in 1:2
    i % K == W - 1 && row(io, day, name, Q, T0, side, 0, run_exec(f, d, ph, T0, N, side, Q; dt))
end
close(io)
