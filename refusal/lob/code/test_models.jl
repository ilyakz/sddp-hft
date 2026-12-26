# Решения для одной заявки: пример статьи, перебор на сетке и линейная программа со слоями
include("models.jl"); using Test, Random, JuMP, HiGHS
w = Work()
@testset "пример слепоты" begin      # выгодно 1 с вероятностью 0,01, убыток 1 с 0,99, исполняется всё
    y = ones(100); q = [-1.0; ones(99)]; r, h, o, e = decide_all(y, q, w)
    @test r.v == 1 && r.promise ≈ -0.01 && ftrue(y, q, r.v) ≈ 0.98 && h.v == 0 && o.v == 0 && e.v == 0
end
@testset "ручной счёт" begin         # y = 0,25 и 1, q = +3 и −1: f(0,25) = 0,25; f(1) = (0,75 − 1)/2 = −0,125
    y = [0.25, 1.0]; q = [3.0, -1.0]; r, h, o, e = decide_all(y, q, w)
    @test r.v == 1 && r.promise ≈ -0.5 && e.v == 1 && e.promise ≈ -0.125 && o.v == 1 && o.promise ≈ -0.125 && h.v == 1 && h.promise ≈ -0.125
    @test ftrue(y, q, 1) - gref(y, q, 1) ≈ 3 * 0.25 / 2
end
function lp(y, q)                      # слои по точкам излома
    b = sort(unique(filter(>(0), y))); isempty(b) && return 0.0; wd = diff([0.0; b]); m = Model(HiGHS.Optimizer); set_silent(m)
    @variable(m, 0 <= u[i = 1:length(b)] <= wd[i]); for i in 1:length(b)-1; @constraint(m, u[i+1] / wd[i+1] <= u[i] / wd[i]); end
    @objective(m, Min, sum(q[s] * sum(u[i] for i in eachindex(b) if b[i] <= y[s]; init = 0.0) for s in eachindex(y)) / length(y)); optimize!(m); return objective_value(m)
end
function rowlp(y, q)                   # одна строка
    X = maximum(y); X <= 0 && return 0.0; m = Model(HiGHS.Optimizer); set_silent(m); @variable(m, 0 <= v <= X); @variable(m, F[1:length(y)] >= 0)
    for s in eachindex(y); @constraint(m, F[s] <= v); @constraint(m, F[s] <= y[s]); @constraint(m, F[s] >= y[s] / X * v); end
    @objective(m, Min, sum(q .* F) / length(y)); optimize!(m); return objective_value(m)
end
@testset "против перебора и ЛП" begin
    r = MersenneTwister(5)
    for t in 1:300
        n = rand(r, 2:12); y = [rand(r) < 0.3 ? 0.0 : rand(r) < 0.3 ? 1.0 : rand(r) for _ in 1:n]; q = randn(r, n) .* 3
        a, h, o, e = decide_all(y, q, w); g = 0:1e-3:1
        @test e.promise <= minimum(ftrue(y, q, v) for v in g) + 1e-9; @test ftrue(y, q, e.v) ≈ e.promise atol = 1e-12
        @test a.promise ≈ gref(y, q, a.v) atol = 1e-12
        @test a.promise <= minimum(gref(y, q, v) for v in g) + 1e-9
        @test lp(y, q) ≈ e.promise atol = 1e-7
        @test rowlp(y, q) ≈ h.promise atol = 1e-7
        @test a.promise <= h.promise + 1e-12 && h.promise <= e.promise + 1e-12
        X = maximum(y); @test o.promise ≈ min(0, sum(q .* y) / n) atol = 1e-12
    end
end
