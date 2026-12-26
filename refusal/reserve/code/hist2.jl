# Проверки после рецензии (описательно): julia hist2.jl РАЙОН ЗАПАС ВАРИАНТ ГОД1 ГОД2 ФАЙЛ
# штраф375, штраф750 — рынок с доплатой за недопоставку; день — договорная цена обновляется каждый день (среднее 28 суток); наценка — твёрдая цена x1,5; пятая — до накопителя доходит пятая часть вызовов;
# покупка — резерв только в дни, когда оператор купил в среднем не меньше 50 МВт; правила — четыре простых правила на рынке
A0 = copy(ARGS); empty!(ARGS); append!(ARGS, [A0[1], A0[2], "2000", "1999", tempname()])
s0 = replace(read(joinpath(@__DIR__, "hist.jl"), String), "include(\"store.jl\")" => "include(\"store2.jl\")"); include_string(@__MODULE__, s0, joinpath(@__DIR__, "hist.jl"))
function sim2(O, X, D1, D2; daily = false, avail = nothing)
    B = buffers(O.N); R = (O.N - 1) / 2; tot = 0.0; sh = 0.0; ca = 0.0; v = 0.0; O1 = Opt(; N = O.N, pay = O.pay, src = O.src, model = O.model, extra = O.extra, vmax = 1)
    for D in D1:D2
        X.ok[D] || continue; O2 = daily ? Opt(; N = O.N, pay = mean(@view X.p[:, D-28:D-1]), src = O.src, model = O.model, extra = O.extra) : O
        O.plan === :полная && avail !== nothing && !avail[D] && (O2 = O1)
        vi, plan = decide(O2, X, D, R, B); y, R, s, c = settle(O2, X, D, R, vi, plan); tot += y; sh += s; ca += c; v += Δ * (vi - 1)
    end
    return tot + (R - (O.N - 1) / 2) * Δ * η * mean(@view X.p[:, D2-27:D2]), v / (D2 - D1 + 1), ca, sh
end
function main2()
    area, N, var, y1, y2, out = A0[1], parse(Int, A0[2]), A0[3], parse(Int, A0[4]), parse(Int, A0[5]), A0[6]; X = loadh(area)
    if var == "пятая"; F = readdlm(joinpath(DIR, "data", "hist5_$(area)_call.csv"), ',', Float64); n = X.n; X = Data(n, X.p, X.f, X.ok, X.κ, [F[d, 2+9(h-1)+i] for i in 1:4, h in 1:24, d in 1:n], [F[d, 2+9(h-1)+4+i] for i in 1:4, h in 1:24, d in 1:n], [F[d, 2+9(h-1)+9] for h in 1:24, d in 1:n]); end
    av = var == "покупка" ? vec(readdlm(joinpath(DIR, "data", "hist_$(area)_bought.csv"))) .>= 50 : nothing
    open(out, "w") do io
        for y in y1:y2
            D1, D2 = hx("$y-01-01"), hx("$y-12-31"); π0 = mean(X.p[:, [d for d in hx("$(y-1)-01-01"):D1-1 if X.ok[d]]])
            J = var == "правила" ? [("$(r)$(v)", Opt(; N, src = :среднее, plan = r, v0 = v)) for r in (:половина, :цена) for v in (0, 4)] :
                [(m, Opt(; N, src = :среднее, model = Symbol(m), pay = startswith(var, "штраф") ? NaN : var == "наценка" ? 1.5π0 : π0, extra = var == "штраф375" ? 375.0 : var == "штраф750" ? 750.0 : 0.0)) for m in ("отказ", "строка")]
            for (m, O) in J; t, v, c, s = sim2(O, X, D1, D2; daily = var == "день", avail = av); @printf(io, "%s,%d,%s,%d,%s,%.0f,%.2f,%.0f,%.0f\n", area, N, var, y, m, t, v, c, s); end
            flush(io)
        end
    end
end
main2()
