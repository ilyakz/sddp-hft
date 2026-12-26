# Главный прогон: julia main.jl РАЙОН ЗАПАС_В_ШАГАХ train|test. Суточные ряды и принятые решения в results/daily_*.csv
include("store.jl")
function main()
    area, N, part = ARGS[1], parse(Int, ARGS[2]), ARGS[3]; X = load(area, part); D1, D2 = part == "train" ? (didx("2025-05-01"), didx("2025-12-31")) : (didx("2026-01-01"), didx("2026-12-20"))
    π0 = part == "train" ? mean(X.p[:, didx("2024-12-01"):didx("2025-04-30")]) : mean(X.p[:, didx("2025-01-01"):didx("2025-12-31")]); rule = N == 81 ? :половина : :цена      # правило и v = 50 выбраны на 2025 годе
    J = Tuple{String,String,Opt}[]
    for (pn, pay) in (("рынок", NaN), ("твёрдая", π0))
        for (m, O) in (("полная", Opt(; N, pay)), ("полная, среднее28", Opt(; N, pay, src = :среднее)), ("полная, без погоды", Opt(; N, pay, src = :безпогоды)), ("один сценарий", Opt(; N, pay, plan = :один)), ("правило", Opt(; N, pay, plan = rule, v0 = 4)),
            ("правило, среднее28", Opt(; N, pay, plan = rule, v0 = 4, src = :среднее)), ("точное знание цен", Opt(; N, pay, src = :точно)), ("отказ", Opt(; N, pay, model = :отказ)), ("строка", Opt(; N, pay, model = :строка)),
            ("отказ, среднее28", Opt(; N, pay, model = :отказ, src = :среднее)), ("строка, среднее28", Opt(; N, pay, model = :строка, src = :среднее))); push!(J, (pn, m, O)); end
        for (m, O) in (("полная", Opt(; N, pay, fine = 500.0)), ("отказ", Opt(; N, pay, fine = 500.0, model = :отказ)), ("строка", Opt(; N, pay, fine = 500.0, model = :строка))); push!(J, (pn * "+500", m, O)); end
    end
    for (m, O) in (("полная", Opt(; N, vmax = 1)), ("полная, среднее28", Opt(; N, vmax = 1, src = :среднее)), ("полная, без погоды", Opt(; N, vmax = 1, src = :безпогоды)), ("один сценарий", Opt(; N, vmax = 1, plan = :один)), ("правило", Opt(; N, plan = rule, v0 = 0)), ("точное знание цен", Opt(; N, vmax = 1, src = :точно))); push!(J, ("без резерва", m, O)); end
    B = buffers(N)
    open(joinpath(DIR, "results", "daily_$(part)_$(area)_$N.csv"), "w") do io
        println(io, "area,N,pay,method,date,profit,v,R0,short,called,plan")
        for (pn, m, O) in J
            R = (N - 1) / 2
            for D in D1:D2
                X.ok[D] || (println(io, "$area,$N,$pn,\"$m\",$(D0 + Day(D - 1)),0,0,$R,0,0,"); continue)
                vi, plan = decide(O, X, D, R, B); y, R2, s, c = settle(O, X, D, R, vi, plan)
                D == D2 && (y += (R2 - (N - 1) / 2) * Δ * η * mean(@view X.p[:, D2-27:D2]))
                @printf(io, "%s,%d,%s,\"%s\",%s,%.4f,%.1f,%.6f,%.3f,%.3f,%s\n", area, N, pn, m, D0 + Day(D - 1), y, Δ * (vi - 1), R, s, c, join(plan, ' ')); R = R2
            end
        end
    end
end
main()
