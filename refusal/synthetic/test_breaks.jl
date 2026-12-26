# Проверка утверждения о точках излома: (1) одна заявка, линейные затраты — LP даёт точный минимум f; (2) несколько заявок, исполнение ровно min(v, комната):
# обещание LP не меньше прибыли любого решения; (3) почему в примере обещание бывает ниже прибыли симулятора: собственные заявки сокращают исполнение друг друга.
W = ARGS; empty!(ARGS); append!(ARGS, ["1", "1", "1", "0"])      # S1 > S2: только функции, без расчёта
include("breaks.jl"); rm(joinpath(@__DIR__, "results", "breaks_1_1.csv"); force = true)
using Test
function lp_single(p, q, x, vmax)
    bp = sort(unique([[min(y, vmax) for y in x if y > 0]; vmax])); w = diff([0.0; bp]); m = Model(HiGHS.Optimizer); set_silent(m)
    @variable(m, 0 <= u[i = 1:length(w)] <= w[i]); @constraint(m, [i = 1:length(w)-1], u[i+1] / w[i+1] <= u[i] / w[i])
    @objective(m, Min, sum(p[s] * q[s] * sum(u[i] for i in eachindex(w) if bp[i] <= x[s] + 1e-9; init = AffExpr(0.0)) for s in eachindex(x))); return solve!(m)
end
# Прибыль при исполнении ровно min(v, комната), без взаимного влияния заявок
function indep(inst, br, v, γ)
    tot = 0.0
    for evs in br
        d = branch_data(inst, evs); sh = shift(evs, γ); pos = 0.0; cash = 0.0
        for s in 1:2, l in axes(v, 2); F = min(v[s, l], d.room[s, l]); cash += F * (s == 1 ? -(inst.C[l] + inst.c) + sh : inst.C[l] - inst.c - sh); pos += s == 1 ? F : -F; end
        b = Book(inst.C, [d.bid[l] for l in eachindex(d.bid)], [d.ask[l] for l in eachindex(d.ask)]); w = Wallet(cash, pos); close_position!(b, w, inst.c, inst.G); tot += w.A
    end
    return tot / length(br)
end
rng = MersenneTwister(5); inst = make_instance()
@testset "одна заявка: LP = точный минимум" begin
    for _ in 1:300
        n = rand(rng, 2:7); p = rand(rng, n); p ./= sum(p); q = randn(rng, n) .* 3; x = rand(rng, 0:5:60, n) .* 1.0; vm = 50.0
        f(v) = sum(p[s] * q[s] * min(v, x[s]) for s in 1:n)
        @test isapprox(lp_single(p, q, x, vm), minimum(f(v) for v in 0:0.5:vm); atol = 1e-6)
    end
end
small = Ref(0); below = Ref(0); tot = Ref(0)
@testset "несколько заявок: обещание не меньше прибыли любого решения" begin
    for seed in 5001:5025, γ in (0.0, 1.0)
        br = make_branches(inst; n = 8, seed); v0, pr = solve_breaks(inst, br, γ); worst = -Inf
        for k in 1:200
            v = zeros(2, 10); for s in 1:2, l in 1:10; allowed0(inst, SIDES[s], l) && rand(rng) < 0.4 && (v[s, l] = rand(rng, 0:10:400)); end
            k <= 40 && (v = max.(v0 .+ 40 .* randn(rng, size(v0)) .* (v0 .> 0), 0.0)); v = min.(v, 400.0)
            a = indep(inst, br, v, γ); worst = max(worst, a); b = exact_shift(inst, br, v, γ)[1]; tot[] += 1; b > a + 1e-6 && (small[] += 1); b > pr + 1e-6 && (below[] += 1)
        end
        @test worst <= pr + 1e-5
    end
end
println("случайных решений ", tot[], "; у ", small[], " прибыль симулятора выше расчёта без взаимного влияния; у ", below[], " она выше обещания")
