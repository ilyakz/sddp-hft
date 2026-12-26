# Решения одного года для независимой проверки: julia dump.jl РАЙОН ЗАПАС ГОД
A0 = copy(ARGS); empty!(ARGS); append!(ARGS, [A0[1], A0[2], "2000", "1999", tempname()]); include("hist.jl")
let area = A0[1], N = parse(Int, A0[2]), y = parse(Int, A0[3]); X = loadh(area); B = buffers(N); D1, D2 = hx("$y-01-01"), hx("$y-12-31"); π0 = mean(X.p[:, [d for d in hx("$(y-1)-01-01"):D1-1 if X.ok[d]]])
    open(joinpath(DIR, "results", "part", "dump_$(area)_$(N)_$y.csv"), "w") do io
        for (pn, pay) in (("рынок", NaN), ("твёрдая", π0)), m in (:точное, :отказ, :строка)
            O = Opt(; N, pay, src = :среднее, model = m); R = (N - 1) / 2
            for D in D1:D2; vi, plan = decide(O, X, D, R, B); y_, R, _, _ = settle(O, X, D, R, vi, plan); println(io, join((pn, m, H0 + Day(D - 1), Δ * (vi - 1), join(plan, ' ')), ';')); end
        end
    end
end
