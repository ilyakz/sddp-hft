# Симулятор и метрики. Симулятор не знает, как устроена стратегия: она получает состояние
# и прошлые доходности, отдаёт позиции, а он считает настоящие деньги в штуках акций.
#
# Порядок событий на неделе: на закрытии даты решения d стратегия видит цены ≤ d и назначает
# сделки в штуках; исполняются они на закрытии дня d + lag по его ценам с комиссией c.
# При lag = 1 решение не пользуется ценой, по которой исполняется.

using Random, Statistics

struct Path
    tickers::Vector{String}
    dates::Vector{Date}          # даты исполнения e_1..e_K и дата конечной оценки
    r::Vector{Float64}           # чистая доходность периодов 1..K
    cost::Vector{Float64}        # комиссия периода как доля богатства в начале периода
    traded::Vector{Float64}      # объём сделок на дате e_k (покупки + продажи) как доля богатства
    weights::Matrix{Float64}     # доли после сделки: K × (N + 1), последняя колонка — деньги
end

function simulate(mkt::Market, u::Vector{Int}, decide; first_g::Int, last_g::Int = length(mkt.grid) - 1,
        lag::Int = 1, c::Float64 = 0.001)
    P = mkt.P[:, u]
    Rw = weekly_returns(mkt)[:, u]
    n, N = size(P)
    q = zeros(N)
    cash = 1.0
    K = last_g - first_g + 1
    wealth_e = zeros(K)
    costs = zeros(K)
    traded = zeros(K)
    weights = zeros(K, N + 1)
    dates = Vector{Date}(undef, K + 1)
    for (k, g) in enumerate(first_g:last_g)
        d = mkt.grid[g]
        e = min(d + lag, n)
        x = q .* P[d, :]
        W = sum(x) + cash
        y, _ = decide(g, x ./ W, cash / W, @view Rw[1:g-1, :])
        Δ = ((y .- x ./ W) .* W) ./ P[d, :]
        Δ[abs.(Δ .* P[d, :]) .< 1e-7 * W] .= 0.0
        buys = max.(Δ, 0.0) .* P[e, :]
        sells = max.(-Δ, 0.0) .* P[e, :]
        avail = cash + (1 - c) * sum(sells)
        need = (1 + c) * sum(buys)
        scale = need > avail ? avail / need : 1.0   # цена могла вырасти за день исполнения
        q .+= scale .* max.(Δ, 0.0) .- max.(-Δ, 0.0)
        q .= max.(q, 0.0)                          # продажа всей позиции может дать −1e-17
        cash = max(avail - scale * need, 0.0)
        wealth_e[k] = sum(q .* P[e, :]) + cash
        costs[k] = c * (scale * sum(buys) + sum(sells))
        traded[k] = (scale * sum(buys) + sum(sells)) / wealth_e[k]
        weights[k, 1:N] .= (q .* P[e, :]) ./ wealth_e[k]
        weights[k, N+1] = cash / wealth_e[k]
        dates[k] = mkt.dates[e]
    end
    final = mkt.grid[last_g+1]
    Wf = sum(q .* P[final, :]) + cash
    dates[K+1] = mkt.dates[final]
    W_seq = vcat(1.0, wealth_e[2:end], Wf)    # начало: 1 до входа, поэтому вход входит в первый период
    r = W_seq[2:end] ./ W_seq[1:end-1] .- 1
    cost = [(k == 1 ? costs[1] + (K > 1 ? costs[2] : 0.0) : (k < K ? costs[k+1] : 0.0)) / W_seq[k] for k in 1:K]
    return Path(mkt.tickers[u], dates, r, cost, traded, weights)
end

# ---------- Метрики ----------

max_drawdown(r) = begin
    w = 1.0; peak = 1.0; dd = 0.0
    for x in r
        w *= 1 + x
        peak = max(peak, w)
        dd = max(dd, 1 - w / peak)
    end
    dd
end

