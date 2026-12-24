# Проверка реализации. Запуск: ../code/jl.sh test_lowfreq.jl
#
# 1. Граница SDDP = детерминированный эквивалент на малом дереве: матожидание и вложенный AV@R.
#    Вложенный эквивалент написан отдельно и не использует SDDP.jl.
# 2. Один актив и деньги: граница SDDP = динамическое программирование перебором по сетке долей.
# 3. T = 1 совпадает с прямой близорукой LP.
# 4. Каты общие: после смены состояния граница и решение совпадают с точным ответом.
# 5. Нет данных из будущего: порча цен после даты решения не меняет решения.
# 6. Симулятор, метрики, минимальная дисперсия, бутстрап — на примерах, посчитанных вручную.

include("data.jl")
include("model.jl")
include("strategies.jl")
include("backtest.jl")
using Test, Printf

# ---------- Вложенный детерминированный эквивалент без SDDP.jl ----------

"""
Точная LP на дереве S^T. Значение узла: v ≤ (1−λ)·E[v_child] + λ·(η − E[(η − v_child)₊]/β).
Совместная максимизация по решениям и η даёт вложенную меру, потому что AV@R для дохода
сам записывается как максимум по η.
"""
function nested_de(R::Matrix{Float64}; T, c, λ, β, x0, cash0, rf = 1.0)
    S, N = size(R)
    m = Model(LP_OPTIMIZER)
    first_y = Ref{Any}(nothing)
    first_cash = Ref{Any}(nothing)
    function node(x_pre, cash_pre, t)
        y = @variable(m, [1:N], lower_bound = 0)
        money = @variable(m, lower_bound = 0)
        buy = @variable(m, [1:N], lower_bound = 0)
        sell = @variable(m, [1:N], lower_bound = 0)
        @constraint(m, [i in 1:N], y[i] == x_pre[i] + buy[i] - sell[i])
        @constraint(m, money == cash_pre - (1 + c) * sum(buy) + (1 - c) * sum(sell))
        if t == 1
            first_y[] = y
            first_cash[] = money
        end
        kids = map(1:S) do s
            xn = [R[s, i] * y[i] for i in 1:N]
            cn = rf * money
            t == T ? sum(xn) + cn : node(xn, cn, t + 1)
        end
        v = @variable(m)
        η = @variable(m)
        a = @variable(m, [1:S], lower_bound = 0)
        @constraint(m, [s in 1:S], a[s] >= η - kids[s])
        if λ == 0
            @constraint(m, v == sum(kids) / S)
        else
            @constraint(m, v == (1 - λ) * sum(kids) / S + λ * (η - sum(a) / (β * S)))
        end
        return v
    end
    root = node(x0, cash0, 1)
    @objective(m, Max, root)
    optimize!(m)
    JuMP.termination_status(m) == MOI.OPTIMAL || error("DE: $(JuMP.termination_status(m))")
    return objective_value(m), value.(first_y[]), value(first_cash[])
end

# ---------- Перебор для одного актива ----------

"Богатство после сделки от доли w_pre к доле w_post при единице богатства до сделки."
wealth_after(w_pre, w_post, c) = w_post >= w_pre ? (1 + c * w_pre) / (1 + c * w_post) :
                                 (1 - c * w_pre) / (1 - c * w_post)

"Значение меры для исходов `v` с равными вероятностями: дробный атом учитывается точно."
function rho(v::Vector{Float64}, λ, β)
    μ = sum(v) / length(v)
    λ == 0 && return μ
    return (1 - λ) * μ + λ * avar(v, β)
end

"""
Динамическое программирование по сетке долей акции. Перебираются все доли после сделки,
следующая доля интерполируется по сетке. Задача однородна, поэтому V(W, w) = W·v(w).
"""
function brute_force_one_asset(r::Vector{Float64}; T, c, λ, β, w0, grid_n = 2001, rf = 1.0)
    grid = collect(range(0, 1; length = grid_n))
    v = ones(grid_n)
    function interp(v, w)
        z = clamp(w, 0.0, 1.0) * (grid_n - 1)
        j = min(floor(Int, z), grid_n - 2)
        return v[j+1] + (z - j) * (v[j+2] - v[j+1])
    end
    # значение решения w_post: мера от (рост богатства · v(новая доля))
    post = zeros(grid_n)
    best = 0.0
    for t in T:-1:1
        for (j, w) in enumerate(grid)
            outcomes = [begin
                W = w * ri + (1 - w) * rf
                W * interp(v, w * ri / W)
            end for ri in r]
            post[j] = rho(outcomes, λ, β)
        end
        vnew = similar(v)
        for (i, wp) in enumerate(grid)
            vals = [wealth_after(wp, grid[j], c) * post[j] for j in 1:grid_n]
            vnew[i] = maximum(vals)
        end
        if t == 1
            vals = [wealth_after(w0, grid[j], c) * post[j] for j in 1:grid_n]
            k = argmax(vals)
            return vals[k], grid[k]
        end
        v = vnew
    end
