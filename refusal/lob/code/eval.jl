# То же, что eval_slow.jl, но сценарии одной заявки сортируются один раз для всех комиссий и способов закрытия. Сверка: выход совпадает с eval_slow.jl.
include("run.jl")
const N0 = 1080
struct Ord; idx::Vector{Int}; pos::Vector{Int}; x::Vector{Float64}; b1::Vector{Float64}; b2::Vector{Float64}; end      # годные окна заявки; pos[k] — сколько годных среди 1..k
function orders(M, h, rule)
    map(1:2NLV) do c
        g = [good(M, k, c, h) for k in 1:KK]; id = findall(g)
        Ord(id, cumsum(Int.(g)), [xval(M, k, c, h, rule) for k in id], [cost(M, k, c, h, 1, 0.0, 0.0) for k in id], [cost(M, k, c, h, 2, 0.0, 0.0) for k in id])
    end
end
struct Cum; a::Matrix{Float64}; v::Vector{Float64}; end      # накопленные суммы: f(v) и g(v) за двоичный поиск
function at(C, n, v)               # (f(v), g(v)) — настоящие затраты и затраты с правом отказа
    j = searchsortedlast(view(C.v, 1:n), v); j == 0 && return v * C.a[3, n+1] / n, v * C.a[4, n+1] / n
    return (C.a[1, j] + v * C.a[3, j]) / n, (C.a[2, j] + v * C.a[4, j]) / n
end
function decide_sorted(y, q, o, C)
    n = length(y); Z = Dec(0, 0); xm = y[o[n]]; xm <= 0 && return (Z, Z, Z, Z)
    vr = 0.0; gr = 0.0; one = 0.0; pos = 0.0; tot = 0.0; neg = 0.0
    @inbounds for s in 1:n
        q[s] < 0 && y[s] > 0 && (vr = max(vr, y[s]); gr += q[s] * y[s])
        q[s] < 0 && (neg += q[s]); q[s] > 0 && (pos += q[s] * y[s]); one += q[s] * y[s]; tot += q[s]
    end
    bf = 0.0; vf = 0.0; bh = 0.0; vh = 0.0; c1 = 0.0; c2 = tot; d1 = 0.0; d2 = neg; C.a[3, n+1] = tot; C.a[4, n+1] = neg
    @inbounds for j in 1:n
        s = o[j]; b = y[s]; c1 += q[s] * b; c2 -= q[s]; if q[s] < 0; d1 += q[s] * b; d2 -= q[s]; end
        C.v[j] = b; C.a[1, j] = c1; C.a[2, j] = d1; C.a[3, j] = c2; C.a[4, j] = d2
        (j < n && y[o[j+1]] == b) && continue
        f = c1 + b * c2; f < bf - 1e-12 && (bf = f; vf = b)
        h = d1 + b * d2 + b / xm * pos; h < bh - 1e-12 && (bh = h; vh = b)
    end
    return (Dec(vr, gr / n), Dec(vh, bh / n), one < -1e-12 ? Dec(1.0, one / n) : Z, Dec(vf, bf / n))
end
function run_multi(M, h, rule, cfg, N; shift = 0, gap = 0, vmul = 1.0, every = 1)
    H = HS[h]; R = [zeros(24, NM, 6) for _ in cfg]; cnt = zeros(Int, 24); y = Float64[]; q = Float64[]; W = 0.0; O = orders(M, h, rule); o = Int[]
    B = orders(M, h, 2); C = Cum(zeros(4, N + 1), zeros(N + 1))
    for k in 361:H*every:KK-H
        hr = (k - 1) ÷ 360 + 1; last = k - H - 1 - gap; last < 1 && continue
        if (k - 361) % 360 < H * every
            z = Float64[]
            for c in (1, NLV + 1); a = B[c].pos[max(1, last - 359)] - (good(M, max(1, last - 359), c, h) ? 1 : 0) + 1; for u in a:B[c].pos[last]; B[c].x[u] > 0 && push!(z, B[c].x[u]); end; end
            length(z) >= 10 && (W = vmul * median(z))
        end
        W > 0 || continue
        any(good(M, k, c, h) for c in 1:2NLV) || continue
        cnt[hr] += 1
        for c in 1:2NLV
            D = O[c]; good(M, k, c, h) || continue
            u2 = D.pos[last]; u1 = max(1, u2 - N + 1); n = u2 - u1 + 1; n >= N ÷ 2 || continue
            resize!(y, n); resize!(q, n); resize!(o, n)
            @inbounds for s in 1:n; y[s] = min(D.x[u2-s+1] / W, 1.0); end        # порядок как в run_day: от новых к старым
            sortperm!(o, y); e = D.pos[k]; xr = min(D.x[e] / W, 1.0)
            for (w, (cl, fee)) in enumerate(cfg)
                mk, tk = FEES[fee]; base = cl == 1 ? D.b1 : D.b2; add = cl == 1 ? mk : mk + tk
                @inbounds for s in 1:n; q[s] = base[u2-s+1] + add; end
                shift > 0 && (q .= circshift(q, shift))
                qr = base[e] + add; live = y[o[n]] > 0; ds = decide_sorted(y, q, o, C)
                for (m, d) in enumerate((ds..., Dec(1.0, NaN)))
                    d.v > 0 || continue
                    F = min(d.v, xr); X = R[w]; X[hr, m, 1] -= qr * F; X[hr, m, 2] += d.v; X[hr, m, 3] += F
                    ft, gt = live ? at(C, n, d.v) : (0.0, 0.0); X[hr, m, 4] -= m == 5 ? ft : d.promise; X[hr, m, 5] += ft - gt; X[hr, m, 6] -= ft
                end
            end
        end
    end
    return R, cnt
end
function main()
    ex, sym, day, out = ARGS; M = load_win(ex, sym, day); full = [(cl, fee) for cl in 1:2 for fee in 1:4]
    open(out, "w") do io
        println(io, HEAD * ",kind")
        go(kind, h, rule, cfg, N; kw...) = begin
            R, c = run_multi(M, h, rule, cfg, N; every = h == 1 ? 6 : 1, kw...)
            for (w, (cl, fee)) in enumerate(cfg)
                b = IOBuffer(); emit(b, ex, sym, day, h, rule, cl, fee, N, get(kw, :vmul, 1.0), R[w], c)
                for l in split(chomp(String(take!(b))), '\n'); isempty(l) || println(io, l, ",", kind); end
            end
        end
        for h in (3, 1), rule in 1:2; go("осн", h, rule, full, N0); end
        for rule in 1:2
            for v in (0.1, 5.0); go("объём", 3, rule, [(1, 1)], N0; vmul = v); end
            for N in (90, 360); go("сценариев", 3, rule, [(1, 1)], N); end
            go("давность 1 ч", 3, rule, [(1, 1)], N0; gap = 360); go("связь разорвана", 3, rule, [(1, 1)], N0; shift = 137)
        end
    end
end
main()
