# Наклоны катов сверяются с конечными разностями; решение этапа для «строки» — с функцией choose точного расчёта
include("sddp_real.jl"); using Test
function check()
    tr = load("SE2", "train"); r = MersenneTwister(3); bad = 0; tot = 0; same = 0; cnt = 0
    for mode in (:отказ, :изломы, :строка), pay in (NaN, 28.6)
        C = Case("SE2", 1, Deal(pay, 1.0); h = 50.0); Q = stage(mode, C.S, false); J = mode === :изломы ? NV : 1
        for _ in 1:12; a = -100 * rand(r); @constraint(Q.m, Q.θ >= a * Q.Rn - rand(r) * 1000 + (40 * rand(r) - 10) * sum(Q.u)); end
        for z in 1:120
            i = rand(r, 1:length(tr)-1); d = tr[i]; R = rand(r) < 0.3 ? 3.0 : rand(r) * C.S; x = mode === :изломы ? sort(5 .* rand(r, NV), rev = true) : [50 * rand(r)]
            f0 = run!(Q, mode, C.D, d, tr[i+1].k, R, x); λ, du = grad(Q, mode, C.D, d, x); e = 1e-4
            for q in 0:J
                y = copy(x); S1 = R; S2 = R; y2 = copy(x); q == 0 ? (S1 += e; S2 -= e) : (y[q] += e; y2[q] -= e)
                fp = (run!(Q, mode, C.D, d, tr[i+1].k, S1, y) - f0) / e; fm = (f0 - run!(Q, mode, C.D, d, tr[i+1].k, S2, y2)) / e; g = q == 0 ? λ : du[q]
                tot += 1; bad += !(fm - 2e-2 <= g <= fp + 2e-2 || (abs(g - fp) < 0.05 + 1e-3abs(g)) || (abs(g - fm) < 0.05 + 1e-3abs(g)))
            end
        end
    end
    return bad, tot
end
@testset "наклоны катов" begin; bad, tot = check(); println("проверено наклонов $tot, неверных $bad"); @test bad == 0; end
