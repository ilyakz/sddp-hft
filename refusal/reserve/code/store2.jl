# Копия store.jl с доплатой за недопоставку (extra). Добавлено после рецензии.
# Накопитель, который продаёт энергию на завтра по прогнозу и обещает резерв с обязательным вызовом.
# Мощность 100 МВт, КПД полного цикла 0,85, шаг запаса 12,5 МВт·ч, резерв v из 0; 12,5; 25; 37,5; 50 МВт на все сутки.
using Printf, DelimitedFiles, Statistics, Random, Dates
const DIR = dirname(@__DIR__); const Δ, AP, η, KK, D0 = 12.5, 8, sqrt(0.85), 6, Date(2023, 11, 1)
didx(s) = Dates.value(Date(s) - D0) + 1          # строка таблицы для даты
struct Data; n::Int; p::Matrix{Float64}; f::Dict{Symbol,Array{Float64,3}}; ok::Vector{Bool}; κ::Vector{Float64}; e::Array{Float64,3}; m::Array{Float64,3}; b::Matrix{Float64}; end
function load(area, part)
    r(x) = readdlm(joinpath(DIR, "data", "$(part)_$(area)_$x.csv"), ',', Float64); p = r("price"); n = size(p, 1); f = Dict{Symbol,Array{Float64,3}}()
    for (s, nm) in ((:прогноз, "fc"), (:безпогоды, "fcnw"), (:среднее, "cl")); A = r(nm); f[s] = [A[d, 24(k-1)+h] for h in 1:24, k in 1:KK, d in 1:n]; end
    T = fill(-9999.0, 24, KK, n); for d in 1:n, k in 1:KK; d + k - 1 <= n && (T[:, k, d] = p[d+k-1, :]); end; f[:точно] = T
    C = r("call"); e = [C[d, 2+9(h-1)+i] for i in 1:4, h in 1:24, d in 1:n]; m = [C[d, 2+9(h-1)+4+i] for i in 1:4, h in 1:24, d in 1:n]; b = [C[d, 2+9(h-1)+9] for h in 1:24, d in 1:n]
    return Data(n, permutedims(p), f, C[:, 1] .> 0, C[:, 2], e, m, b)
end
# Настройки: запас в шагах; pay — твёрдая цена или NaN (рынок); fine — цена докупки или NaN (рынок)
Base.@kwdef struct Opt; N::Int; pay::Float64 = NaN; fine::Float64 = NaN; src::Symbol = :прогноз; model::Symbol = :точное; plan::Symbol = :полная; S::Int = 10; v0::Int = 0; revspan::Int = 120; callspan::Int = 56; ks::Float64 = 1.0; vmax::Int = 5; extra::Float64 = 0.0; end
@inline val(V, x) = x <= 0 ? V[1] : x >= length(V) - 1 ? V[end] : (a = floor(Int, x); q = x - a; (1 - q) * V[a+1] + q * V[a+2])
# один день по часам назад: U — ценность запаса на конец суток, g — ожидаемые цены, vi — ступень резерва (1 = 0 МВт)
function daydp!(U, T, g, vi, N; keep = nothing)
    lo = -(AP - (vi - 1))
    @inbounds for h in 24:-1:1
        fill!(T, -Inf); keep === nothing || fill!(@view(keep[:, h]), 0)
        for j in lo:AP
            c = j > 0 ? -g[h] * Δ * j / η : -g[h] * Δ * j * η
            if keep === nothing; @simd for r in max(1, 1 - j):min(N, N - j); T[r] = max(T[r], U[r+j] + c); end
            else; for r in max(1, 1 - j):min(N, N - j); q = U[r+j] + c; if q > T[r]; T[r] = q; keep[r, h] = j; end; end; end
        end
        copyto!(U, T)
    end
end
# Ценность конца суток с учётом вызовов: J — дни-сценарии вызова, lev — средняя цена суток по прогнозу
function after_calls!(Φ, V, O, X, J, lev, vi, one::Bool)
    N = O.N; fill!(Φ, 0.0); if vi == 1; copyto!(Φ, V); return; end
    i = vi - 1; w = 1 / length(J); Ē = one ? mean(sum(@view X.e[i, :, d]) for d in J) : 0.0
    for d in J
        E = sum(@view X.e[i, :, d]); prem = E > 0 ? sum(X.m[i, h, d] - X.e[i, h, d] * X.p[h, d] for h in 1:24) / E : 0.0; a = lev + prem
        E0 = O.model === :отказ ? 0.0 : O.model === :строка ? sum(@view X.b[:, d]) * i / 4 : E; pr = isnan(O.pay) ? a : O.pay; fn = (isnan(O.fine) ? a : O.fine) + O.extra
        one && (E = Ē; E0 = O.model === :точное ? Ē : min(E0, Ē))
        for r in 0:N-1
            q = -Inf
            # выбор исполненного объёма e в [E0, E]: концы и точки сетки между ними (функция между ними линейна)
            g(e) = (R = r - e / η / Δ; R < 0 ? pr * e + V[1] + fn * R * Δ * η : pr * e + val(V, R))
            q = max(g(E0), g(E)); if E > E0; for s in ceil(Int, r - E / η / Δ):floor(Int, r - E0 / η / Δ); s >= 0 && (q = max(q, g((r - s) * Δ * η))); end; end
            Φ[r+1] += w * q
        end
    end
