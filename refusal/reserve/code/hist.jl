# Накопитель по годам: julia hist.jl РАЙОН ЗАПАС_В_ШАГАХ ГОД1 ГОД2 ФАЙЛ. Прогноз — среднее за 28 суток. Твёрдая цена года — средняя обычная цена прошлого года.
include("store.jl")
const H0 = Date(2007, 1, 1); hx(s) = Dates.value(Date(s) - H0) + 1
function loadh(area)
    r(x) = readdlm(joinpath(DIR, "data", "hist_$(area)_$x.csv"), ',', Float64); p = r("price"); n = size(p, 1); A = r("cl"); f = Dict(:среднее => [A[d, 24(k-1)+h] for h in 1:24, k in 1:KK, d in 1:n])
    C = r("call"); e = [C[d, 2+9(h-1)+i] for i in 1:4, h in 1:24, d in 1:n]; m = [C[d, 2+9(h-1)+4+i] for i in 1:4, h in 1:24, d in 1:n]; b = [C[d, 2+9(h-1)+9] for h in 1:24, d in 1:n]
    return Data(n, permutedims(p), f, C[:, 1] .> 0, C[:, 2], e, m, b)
end
# Цена опциона до торговли: Σ p·max(q,0)·min(v,x) при v = 50 МВт по тем же сценариям вызова, что у модели
function option_price(O, X, D)
    cal = [d for d in pick(max(1, D - 1 - O.callspan), D - 2, 20) if X.ok[d]]; lev = mean(@view X.f[:среднее][:, 1, D]); s = 0.0
    for d in cal; E = sum(@view X.e[4, :, d]); E > 0 || continue; prem = sum(X.m[4, h, d] - X.e[4, h, d] * X.p[h, d] for h in 1:24) / E; a = lev + prem; s += E * max(a - (isnan(O.pay) ? a : O.pay), 0.0); end
    return isempty(cal) ? 0.0 : s / length(cal)
end
function main()
    area, N, y1, y2, out = ARGS[1], parse(Int, ARGS[2]), parse(Int, ARGS[3]), parse(Int, ARGS[4]), ARGS[5]; X = loadh(area); rule = N == 81 ? :половина : :цена
    open(out, "w") do io
        println(io, "area,N,year,pay,method,total,offer,called,short,contract,mean_price,mean_cap,option_price")
        for y in y1:y2
            D1, D2 = hx("$y-01-01"), hx("$y-12-31"); prev = [d for d in hx("$(y-1)-01-01"):D1-1 if X.ok[d]]; π0 = mean(X.p[:, prev]); good = [d for d in D1:D2 if X.ok[d]]
            for (pn, pay) in (("рынок", NaN), ("твёрдая", π0))
                rows = [("точное", Opt(; N, pay, src = :среднее)), ("отказ", Opt(; N, pay, src = :среднее, model = :отказ)), ("строка", Opt(; N, pay, src = :среднее, model = :строка)), ("правило 50", Opt(; N, pay, src = :среднее, plan = rule, v0 = 4)), ("правило 0", Opt(; N, pay, src = :среднее, plan = rule, v0 = 0))]
                for (m, O) in rows
                    r = simulate(O, X, D1, D2); op = m == "отказ" ? sum(option_price(O, X, d) for d in good) : 0.0
                    @printf(io, "%s,%d,%d,%s,%s,%.0f,%.2f,%.0f,%.0f,%.1f,%.1f,%.2f,%.0f\n", area, N, y, pn, m, r.total, mean(r.v), r.called, r.short, π0, mean(X.p[:, good]), mean(X.κ[good]), op)
                end
                flush(io)
            end
        end
    end
end
main()