"Среднее худших долей β: дробный атом учитывается с весом. Отрицательное значение — убыток."
function avar(r::AbstractVector{<:Real}, β::Real)
    s = sort(r)
    n = length(s)
    m = β * n
    k = floor(Int, m)
    total = sum(@view s[1:k])
    k < n && m > k && (total += (m - k) * s[k+1])
    return total / m
end

const METRICS = (
    mean_ann = (r, cost, tr) -> 52 * mean(r),
    vol_ann = (r, cost, tr) -> sqrt(52) * std(r),
    sharpe = (r, cost, tr) -> sqrt(52) * mean(r) / std(r),
    mdd = (r, cost, tr) -> max_drawdown(r),
    avar10 = (r, cost, tr) -> avar(r, 0.10),
    turnover_ann = (r, cost, tr) -> 52 * mean(tr),
    cost_ann = (r, cost, tr) -> 52 * mean(cost),
)

"""
Объём сделок без первого входа: вход обязателен для всех и не отличает стратегии,
комиссия за него остаётся в доходности.
"""
exit_entry(p::Path) = vcat(0.0, p.traded[2:end])

metrics_point(p::Path) = (; (k => f(p.r, p.cost, exit_entry(p)) for (k, f) in pairs(METRICS))...)

"Индексы круговой блочной выборки: блоки длины `b` со случайным началом."
function block_indices(n::Int, b::Int, rng)
    out = Vector{Int}(undef, n)
    i = 1
    while i <= n
        s = rand(rng, 1:n)
        for j in 0:b-1
            i > n && break
            out[i] = mod1(s + j, n)
            i += 1
        end
    end
    return out
end

"""
Парный блочный бутстрап: одни и те же индексы для всех стратегий, поэтому разницы между
стратегиями считаются на одних и тех же неделях. Возвращает матрицу значений B × метрики
для каждой стратегии.
"""
function bootstrap_paths(paths::Dict{String,Path}; B::Int = 5000, b::Int = 4, seed::Int = 20261107)
    names_m = collect(keys(METRICS))
    n = length(first(values(paths)).r)
    rng = MersenneTwister(seed)
    draws = [block_indices(n, b, rng) for _ in 1:B]
    out = Dict{String,Matrix{Float64}}()
    for (name, p) in paths
        tr = exit_entry(p)
        M = zeros(B, length(names_m))
        for (i, idx) in enumerate(draws)
            for (j, m) in enumerate(names_m)
                M[i, j] = METRICS[m](p.r[idx], p.cost[idx], tr[idx])
            end
        end
        out[name] = M
    end
    return out, names_m
end

ci(v; level = 0.95) = (quantile(v, (1 - level) / 2), quantile(v, 1 - (1 - level) / 2))

"Доля бутстрап-выборок, где разница ≤ 0: простая односторонняя мера того, насколько она случайна."
share_nonpositive(v) = mean(v .<= 0)

# ---------- Сохранение ----------

function write_path_csv(file::String, p::Path)
    open(file, "w") do io
        println(io, "date_start,date_end,net_return,cost,traded,", join(p.tickers, ","), ",CASH")
        for k in eachindex(p.r)
            println(io, p.dates[k], ",", p.dates[k+1], ",", p.r[k], ",", p.cost[k], ",", p.traded[k], ",",
                join(p.weights[k, :], ","))
        end
    end
end

function read_path_csv(file::String)
    lines = readlines(file)
    head = split(lines[1], ',')
    tick = String.(head[6:end-1])
    n = length(lines) - 1
    dates = Vector{Date}(undef, n + 1)
    r, cost, traded = zeros(n), zeros(n), zeros(n)
    w = zeros(n, length(tick) + 1)
    for (k, line) in enumerate(lines[2:end])
        f = split(line, ',')
        dates[k] = Date(f[1])
        dates[k+1] = Date(f[2])
        r[k], cost[k], traded[k] = parse.(Float64, f[3:5])
        w[k, :] .= parse.(Float64, f[6:end])
    end
    return Path(tick, dates, r, cost, traded, w)
end
