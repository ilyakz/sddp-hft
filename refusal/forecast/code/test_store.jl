# Тесты: ручные примеры, сверка с линейной программой, запрет на знание будущего
include("store.jl"); using Test, JuMP, HiGHS
fake(n; p = zeros(24, n), e = zeros(4, 24, n), m = zeros(4, 24, n), b = zeros(24, n), κ = zeros(n), f = Dict{Symbol,Array{Float64,3}}()) = Data(n, p, f, trues(n), κ, e, m, b)
@testset "расчёт суток вручную" begin
    p = zeros(24, 1); p[1] = 10; p[2] = 100; e = zeros(4, 24, 1); m = zeros(4, 24, 1); e[4, 3, 1] = 25.0; m[4, 3, 1] = 25 * 200.0; κ = [2.0]
    X = fake(1; p, e, m, κ); pl = zeros(Int, 24); pl[1] = 8; pl[2] = -4                       # зарядка 100 МВт·ч, продажа 50, вызов 25 МВт·ч по 200
    c, R, s, q = settle(Opt(N = 81), X, 1, 0.0, 5, pl)
    @test c ≈ 24 * 2 * 50 - 10 * 100 / η + 100 * 50 * η + 5000; @test R ≈ 8 - 4 - 25 / η / 12.5; @test s == 0 && q == 25
    c2, R2, s2, _ = settle(Opt(N = 81, pay = 60.0), X, 1, 0.0, 5, zeros(Int, 24))                # пустой накопитель: 25 МВт·ч докуплено по 200, получено по 60
    @test c2 ≈ 2400 + 25 * 60 - 25 * 200 && R2 == 0 && s2 ≈ 25
end
@testset "суточный план против ЛП" begin
    r = MersenneTwister(3)
    for z in 1:40
        N = 81; g = 60 .+ 70 .* randn(r, 24); vi = rand(r, 1:5); λ = 80 * rand(r); r0 = rand(r, 0:N-1); U = [λ * Δ * x for x in 0:N-1]; T = zeros(N); K = zeros(Int, N, 24); daydp!(U, T, g, vi, N; keep = K)
        M = Model(HiGHS.Optimizer); set_silent(M); @variable(M, 0 <= c[1:24] <= 100); @variable(M, 0 <= d[1:24] <= 100 - Δ * (vi - 1)); @variable(M, 0 <= x[0:24] <= 1000); @constraint(M, x[0] == r0 * Δ); @constraint(M, [h = 1:24], x[h] == x[h-1] + c[h] - d[h])
        # при отрицательной цене ЛП могла бы одновременно заряжать и разряжать; сетка этого не делает, поэтому такие часы запрещаются двоичной переменной
        @variable(M, y[1:24], Bin); @constraint(M, [h = 1:24], c[h] <= 100 * y[h]); @constraint(M, [h = 1:24], d[h] <= 100 * (1 - y[h])); @objective(M, Max, sum(g[h] * (d[h] * η - c[h] / η) for h in 1:24) + λ * x[24]); optimize!(M)
        @test objective_value(M) ≈ U[r0+1] rtol = 1e-6
    end
end
@testset "вызовы и модели" begin
    e = zeros(4, 24, 1); m = zeros(4, 24, 1); b = zeros(24, 1); p = fill(50.0, 24, 1); x = 30.0       # один час, вызвано 30 МВт
    for i in 1:4; e[i, 5, 1] = min(12.5i, x); m[i, 5, 1] = e[i, 5, 1] * 90; end; b[5, 1] = x; X = fake(1; p, e, m, b); V = [λ * 12.5 * r for λ in (70.0,) for r in 0:80]; Φ = zeros(81)
    after_calls!(Φ, V, Opt(N = 81, pay = 40.0), X, [1], 50.0, 5, false); @test Φ[41] ≈ V[41] + 30 * 40 - 30 / η * 70         # обязательный вызов убыточен
    after_calls!(Φ, V, Opt(N = 81, pay = 40.0, model = :отказ), X, [1], 50.0, 5, false); @test Φ[41] ≈ V[41]                     # отказ: ноль
    after_calls!(Φ, V, Opt(N = 81, pay = 40.0, model = :строка), X, [1], 50.0, 3, false); @test Φ[41] ≈ V[41] + 15 * 40 - 15 / η * 70    # v = 25: не меньше 25·30/50 = 15
    after_calls!(Φ, V, Opt(N = 81), X, [1], 50.0, 5, false); @test Φ[41] ≈ V[41] + 30 * 90 - 30 / η * 70                       # рынок: надбавка 40 к цене 50
    after_calls!(Φ, V, Opt(N = 81, pay = 40.0), X, [1], 50.0, 5, false); @test Φ[1] ≈ 30 * 40 - 30 * 90                        # пустой накопитель: докупка по 90
end
@testset "решение не видит будущего" begin
    X = load("DK1", "train"); r = MersenneTwister(5); B = buffers(81)
    for D in didx.(["2025-06-10", "2025-10-26", "2025-12-15"]), O in (Opt(N = 81, pay = 70.0), Opt(N = 81, plan = :один), Opt(N = 81, model = :отказ, pay = 70.0), Opt(N = 81, src = :среднее), Opt(N = 81, plan = :цена, v0 = 4))
        a = decide(O, X, D, 40.3, B); Y = deepcopy(X); Y.p[:, D:end] .= 500 .* rand(r, 24, X.n - D + 1); Y.e[:, :, D-1:end] .= 9 .* rand(r); Y.m[:, :, D-1:end] .= 999 .* rand(r); Y.b[:, D-1:end] .= 7.0; Y.κ[D+1:end] .= 300.0
        for s in (:прогноз, :среднее, :безпогоды); Y.f[s][:, :, D+1:end] .= 500 .* rand(r); end; Y.f[:точно] .= -1; @test decide(O, Y, D, 40.3, B) == a
    end
end
