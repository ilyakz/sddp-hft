# После рецензии: гарантия для одной строки на настоящих стаканах. Потеря решения строки <= Σ p·max(q,0)·y(1-y/ymax). julia bound.jl ФАЙЛЫ... (биржа_символ_день)
include("eval.jl_part.jl")
function day(ex, sym, d)
    M = load_win(ex, sym, d); out = zeros(2, 6)
    for rule in 1:2
        h = 3; O = orders(M, h, rule); B = orders(M, h, 2); W = 0.0; o = Int[]; C = Cum(zeros(4, N0 + 1), zeros(N0 + 1)); y = Float64[]; q = Float64[]; cnt = 0; part = 0; pos = 0
        for k in 361:360:KK-6
            last = k - 7; z = Float64[]
            for c in (1, NLV + 1); a = B[c].pos[max(1, last - 359)]; for u in max(a, 1):B[c].pos[last]; B[c].x[u] > 0 && push!(z, B[c].x[u]); end; end
            length(z) >= 10 && (W = median(z)); W > 0 || continue
            for c in 1:2NLV
                D = O[c]; u2 = D.pos[last]; u1 = max(1, u2 - N0 + 1); n = u2 - u1 + 1; n >= N0 ÷ 2 || continue
                y = [min(D.x[u2-s+1] / W, 1.0) for s in 1:n]; q = [D.b1[u2-s+1] for s in 1:n]; o = sortperm(y); xm = y[o[n]]; xm > 0 || continue
                ds = decide_sorted(y, q, o, C); fr, gr = at(C, n, ds[1].v); fh, _ = at(C, n, ds[2].v); b = sum(max(q[s], 0) * y[s] * (1 - y[s] / xm) for s in 1:n) / n
                cnt += 1; out[rule, 1] += b; out[rule, 2] += fr - gr; out[rule, 3] += fh - ds[4].promise; out[rule, 4] += fr - ds[4].promise; part += count(t -> 0 < t < 0.999xm, y); pos += count(>(0), y)
            end
        end
        out[rule, 1:4] ./= cnt; out[rule, 5] = part / pos; out[rule, 6] = pos / cnt / N0
    end
    return out
end
let fs = ARGS, A = zeros(2, 6)
    for f in fs; p = split(f, '_'); A .+= day(p[1], p[2], p[3]) ./ length(fs); end
    for r in 1:2; @printf("правило %s: дней %d; гарантия строки %.4f; цена опциона отказа %.4f; потеря строки на сценариях %.5f; потеря отказа %.4f; доля частичных среди дошедших %.3f; окон, где дошло %.3f\n", ("А", "Б")[r], length(fs), A[r, 1], A[r, 2], A[r, 3], A[r, 4], A[r, 5], A[r, 6]); end
end
