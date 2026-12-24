# Стратегии. Каждая — функция decide(g, x, cash, Rknown) -> (y, cash_new):
#   g       — номер даты решения на недельной сетке;
#   x, cash — текущие позиции и деньги в долях богатства (сумма равна 1);
#   Rknown  — недельные доходности выбранных активов, только завершившиеся к дате решения.
# Будущих данных у функции нет физически: симулятор передаёт срез Rknown.

using LinearAlgebra, Random, Statistics

# ---------- Преобразование сценариев ----------

"""
`:raw` — строки окна как есть. `:equal` — у всех активов среднее заменено общим средним окна:
модель видит только риск и связи между активами, а сигнала по доходности у неё нет.
"""
function prepare_scenarios(Rwin::AbstractMatrix{Float64}, means::Symbol)
    R = Matrix{Float64}(Rwin)
    means === :raw && return R
    means === :equal || error("неизвестный режим средних: $means")
    m = mean(R, dims = 1)
    return R .- m .+ mean(m)
end

# ---------- Сделка к целевым весам с учётом комиссии ----------

"""
Позиции после сделки к долям `w` (сумма долей ≤ 1) из позиций `x` при комиссии `c`:
находит богатство W после сделки из W = W_до − c·Σ|w·W − x| простой итерацией.
"""
function trade_to_weights(x::Vector{Float64}, cash::Float64, w::Vector{Float64}, c::Float64)
    W0 = sum(x) + cash
    W = W0
    for _ in 1:200
        Wnew = W0 - c * sum(abs.(w .* W .- x))
        abs(Wnew - W) < 1e-14 && (W = Wnew; break)
        W = Wnew
    end
    return w .* W, (1 - sum(w)) * W
end

# ---------- Простые стратегии ----------

"Покупка равными долями на первой дате, дальше без сделок."
function buy_and_hold(first_g::Int; c::Float64)
    return (g, x, cash, Rknown) -> begin
        g == first_g || return copy(x), cash
        N = length(x)
        return trade_to_weights(x, cash, fill(1 / N, N), c)
    end
end

"Равные веса, ребалансировка каждые `every` недель."
function equal_weight(first_g::Int; every::Int, c::Float64)
    return (g, x, cash, Rknown) -> begin
        (g - first_g) % every == 0 || return copy(x), cash
        N = length(x)
        return trade_to_weights(x, cash, fill(1 / N, N), c)
    end
end

"""
Минимальная дисперсия без коротких позиций и денег, ковариация выборочная по окну.
Точный перебор носителей: на подмножестве активов решение равно Σ⁻¹·1 с нормировкой,
лучшее из допустимых — глобальный оптимум. QP-решатель HiGHS здесь зависал, поэтому не используется.
"""
function minvar_weights(Rwin::AbstractMatrix{Float64})
    Σ = cov(Matrix{Float64}(Rwin))
    N = size(Σ, 1)
    N <= 16 || error("перебор носителей рассчитан на N ≤ 16, задано $N")
    best = zeros(N)
    bestvar = Inf
    for mask in 1:(2^N-1)
        S = [i for i in 1:N if (mask >> (i - 1)) & 1 == 1]
        z = Σ[S, S] \ ones(length(S))
        all(>(0), z) || continue
        w = z ./ sum(z)
        v = dot(w, Σ[S, S] * w)
        if v < bestvar
            bestvar = v
            best .= 0.0
            best[S] .= w
        end
    end
    return best
end

function min_variance(first_g::Int; L::Int, every::Int, c::Float64)
    return (g, x, cash, Rknown) -> begin
        (g - first_g) % every == 0 || return copy(x), cash
        w = minvar_weights(@view Rknown[end-L+1:end, :])
        return trade_to_weights(x, cash, w, c)
    end
end

"""
Импульс: `k` акций с лучшей средней доходностью за окно, равными долями, раз в `every` недель.
Добавлено после просмотра результатов: простое объяснение концентрации SDDP на исходных средних.
"""
function momentum_topk(first_g::Int; L::Int, k::Int, every::Int, c::Float64)
    return (g, x, cash, Rknown) -> begin
        (g - first_g) % every == 0 || return copy(x), cash
        m = vec(mean(@view(Rknown[end-L+1:end, :]), dims = 1))
        w = zeros(length(x))
        w[partialsortperm(m, 1:k; rev = true)] .= 1 / k
        return trade_to_weights(x, cash, w, c)
    end
end

# ---------- Близорукая задача: один шаг, та же мера риска и те же издержки ----------

"""
Один шаг: λ·AV@R + (1−λ)·E богатства через неделю. Прямая LP по Рокафеллару–Урясеву.
AV@R(β) для дохода: max_η η − E[(η − W)₊]/β.
"""
function myopic_lp(R::AbstractMatrix{Float64}, x::Vector{Float64}, cash::Float64;
        λ::Real, β::Real, c::Float64, rf::Float64 = 1.0)
    S, N = size(R)
    m = Model(LP_OPTIMIZER)
    @variable(m, y[1:N] >= 0)
    @variable(m, money >= 0)
    @variable(m, buy[1:N] >= 0)
    @variable(m, sell[1:N] >= 0)
    @variable(m, η)
    @variable(m, s[1:S] >= 0)
    @constraint(m, [i in 1:N], y[i] == x[i] + buy[i] - sell[i])
    @constraint(m, money == cash - (1 + c) * sum(buy) + (1 - c) * sum(sell))
    @expression(m, W[k in 1:S], sum(R[k, i] * y[i] for i in 1:N) + rf * money)
    @constraint(m, [k in 1:S], s[k] >= η - W[k])
    @objective(m, Max, (1 - λ) * sum(W) / S + λ * (η - sum(s) / (β * S)))
    optimize!(m)
    JuMP.termination_status(m) == MOI.OPTIMAL || error("myopic: $(JuMP.termination_status(m))")
    return max.(value.(y), 0.0), max(value(money), 0.0), objective_value(m)
