# Разведка после просмотра результата: julia extra.jl РАЙОН ЗАПАС. Договорная цена обновляется каждый день (средняя обычная цена за 28 суток); чужой прогноз (выпущен 14 суток назад)
include("store.jl")
function main()
    area, N = ARGS[1], parse(Int, ARGS[2]); X = load(area, "test"); D1, D2 = didx("2026-01-01"), didx("2026-12-20"); X.f[:чужой] = cat(zeros(24, KK, 14) .+ X.f[:прогноз][:, :, 1:14], X.f[:прогноз][:, :, 1:end-14], dims = 3); B = buffers(N)
    open(joinpath(DIR, "results", "extra_$(area)_$N.csv"), "w") do io
        println(io, "area,N,pay,method,date,profit,v,price")
        for (pn, m, model, src) in (("свежая", "строка", :строка, :прогноз), ("свежая", "отказ", :отказ, :прогноз), ("свежая", "полная", :точное, :прогноз), ("рынок", "полная", :точное, :прогноз), ("рынок", "чужой прогноз", :точное, :чужой), ("рынок", "среднее28", :точное, :среднее))
            R = (N - 1) / 2
            for D in D1:D2
                c = mean(@view X.p[:, D-28:D-1]); O = Opt(; N, model, src, pay = pn == "свежая" ? c : NaN); vi, plan = decide(O, X, D, R, B); y, R, _, _ = settle(O, X, D, R, vi, plan); D == D2 && (y += (R - (N - 1) / 2) * Δ * η * mean(@view X.p[:, D2-27:D2]))
                @printf(io, "%s,%d,%s,%s,%s,%.4f,%.1f,%.2f\n", area, N, pn, m, D0 + Day(D - 1), y, Δ * (vi - 1), c)
            end
        end
    end
end
main()