end

const SMALL_R = [1.04 0.97 1.01; 0.95 1.06 1.00; 1.02 1.01 0.99; 0.99 0.98 1.05]

Base.flush(stdout)

function sddp_value(R; T, c, λ, β, x0, cash0, iters = 300)
    Random.seed!(7)
    model = build_model(R; T, c, λ, β, x0, cash0)
    train!(model; iterations = iters, λ, β)
    y, money = first_decision(model, x0, cash0)
    return upper_value(model), y, money, model
end

@testset "низкочастотная задача" begin

    @testset "SDDP = детерминированный эквивалент" begin
        x0 = zeros(3)
        # библиотечный эквивалент SDDP.jl, только для матожидания
        fresh = build_model(SMALL_R; T = 3, c = 0.001, λ = 0.0, β = 0.1, x0 = x0, cash0 = 1.0)
        det = SDDP.deterministic_equivalent(fresh, LP_OPTIMIZER)
        optimize!(det)
        lib = objective_value(det)
        own, _, _ = nested_de(SMALL_R; T = 3, c = 0.001, λ = 0.0, β = 0.1, x0 = x0, cash0 = 1.0)
        sd, _, _, _ = sddp_value(SMALL_R; T = 3, c = 0.001, λ = 0.0, β = 0.1, x0 = x0, cash0 = 1.0)
        @printf("матожидание: библиотека %.8f, своя LP %.8f, SDDP %.8f\n", lib, own, sd)
        @test isapprox(lib, own; atol = 1e-8)
        @test isapprox(sd, own; atol = 1e-6)

        for (λ, β, x, cash) in ((0.1, 0.25, zeros(3), 1.0), (0.3, 0.5, zeros(3), 1.0), (0.05, 0.25, zeros(3), 1.0),
                (0.1, 0.25, [0.5, 0.2, 0.1], 0.2), (0.5, 0.25, [0.3, 0.3, 0.3], 0.1), (0.02, 0.1, [0.5, 0.2, 0.1], 0.2))
            own, yd, cd = nested_de(SMALL_R; T = 3, c = 0.002, λ, β, x0 = x, cash0 = cash)
            sd, ys, cs, _ = sddp_value(SMALL_R; T = 3, c = 0.002, λ, β, x0 = x, cash0 = cash)
            @printf("λ=%.2f β=%.2f: DE %.8f, SDDP %.8f, |Δ решения| %.2e\n", λ, β, own, sd, maximum(abs.(yd .- ys)))
            @test isapprox(sd, own; atol = 1e-6)
            @test maximum(abs.(yd .- ys)) < 1e-4
        end
    end

    @testset "один актив: SDDP = перебор" begin
        # первый набор со средним ниже 1: выгодны деньги; второй со средним выше 1: выгодна акция,
        # пока вес AV@R не перевесит, а при большой комиссии появляется зона без сделок
        cases = (
            ([1.05, 0.93, 1.02, 1.01, 0.98], ((0.0, 0.2, 0.02, 0.5), (0.1, 0.2, 0.02, 0.5), (0.2, 0.4, 0.005, 0.3))),
            ([1.06, 0.95, 1.03, 1.01, 0.99], ((0.0, 0.2, 0.001, 0.0), (0.0, 0.2, 0.02, 0.5), (0.05, 0.2, 0.001, 0.0),
                (0.1, 0.2, 0.001, 0.0), (0.1, 0.2, 0.02, 0.3), (0.2, 0.2, 0.001, 1.0), (0.2, 0.2, 0.02, 0.7), (0.1, 0.5, 0.01, 0.4))),
        )
        for (r, set) in cases, (λ, β, c, w0) in set
            R = reshape(r, :, 1)
            bf, wf = brute_force_one_asset(r; T = 4, c, λ, β, w0)
            sd, y, money, _ = sddp_value(R; T = 4, c, λ, β, x0 = [w0], cash0 = 1 - w0, iters = 200)
            ws = y[1] / (y[1] + money)
            @printf("среднее %.3f λ=%.2f β=%.2f c=%.3f w0=%.1f: перебор %.6f (w=%.3f), SDDP %.6f (w=%.3f)\n",
                mean(r), λ, β, c, w0, bf, wf, sd, ws)
            # сетка даёт перебору оценку снизу с точностью около шага сетки × комиссия
            @test isapprox(sd, bf; atol = 2e-5)
            @test abs(ws - wf) < 2e-3
        end
    end

    @testset "T = 1 равно близорукой LP" begin
        x = [0.2, 0.3, 0.1]
        cash = 0.4
        for (λ, β) in ((0.0, 0.1), (0.1, 0.25), (0.4, 0.5))
            yl, cl, vl = myopic_lp(SMALL_R, x, cash; λ, β, c = 0.002)
            sd, ys, cs, _ = sddp_value(SMALL_R; T = 1, c = 0.002, λ, β, x0 = x, cash0 = cash, iters = 30)
            @test isapprox(vl, sd; atol = 1e-8)
            @test maximum(abs.(yl .- ys)) < 1e-6
        end
    end

    @testset "марковский вариант" begin
        # одинаковые режимы: граница должна совпасть с независимыми этапами
        P = [0.7 0.3; 0.4 0.6]
        λ, β = 0.1, 0.25
        Random.seed!(7)
        mm = build_markov_model([SMALL_R, SMALL_R], P; T = 3, c = 0.002)
        train!(mm; iterations = 200, λ, β)
        own, _, _ = nested_de(SMALL_R; T = 3, c = 0.002, λ, β, x0 = zeros(3), cash0 = 1.0)
        @test isapprox(upper_value(mm), own; atol = 1e-6)
        # разные режимы, матожидание: граница равна библиотечному эквиваленту
        R1, R2 = SMALL_R[1:2, :], SMALL_R[3:4, :]
        fresh = build_markov_model([R1, R2], P; T = 3, c = 0.002)
        det = SDDP.deterministic_equivalent(fresh, LP_OPTIMIZER)
        optimize!(det)
        Random.seed!(7)
        mr = build_markov_model([R1, R2], P; T = 3, c = 0.002)
        train!(mr; iterations = 200, λ = 0.0, β = 0.1)
        @test isapprox(upper_value(mr), objective_value(det); atol = 1e-6)
        # метки режимов зависят только от переданных строк
        rng = MersenneTwister(4)
        Rk = 1 .+ 0.02 .* randn(rng, 60, 3)
        Rs, Pm, thr = regime_split(Rk, 52)
        @test size(Rs[1], 1) + size(Rs[2], 1) == 52
        @test all(isapprox.(sum(Pm, dims = 2), 1.0))
        @test trailing_vol(Rk[1:40, :]) == trailing_vol(Rk)[1:40]
    end

    @testset "общие каты: смена состояния" begin
        λ, β = 0.1, 0.25
        c = 0.002
        _, _, _, model = sddp_value(SMALL_R; T = 3, c, λ, β, x0 = zeros(3), cash0 = 1.0, iters = 100)
        x2 = [0.6, 0.1, 0.1]
        cash2 = 0.2
        set_state!(model, x2, cash2)
        train!(model; iterations = 100, λ, β, add = true)
        own, yd, _ = nested_de(SMALL_R; T = 3, c, λ, β, x0 = x2, cash0 = cash2)
        y2, _ = first_decision(model, x2, cash2)
        @test isapprox(upper_value(model), own; atol = 1e-6)
        @test maximum(abs.(y2 .- yd)) < 1e-4
    end

    mkt = load_market()
    Rw = weekly_returns(mkt)

    @testset "данные" begin
        @test length(mkt.tickers) == 100
        @test length(mkt.dates) == 755
        @test length(mkt.grid) == 157
        @test mkt.grid[end] == 755
        @test all(diff(mkt.grid) .>= 1)
        bad = corrupted_assets(mkt, mkt.grid[53])
        @test mkt.tickers[bad] == ["DHR"]
        u = select_lowcorr(Rw[1:52, :], 8; exclude = bad)
        @test length(unique(u)) == 8
        @test !(findfirst(==("DHR"), mkt.tickers) in u)
        # правило не зависит от средних: сдвиг среднего не меняет набор
        shifted = Rw[1:52, :] .+ reshape(0.01 .* (1:100), 1, 100)
        @test select_lowcorr(shifted, 8; exclude = bad) == u
    end

    @testset "нет данных из будущего" begin
        first_g = 53
        cut_g = 58                # последняя дата решения, которая проверяется
        u = select_lowcorr(Rw[1:52, :], 5; exclude = corrupted_assets(mkt, mkt.grid[53]))
        # портим все цены строго после даты решения cut_g: lag = 0, чтобы и исполнение было до порчи
        rng = MersenneTwister(5)
        Pbad = copy(mkt.P)
        d = mkt.grid[cut_g]
        Pbad[d+1:end, :] .*= exp.(cumsum(0.2 .* randn(rng, size(Pbad, 1) - d, size(Pbad, 2)), dims = 1))
        bad = Market(mkt.dates, mkt.tickers, Pbad, mkt.gspc, mkt.tnx, mkt.grid)
        makers = [
            "BH" => () -> buy_and_hold(first_g; c = 0.001),
            "EW" => () -> equal_weight(first_g; every = 1, c = 0.001),
            "MV" => () -> min_variance(first_g; L = 52, every = 4, c = 0.001),
            "MY" => () -> myopic(first_g; L = 52, λ = 0.1, β = 0.1, c_train = 0.001),
            "MM" => () -> momentum_topk(first_g; L = 52, k = 2, every = 4, c = 0.001),
            "SD" => () -> sddp_rolling(first_g; L = 52, T = 4, λ = 0.1, β = 0.1, c_train = 0.001, iters = 40, polish = 5),
        ]
        for (name, mk) in makers
            a = simulate(mkt, u, mk(); first_g, last_g = cut_g, lag = 0)
            b = simulate(bad, u, mk(); first_g, last_g = cut_g, lag = 0)
            @test a.weights == b.weights
            # контроль самой порчи: при оценке на следующей дате путь расходится
            if name == "EW"
                @test a.r[end] != b.r[end]
            end
            # lag = 1: цена дня исполнения испорчена, но решения более ранних дат не меняются
            a1 = simulate(mkt, u, mk(); first_g, last_g = cut_g, lag = 1)
            b1 = simulate(bad, u, mk(); first_g, last_g = cut_g, lag = 1)
            @test a1.weights[1:end-1, :] == b1.weights[1:end-1, :]
        end
    end

    @testset "симулятор: ручной пример" begin
        dates = [Date(2020, 1, 3) + Week(k) for k in 0:3]
        P = [100.0 50.0; 110.0 50.0; 110.0 55.0; 121.0 55.0]
        m = Market(dates, ["A", "B"], P, ones(4), ones(4), collect(1:4))
        # на первой дате купить только A на всё, затем держать
        decide = (g, x, cash, R) -> g == 1 ? ([1.0 / 1.01, 0.0], 0.0) : (copy(x), cash)
        p = simulate(m, [1, 2], decide; first_g = 1, last_g = 3, lag = 0, c = 0.01)
        @test isapprox(prod(1 .+ p.r), 1 / 1.01 * 1.21; atol = 1e-12)
        @test isapprox(p.r[1], 1 / 1.01 * 1.1 - 1; atol = 1e-12)
        @test isapprox(p.traded[1], 1.0; atol = 1e-12)
        @test isapprox(sum(p.cost), 0.01 / 1.01; atol = 1e-12)
        @test p.weights[1, :] ≈ [1.0, 0.0, 0.0]
        # равные веса: после сделки доли равны, бюджет сходится
        y, money = trade_to_weights([0.7, 0.1], 0.2, [0.5, 0.5], 0.01)
        @test isapprox(y[1], y[2]; atol = 1e-12)
        @test money == 0
        @test isapprox(sum(y), 1 - 0.01 * (abs(y[1] - 0.7) + abs(y[2] - 0.1)); atol = 1e-12)
        # исполнение на следующий день: решение в штуках, цена исполнения другая
        P2 = [100.0 50.0; 120.0 50.0; 120.0 50.0; 120.0 50.0]
        m2 = Market(dates, ["A", "B"], P2, ones(4), ones(4), collect(1:4))
        d2 = (g, x, cash, R) -> g == 1 ? ([0.5, 0.0], 0.5) : (copy(x), cash)
        p2 = simulate(m2, [1, 2], d2; first_g = 1, last_g = 3, lag = 1, c = 0.0)
        # куплено 0,005 штуки по 120 = 0,6, денег 0,4
        @test isapprox(p2.weights[1, 1], 0.6; atol = 1e-12)
        @test isapprox(p2.weights[1, 3], 0.4; atol = 1e-12)
        # продажа всей позиции при решении −1e-17 не оставляет отрицательной позиции
        d4 = (g, x, cash, R) -> g == 1 ? ([1.0 / 1.01, 0.0], 0.0) : (g == 2 ? ([-1e-17, 0.0], cash + sum(x) * 0.99) : (copy(x), cash))
        p4 = simulate(m, [1, 2], d4; first_g = 1, last_g = 3, lag = 0, c = 0.01)
        @test all(p4.weights .>= 0)
        @test isapprox(p4.weights[2, 3], 1.0; atol = 1e-12)
        # покупка не может загнать деньги ниже нуля
        d3 = (g, x, cash, R) -> g == 1 ? ([1.0, 0.0], 0.0) : (copy(x), cash)
        p3 = simulate(m2, [1, 2], d3; first_g = 1, last_g = 2, lag = 1, c = 0.01)
        @test p3.weights[1, 3] >= -1e-12
    end

    @testset "метрики и бутстрап" begin
        @test max_drawdown([0.1, -0.5, 0.2, -0.1]) == 0.5
        @test max_drawdown([0.1, 0.2]) == 0.0
        @test avar([1.0, 2.0, 3.0, 4.0], 0.25) == 1.0
        @test isapprox(avar([1.0, 2.0, 3.0, 4.0], 0.5), 1.5; atol = 1e-12)
        @test isapprox(avar(collect(1.0:10.0), 0.15), (1 + 0.5 * 2) / 1.5; atol = 1e-12)
        idx = block_indices(10, 4, MersenneTwister(1))
        @test length(idx) == 10 && all(1 .<= idx .<= 10)
        # у одинаковых стратегий разница нулевая во всех выборках: индексы парные
        same = Path(["A"], [Date(2020, 1, 1) + Week(k) for k in 0:50], 0.01 .* randn(MersenneTwister(2), 50),
            zeros(50), zeros(50), zeros(50, 2))
        out, names_m = bootstrap_paths(Dict("a" => same, "b" => same); B = 200)
        @test out["a"] == out["b"]
        j = findfirst(==(:mean_ann), names_m)
        @test isapprox(mean(out["a"][:, j]), 52 * mean(same.r); atol = 0.05)
    end

    @testset "минимальная дисперсия" begin
        # два актива: w1 = (σ2² − ρσ1σ2) / (σ1² + σ2² − 2ρσ1σ2)
        rng = MersenneTwister(3)
        R = 1 .+ 0.02 .* randn(rng, 200, 2)
        R[:, 2] .= 1 .+ 0.5 .* (R[:, 2] .- 1) .+ 0.3 .* (R[:, 1] .- 1)
        Σ = cov(R)
        w1 = (Σ[2, 2] - Σ[1, 2]) / (Σ[1, 1] + Σ[2, 2] - 2Σ[1, 2])
        @test isapprox(minvar_weights(R)[1], w1; atol = 1e-5)
        # условие оптимальности на настоящем окне: у активов с ненулевым весом одинаковый Σw,
        # у остальных не меньше
        R8 = Rw[1:52, select_lowcorr(Rw[1:52, :], 8; exclude = corrupted_assets(mkt, mkt.grid[53]))]
        w = minvar_weights(R8)
        g = cov(R8) * w
        active = w .> 1e-5
        @test maximum(g[active]) - minimum(g[active]) < 1e-6
        @test all(g[.!active] .>= maximum(g[active]) - 1e-6)
        @test isapprox(sum(w), 1; atol = 1e-9)
    end
end
