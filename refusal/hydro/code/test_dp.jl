# Проверка menu и choose: исполнение по четвертям считается заново по исходному определению, выбор сверяется с мелким перебором
include("dp.jl"); using Test
function brute(L, W1, m, av, B, S, h, M)       # перебор расхода воды с мелким шагом
    best = -Inf
    for W in range(0, W1, length = M); left = W; rev = m; for (p, c) in L; t = min(c, left); rev += p * t; left -= t; end; best = max(best, rev + interp(B, min(S, av - W), h, 1)); end
    return best
end
const r = MersenneTwister(7); rnd(a, b) = a + (b - a) * rand(r)
@testset "исполнение и выбор" begin
    for z in 1:400
        n = Tuple(rand(r) < 0.5 ? 0.0 : 0.25 * rand(r, 1:9) for _ in 1:10); b = Tuple(n[j] * rnd(5, 200) for j in 1:10); s = Tuple(sort([rnd(-20, 150) for _ in 1:6], rev = true))
        d = Day(Date(2025, 6, 1), s, n, b, rnd(0, 40), rnd(0, 3000)); D = Deal(rand(r) < 0.5 ? NaN : rnd(0, 80), 1.0, rand(r) < 0.5 ? NaN : 500.0); v = 5.0 * rand(r, 0:10)
        E = sum(n[j] * min(v, 5.0j) for j in 1:10); M = sum(n[j] * min(v, 5.0j) * price(D, d, j) for j in 1:10)
        e, m, L = menu(:точное, D, d, v); @test e ≈ E && m ≈ M && length(L) == 6 && sum(last, L) ≈ 24 * (100 - v)
        e0, _, L0 = menu(:отказ, D, d, v); @test e0 == 0 && sum(last, L0) ≈ 24 * (100 - v) + E
        eR, _, LR = menu(:строка, D, d, v); @test sum(last, LR) - 24 * (100 - v) + eR ≈ E && eR <= E + 1e-9
        eL, _, LL = menu(:слой, D, d, v); @test eL ≈ sum(n[j] * v * j / 10 for j in 1:10) && length(LL) == 6
        S, h = 3240.0, 90.0; N = 37; val = cumsum([0.0; [h * rnd(0, 90) for _ in 1:N-1]]); B = [val val]; R = rnd(0, S)
        for mode in (:точное, :отказ)
            e, m, L = menu(mode, D, d, v); q, Rn = choose(B, h, S, R, d.w, e, m, L, fine(D, d)); av = R + d.w - e
            if av < 0; @test q ≈ m + fine(D, d) * av + val[1]; continue; end
            W1 = min(av, sum(last, L)); best = brute(L, W1, m, av, B, S, h, 4001)
            @test q >= best - 1e-6 && q <= best + 150 * W1 / 4000 * 2 + 1e-6
        end
    end
end
@testset "сценарии дня" begin
    tr = load("SE1", "train"); for x in load("SE1", "test"); I = window(tr, x.date); @test 15 <= length(I) <= 22 && all(tr[i].date < Date(2026, 3, 1) for i in I) && maximum(I) < length(tr); end
end
