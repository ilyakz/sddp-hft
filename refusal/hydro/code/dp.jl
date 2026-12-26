# Точный расчёт на сетке и проверка на пути. Модели: точное, отказ, строка, слой. Энергия в МВт·ч, деньги в евро.
using Printf, Random, DelimitedFiles, Dates, Statistics
const DIR = dirname(@__DIR__); const PW, NV, DV, CF = 100.0, 10, 5.0, 0.45     # мощность, число ступеней резерва, ступень, средняя загрузка
struct Day; date::Date; s::NTuple{6,Float64}; n::NTuple{10,Float64}; b::NTuple{10,Float64}; k::Float64; w::Float64; end
function load(area, part)
    A, _ = readdlm(joinpath(DIR, "data", "$(area)_$part.csv"), ',', header = true)
    return [Day(Date(string(r[1])), Tuple(Float64.(r[2:7])), Tuple(Float64.(r[8:17])), Tuple(Float64.(r[18:27])), Float64(r[28]), Float64(r[29]) * PW * 24 * CF) for r in eachrow(A)]
end
# условия договора: pay = :рынок (NaN) — вызов оплачен по цене рынка; число — твёрдая цена; ks — множитель платы за готовность
# fine: цена докупки недопоставленной энергии; NaN — средняя рыночная цена вызова в эти сутки
struct Deal; pay::Float64; ks::Float64; fine::Float64; end
Deal(p, ks) = Deal(p === :рынок ? NaN : p, ks, NaN)
fine(D, d) = isnan(D.fine) ? (z = sum(d.n); z > 0 ? sum(d.b) / z : 0.0) : D.fine
price(D, d, j) = isnan(D.pay) ? (d.n[j] > 0 ? d.b[j] / d.n[j] : 0.0) : D.pay
# Что модель обязана и что вправе поставить при резерве v: обязательная часть (энергия, деньги) и список (цена, энергия) по выбору, от дорогих к дешёвым
function menu(mode, D, d, v)
    E = 0.0; money = 0.0; L = Tuple{Float64,Float64}[]
    for j in 1:NV
        d.n[j] > 0 || continue
        x = DV * j; full = d.n[j] * min(v, x); share = d.n[j] * v * j / NV; p = price(D, d, j)
        must = mode === :точное ? full : mode === :отказ ? 0.0 : share; can = mode === :слой ? share : full
        E += must; money += must * p; can > must && push!(L, (p, can - must))
    end
    for i in 1:6; push!(L, (d.s[i], 4.0 * (PW - v))); end
    sort!(L, by = first, rev = true); return E, money, L
end
@inline function interp(V, R, h, i)          # V[точка запаса, i]
    z = R / h; a = min(floor(Int, z), size(V, 1) - 2); q = z - a; return (1 - q) * V[a+1, i] + q * V[a+2, i]
end
# Лучший выбор: сколько воды пустить на продажу. best[R', 1] — ценность запаса вместе с лучшим резервом на завтра
function choose(best::AbstractMatrix{Float64}, h::Float64, S::Float64, R::Float64, w::Float64, E::Float64, money::Float64, L::Vector{Tuple{Float64,Float64}}, fn::Float64)
    av = R + w - E
    av < 0 && return fn * av + money + best[1, 1], 0.0
    arg = min(S, av); top = money + interp(best, arg, h, 1); W = 0.0; rev = money
    for (p, c) in L
        c2 = min(c, av - W); c2 <= 0 && break
        # точки сетки запаса внутри этой ступени, потом её конец
        for g in ceil(Int, (av - W - c2) / h):min(floor(Int, (av - W) / h), floor(Int, S / h + 1e-9))
            Rn = g * h; q = rev + p * (av - Rn - W) + best[g+1, 1]
            if q > top; top = q; arg = Rn; end
        end
        W += c2; rev += p * c2; Rn = min(S, max(0.0, av - W)); q = rev + interp(best, Rn, h, 1)
        if q > top; top = q; arg = Rn; end
        c2 < c && break
    end
    return top, arg
end
window(tr, date) = (y = dayofyear(date); I = [i for i in 1:length(tr)-1 if (z = abs(dayofyear(tr[i].date) - y); min(z, 365 - z) <= 21)]; I[1:2:end])
struct Case; tr::Vector{Day}; S::Float64; h::Float64; WT::Float64; D::Deal; end
Case(area, days, D; h = 200.0) = (tr = load(area, "train"); S = days * CF * PW * 24; Case(tr, S, S / ceil(S / h), mean(mean(d.s) for d in tr), D))
reserve_best(C, V, k) = (N = size(V, 1); B = Matrix{Float64}(undef, N, 2); for r in 1:N; q, a = findmax(@view(V[r, :]) .+ [24 * C.D.ks * k * DV * (i - 1) for i in 1:NV+1]); B[r, 1] = q; B[r, 2] = a; end; B)
function solve(C, mode, dates)      # V[t] — ценность перед днём t (сценарий дня ещё не известен)
    T = length(dates); N = round(Int, C.S / C.h) + 1; V = Vector{Matrix{Float64}}(undef, T + 1); V[T+1] = [C.WT * C.h * (r - 1) for r in 1:N, _ in 1:NV+1]
    for t in T:-1:1
        W = zeros(N, NV + 1); I = window(C.tr, dates[t])
        for i in I
            d = C.tr[i]; B = t == T ? V[T+1][:, 1:1] : reserve_best(C, V[t+1], C.tr[i+1].k)
            for v in 1:NV+1
                E, money, L = menu(mode, C.D, d, DV * (v - 1))
                for r in 1:N; W[r, v] += choose(B, C.h, C.S, C.h * (r - 1), d.w, E, money, L, fine(C.D, d))[1]; end
            end
        end
        V[t] = W ./ length(I)
    end
    return V
end
# Проверка: исполнение всегда принудительное, решения — по функции ценности данной модели. path[t], k_{t+1} из path[t+1]
function replay(C, V, path; R0 = C.S / 2)
    T = length(path); R, v = R0, 0.0; daily = zeros(T); offer = zeros(T); Rs = zeros(T); called = 0.0; short = 0.0
    for t in 1:T
        d = path[t]; B = t == T ? V[T+1][:, 1:1] : reserve_best(C, V[t+1], path[t+1].k)
        E, money, L = menu(:точное, C.D, d, v); q, Rn = choose(B, C.h, C.S, R, d.w, E, money, L, fine(C.D, d)); cont = interp(B, Rn, C.h, 1)
        daily[t] = q - cont; called += E; short += max(0, E - R - d.w)
        if t < T; k = path[t+1].k; vals = [interp(V[t+1], Rn, C.h, i) + 24 * C.D.ks * k * DV * (i - 1) for i in 1:NV+1]; v = DV * (argmax(vals) - 1); daily[t] += 24 * C.D.ks * k * v; offer[t] = v; end
        R = Rn; Rs[t] = R
    end
    daily[T] += C.WT * R
    return (; total = sum(daily), daily, offer, Rs, called, short)
end