end

function myopic(first_g::Int; L::Int, λ::Real, β::Real, c_train::Float64, retrain::Int = 4,
        means::Symbol = :raw)
    scen = Ref{Matrix{Float64}}()
    return (g, x, cash, Rknown) -> begin
        if (g - first_g) % retrain == 0
            scen[] = prepare_scenarios(@view(Rknown[end-L+1:end, :]), means)
        end
        y, money, _ = myopic_lp(scen[], x, cash; λ, β, c = c_train)
        return y, money
    end
end

# ---------- SDDP ----------

"""
SDDP со скользящим окном. На дате переобучения строится новая модель из окна `L` недель.
На остальных неделях сценарии те же, начальное состояние заменяется текущим и
выполняется ещё `polish` итераций: каты общие, но у новой точки они могут быть неплотными.
Применяется только решение первого этапа. `trade_every > 1` — торговля реже, чем раз в неделю.
"""
function sddp_rolling(first_g::Int; L::Int, T::Int = 12, λ::Real, β::Real, c_train::Float64,
        retrain::Int = 4, iters::Int = 150, polish::Int = 20, means::Symbol = :raw,
        seed::Int = 1, trade_every::Int = 1, trainlog::Vector{Any} = Any[])
    model = Ref{Any}(nothing)
    return (g, x, cash, Rknown) -> begin
        if (g - first_g) % retrain == 0
            Random.seed!(seed + 1000 * g)
            model[] = nothing   # память решателя освобождается только сборщиком мусора
            GC.gc()
            scen = prepare_scenarios(@view(Rknown[end-L+1:end, :]), means)
            model[] = build_model(scen; T, c = c_train, λ, β, x0 = x, cash0 = cash)
            t = @elapsed train!(model[]; iterations = iters, λ, β)
            push!(trainlog, (g = g, kind = :train, seconds = t, bound = upper_value(model[])))
        elseif (g - first_g) % trade_every == 0 && polish > 0
            Random.seed!(seed + 1000 * g)
            set_state!(model[], x, cash)
            t = @elapsed train!(model[]; iterations = polish, λ, β, add = true)
            push!(trainlog, (g = g, kind = :polish, seconds = t, bound = upper_value(model[])))
        end
        (g - first_g) % trade_every == 0 || return copy(x), cash
        return first_decision(model[], x, cash)
    end
end

# ---------- SDDP с марковским режимом ----------

"Волатильность равновзвешенной корзины за 4 недели, включая текущую; видит только переданные строки."
function trailing_vol(Rknown::AbstractMatrix{Float64})
    ew = vec(mean(Rknown, dims = 2))
    v = [std(ew[max(1, s - 3):s]) for s in 2:length(ew)]
    return vcat(v[1], v)
end

"""
Режимы задаются порогом: медиана волатильности по окну. Спокойный — 1, тревожный — 2.
Переходы считаются по меткам окна с добавлением единицы к каждому счётчику, порог известен
на дате переобучения и на следующих неделях не меняется.
"""
function regime_split(Rwin_known::AbstractMatrix{Float64}, L::Int)
    vol = trailing_vol(Rwin_known)
    n = size(Rwin_known, 1)
    window = (n-L+1):n
    thr = median(vol[window])
    labels = [vol[s] > thr ? 2 : 1 for s in window]
    counts = ones(2, 2)
    for (a, b) in zip(labels[1:end-1], labels[2:end])
        counts[a, b] += 1
    end
    P = counts ./ sum(counts, dims = 2)
    R = Matrix{Float64}(Rwin_known[window, :])
    return [R[labels.==m, :] for m in 1:2], P, thr
end

function sddp_markov(first_g::Int; L::Int, T::Int = 12, λ::Real, β::Real, c_train::Float64, retrain::Int = 4,
        iters::Int = 150, polish::Int = 20, seed::Int = 1, trainlog::Vector{Any} = Any[])
    model = Ref{Any}(nothing)
    threshold = Ref(0.0)
    return (g, x, cash, Rknown) -> begin
        Random.seed!(seed + 1000 * g)
        if (g - first_g) % retrain == 0
            model[] = nothing
            GC.gc()
            Rs, P, thr = regime_split(Rknown, L)
            threshold[] = thr
            model[] = build_markov_model(Rs, P; T, c = c_train, x0 = x, cash0 = cash)
            t = @elapsed train!(model[]; iterations = iters, λ, β)
            push!(trainlog, (g = g, kind = :train, seconds = t, bound = upper_value(model[])))
        elseif polish > 0
            set_state!(model[], x, cash)
            t = @elapsed train!(model[]; iterations = polish, λ, β, add = true)
            push!(trainlog, (g = g, kind = :polish, seconds = t, bound = upper_value(model[])))
        end
        regime = trailing_vol(Rknown)[end] > threshold[] ? 2 : 1
        return first_decision(model[], x, cash; node = (1, regime))
    end
end
