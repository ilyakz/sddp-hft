# Проверка fresh.jl. Запуск: ../code/jl.sh test_fresh.jl
#
# 1. Данные: пропуски, недельная сетка, порядок дат решения и исполнения, начисление по векселям.
# 2. Будущее: порча всех трёх рядов после даты решения не меняет решений ни одной стратегии.
# 3. Те же функции на данных lowfreq дают сохранённые там пути (файлы lowfreq только читаются).
# 4. Перевод в единицы счёта в векселях равносилен модели со ставкой.
# 5. Равные веса и минимальная дисперсия для двух активов — по формуле.

include("fresh.jl")
using Test, LinearAlgebra

const SP, BTC, TB = fred_series()
mkt, account = build_market(SP, BTC, TB)
Rw = weekly_returns(mkt)

"Те же ряды, но после дня `cut` всё испорчено; для ставки — начиная с самого `cut`."
function corrupted(cut::Date, rng)
    noise(s) = Dict(d => d > cut ? v * exp(randn(rng)) : v for (d, v) in s)
    return build_market(noise(SP), noise(BTC), Dict(d => d >= cut ? 5 + 5rand(rng) : v for (d, v) in TB))
end

@testset "S&P 500, биткоин, векселя" begin

    @testset "данные" begin
        raw(f) = split.(readlines(joinpath(FRED, f * ".csv"))[2:end], ',')
        @test count(r -> isempty(strip(r[2])), raw("SP500")) == 95
        @test all(d -> haskey(SP, d) && haskey(BTC, d), mkt.dates)
        @test mkt.dates == sort([d for d in intersect(keys(SP), keys(BTC)) if d >= Date(2016, 12, 1)])
        @test all(d -> dayofweek(d) <= 5, mkt.dates)            # индекс не торгуется в выходные
        lost = sort([d for d in keys(SP) if d >= Date(2016, 12, 1) && !haskey(BTC, d)])
        println("дни индекса без курса биткоина: ", lost)
        @test lost == [Date(2020, 9, 4)]
        g = mkt.dates[mkt.grid]
        println("недель, где последний общий день не пятница: ", count(d -> dayofweek(d) != 5, g), " из ", length(g))
        @test all(Dates.value.(diff(g)) .<= 12) && allunique(firstdayofweek.(g))
        # в каждой неделе взят последний общий день
        @test all(k -> k == length(mkt.dates) || firstdayofweek(mkt.dates[k+1]) > firstdayofweek(mkt.dates[k]), mkt.grid)
        lag = [Dates.value(mkt.dates[k+1] - mkt.dates[k]) for k in mkt.grid[1:end-1]]
        println("дней от решения до исполнения: ", sort(collect(pairs(Dict(l => count(==(l), lag) for l in lag)))))
        @test all(1 .<= lag .<= 5)
        @test maximum(mkt.grid[k+1] - mkt.grid[k] for k in 1:length(mkt.grid)-1) <= 5
    end

    @testset "счёт в векселях" begin
        @test bill_growth(5.0, 91) ≈ 1 / (1 - 0.05 * 91 / 360)
        @test bill_growth(5.0, 3) * bill_growth(5.0, 4) ≈ bill_growth(5.0, 7)
        # ставка дня t действует только после t: порча ставок с дня cut не меняет счёт на день cut
        cut = mkt.grid[200]
        _, bad = build_market(SP, BTC, Dict(d => d >= mkt.dates[cut] ? 9.0 : v for (d, v) in TB))
        @test bad[1:cut] == account[1:cut]
        @test bad[cut+1] != account[cut+1]
        # праздник по векселям: ставка — последняя известная
        k = findfirst(==(Date(2017, 10, 9)), mkt.dates)
        @test !haskey(TB, Date(2017, 10, 9)) && mkt.tnx[k] == TB[Date(2017, 10, 6)]
        @test mkt.P[k, 2] * account[k] ≈ BTC[Date(2017, 10, 9)]
    end

    @testset "нет данных из будущего" begin
        rng = MersenneTwister(5)
        for first_g in (FIRST_G, 300)
            cut_g = first_g + 5
            bad, badacc = corrupted(mkt.dates[mkt.grid[cut_g]], rng)
            @test bad.P[1:mkt.grid[cut_g], :] == mkt.P[1:mkt.grid[cut_g], :]
            @test bad.P[mkt.grid[cut_g]+1, :] != mkt.P[mkt.grid[cut_g]+1, :]
            for (a, b) in zip(tasks(mkt, account; first_g), tasks(bad, badacc; first_g))
                a.name in ("SDDP_l10_s2", "SDDP_l10_lag0") && continue       # тот же код, что у SDDP_l10
                # полная настройка SDDP на второй дате; на первой она проверяется вариантом SDDP_l10_r0
                first_g == FIRST_G && a.name == "SDDP_l10" && continue
                pa = simulate(mkt, [1, 2], a.make(Any[]); first_g, last_g = cut_g, lag = 0, c = COST)
                pb = simulate(bad, [1, 2], b.make(Any[]); first_g, last_g = cut_g, lag = 0, c = COST)
                @test pa.weights == pb.weights
                a.name == "EW4" && @test pa.r[end] != pb.r[end]            # порча действительно попала в данные
                # исполнение на следующий день: решения до cut_g не меняются
                a.name in ("BH", "EW4", "MV4", "MY_l10") || continue
                pa = simulate(mkt, [1, 2], a.make(Any[]); first_g, last_g = cut_g, lag = 1, c = COST)
                pb = simulate(bad, [1, 2], b.make(Any[]); first_g, last_g = cut_g, lag = 1, c = COST)
                @test pa.weights[1:end-1, :] == pb.weights[1:end-1, :]
            end
        end
    end

    @testset "совпадение с lowfreq" begin
        old = load_market()
        oldR = weekly_returns(old)
        u = select_lowcorr(oldR[1:52, :], 8; exclude = corrupted_assets(old, old.grid[53]))
        same(name, decide, last_g) = begin
            p = simulate(old, u, decide; first_g = 53, last_g, lag = 1, c = COST)
            q = read_path_csv(joinpath(LF, "results", "paths", "main", name * ".csv"))
            n = last_g - 52
            # у последнего периода короткого прогона нет следующей сделки, поэтому доходность сравнивается без него
            m = last_g == length(old.grid) - 1 ? n : n - 1
            Δ = max(maximum(abs, p.weights .- q.weights[1:n, :]), maximum(abs, p.r[1:m] .- q.r[1:m]))
            @printf("%s: недель %d, наибольшее расхождение с lowfreq %.1e\n", name, n, Δ)
            Δ
        end
        full = length(old.grid) - 1
        @test same("BH", buy_and_hold_weights(53, fill(1 / 8, 8); c = COST), full) < 1e-12
        @test same("EW4", tasks(mkt, account)[2].make(Any[]), full) < 1e-12
        @test same("MV4", tasks(mkt, account)[3].make(Any[]), full) < 1e-12
        @test same("MY_l10", myopic(53; L = L0, λ = 0.10, β = 0.10, c_train = COST), full) < 1e-12
        @test same("SDDP_l10", sddp_rolling(53; MAIN...), 58) < 1e-12
    end

    @testset "деньги со ставкой = единицы счёта" begin
        ρ = 1.0009
        R = Matrix(Rw[261:312, :])
        x, cash = [0.3, 0.2], 0.5
        ya, ca, va = myopic_lp(R .* ρ, x, cash; λ = 0.1, β = 0.1, c = COST, rf = ρ)
        yb, cb, vb = myopic_lp(R, x, cash; λ = 0.1, β = 0.1, c = COST)
        @test isapprox(va, ρ * vb; atol = 1e-9) && maximum(abs, ya .- yb) < 1e-6
        solve(RR, rf) = begin
            Random.seed!(3)
            m = build_model(RR; T = 4, c = COST, rf, λ = 0.1, β = 0.1, x0 = x, cash0 = cash)
            train!(m; iterations = 150, λ = 0.1, β = 0.1)
            (upper_value(m), first_decision(m, x, cash)...)
        end
        ga, y1, c1 = solve(R .* ρ, ρ)
        gb, y2, c2 = solve(R, 1.0)
        @printf("граница со ставкой %.8f, через единицы счёта %.8f\n", ga, ρ^4 * gb)
        @test isapprox(ga, ρ^4 * gb; atol = 1e-6)
        @test maximum(abs, y1 .- y2) < 1e-4
        # вариант r0 видит обычные долларовые доходности
        growth = account[mkt.grid[2:end]] ./ account[mkt.grid[1:end-1]]
        seen = Ref{Any}(nothing)
        with_dollar_returns((g, x, cash, RR) -> (seen[] = RR; (x, cash)), growth)(100, x, cash, Rw[1:99, :])
        g = mkt.dates[mkt.grid[1:100]]
        @test seen[] ≈ [SP[g[k+1]] / SP[g[k]] for k in 1:99, _ in 1:1] .* [1 0] .+ [BTC[g[k+1]] / BTC[g[k]] for k in 1:99, _ in 1:1] .* [0 1]
    end

    @testset "два актива: веса по формуле" begin
        for g in FIRST_G:4:length(mkt.grid)-1
            W = Rw[g-L0:g-1, :]
            Σ = cov(W)
            w = clamp((Σ[2, 2] - Σ[1, 2]) / (Σ[1, 1] + Σ[2, 2] - 2Σ[1, 2]), 0, 1)
            v = minvar_weights(W)
            @test isapprox(v[1], w; atol = 1e-9) && isapprox(sum(v), 1; atol = 1e-12)
        end
        p = simulate(mkt, [1, 2], equal_weight(FIRST_G; every = 4, c = COST); first_g = FIRST_G, lag = 0, c = COST)
        @test all(isapprox.(p.weights[1:4:end, 1:2], 0.5; atol = 1e-6)) && maximum(p.weights[:, 3]) < 1e-6
        @test p.traded[2:4] == zeros(3)
    end
end