end
pick(a, b, S) = a > b ? Int[] : unique(round.(Int, range(a, b, length = min(S, b - a + 1))))
# Решение для суток D при запасе R (в шагах). Возвращает ступень резерва и почасовой план на сетке от округлённого запаса
function decide(O, X, D, R, B)
    N = O.N; F = X.f[O.src]; T = B.T; U = B.U; f0 = @view F[:, 1, D]; cal = [d for d in pick(max(1, D - 1 - O.callspan), D - 2, 20) if X.ok[d]]       # вызовы известны по D-2
    m28 = mean(@view X.p[:, D-28:D-1]); V = B.V; one = O.plan === :один
    if O.plan in (:полная, :один)
        lam = mean(mean(@view F[:, k, D]) for k in 1:KK) * η; for r in 0:N-1; V[r+1] = lam * Δ * r; end
        for k in KK:-1:2
            fk = @view F[:, k, D]; lev = mean(fk); for vi in 1:O.vmax; after_calls!(@view(B.Φ[:, vi]), V, O, X, cal, lev, vi, one); end
            rev = (one || O.src in (:среднее, :точно)) ? [0] : pick(max(didx("2024-10-02"), D - 1 - O.revspan), D - k, O.S)       # поправка прогноза: d+k-1 <= D-1
            fill!(B.W, 0.0); nr = length(rev)
            for (s, d) in enumerate(rev)
                g = d == 0 ? collect(fk) : [fk[h] + F[h, 1, d+k-1] - F[h, k, d] for h in 1:24]; κ = O.ks * (one ? mean(X.κ[c] for c in cal) : X.κ[cal[mod1(s * 7, length(cal))]]); fill!(B.best, -Inf)
                for vi in 1:O.vmax; copyto!(U, @view(B.Φ[:, vi])); daydp!(U, T, g, vi, N); c = 24 * κ * Δ * (vi - 1); for r in 1:N; B.best[r] = max(B.best[r], U[r] + c); end; end
                B.W .+= B.best ./ nr
            end
            copyto!(V, B.W)
        end
    elseif O.plan === :цена            # простое правило: запас стоит столько, сколько средняя цена за 28 суток
        for r in 0:N-1; V[r+1] = m28 * η * Δ * r; end
    else                               # простое правило: к концу суток вернуться к половине запаса
        for r in 0:N-1; V[r+1] = m28 * η * Δ * r - 1e3 * Δ * abs(r - (N - 1) ÷ 2); end
    end
    top = -Inf; bv = 1; r0 = clamp(floor(Int, R + 1e-9), 0, N - 1); vs = O.plan in (:полная, :один) ? (1:O.vmax) : (O.v0+1:O.v0+1); plan = zeros(Int, 24)
    for vi in vs
        if O.plan in (:полная, :один); after_calls!(@view(B.Φ[:, vi]), V, O, X, cal, mean(f0), vi, one); copyto!(U, @view(B.Φ[:, vi])); else; copyto!(U, V); end
        daydp!(U, T, f0, vi, N; keep = B.K); q = U[r0+1] + 24 * O.ks * X.κ[D] * Δ * (vi - 1)
        if q > top; top = q; bv = vi; r = r0; for h in 1:24; plan[h] = B.K[r+1, h]; r += plan[h]; end; end
    end
    return bv, plan
end
buffers(N) = (; T = zeros(N), U = zeros(N), V = zeros(N), W = zeros(N), best = zeros(N), Φ = zeros(N, 5), K = zeros(Int, N, 24))
# Настоящий ход суток: план заявлен заранее, вызов обязателен, недостающее докупается
function settle(O, X, D, R, vi, plan)
    cash = 24 * O.ks * X.κ[D] * Δ * (vi - 1); short = 0.0; called = 0.0
    for h in 1:24
        p = X.p[h, D]; j = plan[h]; cash -= j > 0 ? p * Δ * j / η : p * Δ * j * η; R += j; a = p
        if vi > 1; e = X.e[vi-1, h, D]; if e > 0; m = X.m[vi-1, h, D]; a = m / e; cash += isnan(O.pay) ? m : O.pay * e; R -= e / η / Δ; called += e; end; end
        if R < 0; s = -R * Δ * η; fn = (isnan(O.fine) ? max(a, p) : max(O.fine, a, p)) + O.extra; cash -= fn * s; short += s; R = 0.0; end
        R = min(R, O.N - 1.0)
    end
    return cash, R, short, called
end
function simulate(O, X, D1, D2)
    B = buffers(O.N); R = (O.N - 1) / 2; T = D2 - D1 + 1; y = zeros(T); v = zeros(T); rs = zeros(T); sh = 0.0; ca = 0.0
    for t in 1:T; D = D1 + t - 1; X.ok[D] || (rs[t] = R; continue); vi, plan = decide(O, X, D, R, B); y[t], R, s, c = settle(O, X, D, R, vi, plan); v[t] = Δ * (vi - 1); rs[t] = R; sh += s; ca += c; end
    y[T] += (R - (O.N - 1) / 2) * Δ * η * mean(@view X.p[:, D2-27:D2]); return (; y, v, rs, short = sh, called = ca, total = sum(y))
end
