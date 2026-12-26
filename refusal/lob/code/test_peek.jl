# Подглядывание: решения не меняются, если испортить всё, что стало известно после момента решения
include("run.jl"); using Test, Random
const GOT = Dict{Tuple{Int,Int},Any}()
function decisions(M, h, rule, N, k)          # повтор сбора сценариев из run_day для одного решения
    H = HS[h]; out = Float64[]; w = Work()
    for c in 1:2NLV
        y = Float64[]; q = Float64[]; j = k - H - 1
        while j >= 1 && length(y) < N; if good(M, j, c, h); push!(y, min(xval(M, j, c, h, rule) / 1000, 1.0)); push!(q, cost(M, j, c, h, 1, 0.0, 0.0)); end; j -= 1; end
        append!(out, [d.v for d in decide_all(y, q, w)])
    end
    return out
end
function spoil!(A, k, H, r)      # строка j известна к T_k, если j·10 + H + 0,02 <= T_k, то есть j <= k − H − 1
    for c in 1:2NLV, z in 1:3, j in k-H:KK; A[j, 8+8(c-1)+2+z] = 1e9 * rand(r); A[j, 8+8(c-1)+5+z] = 1; end
    for z in 3:8, j in k-H:KK; A[j, z] = 1e3 * randn(r); end
end
function check(M)
    r = MersenneTwister(1); same = 0; tot = 0; diff = 0
    for k in rand(r, 1500:8000, 30), h in (1, 3), rule in 1:2
        A = copy(M); spoil!(A, k, HS[h], r); d = decisions(M, h, rule, 360, k); tot += 1; same += decisions(A, h, rule, 360, k) == d
        spoil!(A, k - 40, HS[h], r); diff += decisions(A, h, rule, 360, k) != d         # проверка чувствительности: портим и известные строки
    end
    return same, tot, diff
end
@testset "решение не видит будущего" begin
    same, tot, diff = check(load_win(ARGS...)); println("совпало $same из $tot; при порче известных строк изменилось $diff"); @test same == tot && diff > tot / 2
end
