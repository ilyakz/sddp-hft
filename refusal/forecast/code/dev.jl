include("store.jl"); X = load(ARGS[1], "train"); a, b = didx("2025-05-01"), didx("2025-12-31"); base = mean(X.p[:, didx("2024-12-01"):didx("2025-04-30")])
simulate(Opt(N = 81), X, a, a + 2)
for N in parse.(Int, split(ARGS[2], ",")), pay in (NaN, base)
    for (nm, O) in ("точное знание цен" => Opt(; N, pay, src = :точно), "полная+прогноз" => Opt(; N, pay), "полная+без погоды" => Opt(; N, pay, src = :безпогоды), "полная+среднее" => Opt(; N, pay, src = :среднее), "один сценарий" => Opt(; N, pay, plan = :один),
        "отказ" => Opt(; N, pay, model = :отказ), "строка" => Opt(; N, pay, model = :строка), "отказ, без прогноза" => Opt(; N, pay, model = :отказ, src = :среднее),
        (("правило $q v=$(v0*12.5) $s" => Opt(; N, pay, plan = q, v0, src = s)) for q in (:цена, :половина) for v0 in (0, 2, 4) for s in (:прогноз, :среднее))...)
        t = @elapsed r = simulate(O, X, a, b); @printf("%s N=%d %s %-34s %8.3f млн  v %.1f  вызвано %.0f  непоставка %.0f  %.1f с\n", ARGS[1], N, isnan(pay) ? "рынок" : "твёрд", nm, r.total / 1e6, mean(r.v), r.called, r.short, t)
    end
end
