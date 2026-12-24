# Проверки на первом обучающем окне (данные до первой даты решения, 2017-01-06).
# Ни одной доходности из периода проверки здесь нет, поэтому по этим числам можно выбирать
# настройки до запуска вне выборки: диапазон λ, число итераций, число дообучений.
# Запуск: ../code/jl.sh run_checks.jl

include("data.jl")
include("model.jl")
include("strategies.jl")
using Printf, Random, LinearAlgebra

const FIRST_G = 53
mkt = load_market()
Rw = weekly_returns(mkt)
bad = corrupted_assets(mkt, mkt.grid[FIRST_G])
u = select_lowcorr(Rw[1:FIRST_G-1, :], 8; exclude = bad)
R = Rw[1:FIRST_G-1, u]
println("первая дата решения: ", mkt.dates[mkt.grid[FIRST_G]])
println("исключены: ", mkt.tickers[bad])
println("набор активов: ", join(mkt.tickers[u], " "))
@printf("среднее окна, %%/нед: %s\n", join(round.(100 .* (mean(R, dims = 1)[:] .- 1), digits = 2), " "))
@printf("ст.откл. окна, %%/нед: %s\n", join(round.(100 .* std(R, dims = 1)[:], digits = 2), " "))
eff(y) = (s = sum(y); s > 0 ? s^2 / sum(abs2, y) : 0.0)

println("\n== 1. Решение на первой дате из денег при разных λ, β (T = 12, 150 итераций) ==")
println("λ      β     граница     деньги  эфф.число  близорукая LP: деньги  эфф.число")
for β in (0.10, 0.25), λ in (0.0, 0.02, 0.05, 0.10, 0.15, 0.20, 0.25, 0.30)
    Random.seed!(11)
    m = build_model(R; T = 12, λ, β)
    train!(m; iterations = 150, λ, β)
    y, money = first_decision(m, zeros(8), 1.0)
    ym, cm, _ = myopic_lp(R, zeros(8), 1.0; λ, β, c = 0.001)
    @printf("%.2f  %.2f  %.6f  %6.3f  %6.2f     %6.3f  %6.2f\n", λ, β, upper_value(m), money, eff(y), cm, eff(ym))
    flush(stdout)
end

println("\n== 2. Сходимость при λ = 0,1, β = 0,1: решение относительно 800 итераций ==")
Random.seed!(11)
m = build_model(R; T = 12, λ = 0.1, β = 0.1)
hist = []
done = 0
for n in (25, 50, 100, 150, 200, 300, 400, 800)
    global done
    t = @elapsed train!(m; iterations = n - done, λ = 0.1, β = 0.1, add = done > 0)
    done = n
    y, money = first_decision(m, zeros(8), 1.0)
    push!(hist, (n, t, upper_value(m), y, money))
end
yref = hist[end][4]
for (n, t, b, y, money) in hist
    @printf("итераций %4d  +%6.1f с  граница %.7f  деньги %.4f  |Δ весов|₁ к 800 итерациям %.5f\n", n, t, b, money, sum(abs.(y .- yref)))
end
flush(stdout)

println("\n== 3. Матожидание: граница и оценка значения политики прямым моделированием ==")
Random.seed!(11)
mn = build_model(R; T = 12, λ = 0.0, β = 0.1)
train!(mn; iterations = 300, λ = 0.0, β = 0.1)
sims = SDDP.simulate(mn, 4000)
vals = [sum(st[:stage_objective] for st in sim) for sim in sims]
@printf("граница %.6f; значение политики %.6f ± %.6f (95%%)\n", upper_value(mn), mean(vals), 1.96 * std(vals) / sqrt(length(vals)))
flush(stdout)

println("\n== 4. Общие каты: новое состояние после обучения из денег, λ = 0,1, β = 0,1 ==")
println("дообучение из нового состояния сравнивается с длинным обучением из этого же состояния")
states = [
    ("равные веса", fill(1 / 8, 8), 0.0),
    ("всё в одной акции", [1.0, 0, 0, 0, 0, 0, 0, 0], 0.0),
    ("половина денег", fill(1 / 16, 8), 0.5),
    ("решение после недели сдвига", nothing, 0.0),
]
Random.seed!(11)
base = build_model(R; T = 12, λ = 0.1, β = 0.1)
train!(base; iterations = 150, λ = 0.1, β = 0.1)
y0, _ = first_decision(base, zeros(8), 1.0)
for (name, x, money) in states
    x_ = x === nothing ? (w = y0 .* R[end, :]; w ./ sum(w)) : x
    Random.seed!(13)
    ref = build_model(R; T = 12, λ = 0.1, β = 0.1, x0 = x_, cash0 = money)
    train!(ref; iterations = 400, λ = 0.1, β = 0.1)
    yref, _ = first_decision(ref, x_, money)
    y_nopolish, _ = first_decision(base, x_, money)
    @printf("%-28s без дообучения |Δ|₁ = %.4f", name, sum(abs.(y_nopolish .- yref)))
    for p in (10, 20, 50)
        Random.seed!(17)
        b2 = build_model(R; T = 12, λ = 0.1, β = 0.1)
        train!(b2; iterations = 150, λ = 0.1, β = 0.1)
        set_state!(b2, x_, money)
        train!(b2; iterations = p, λ = 0.1, β = 0.1, add = true)
        yp, _ = first_decision(b2, x_, money)
        @printf("; +%d итер. |Δ|₁ = %.4f", p, sum(abs.(yp .- yref)))
    end
    println()
    flush(stdout)
end
