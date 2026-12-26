# Насколько сообщение стакана о снятии ровно v на цене p отстоит от сделки (p, v). julia lag.jl биржа символ день
include("tape.jl"); using Statistics, Printf
ex, sym, day = ARGS; raw = "../data/raw"
tr = load_trades("$raw/$(ex)_$(sym)_trades_$day.csv.gz", day, ex, sym); f = load_book("$raw/$(ex)_$(sym)_book_$day.csv.gz", day, ex, sym, tr)
println("$ex $sym $day: сообщений ", length(f.mt), ", строк ", length(f.p), ", плохих ", f.bad, "/", tr.bad, ", назад ", f.back, ", снимков ", count(f.snap), ", ордеров ", length(tr.first) - 1, ", шаг ", reduce(gcd, f.p) )
function lags(f, tr)
    F = FullBook(f, tr); D = Dict{Tuple{Int,Int32},Vector{Tuple{Int64,Int}}}()      # изменения объёма на цене
    for m in eachindex(f.mt)
        if !f.snap[m]; for r in f.first[m]:(f.first[m+1]-1)
            i = f.p[r] - F.lo + 1; old = f.side[r] == 1 ? F.bid[i] : F.ask[i]; d = Int(f.a[r]) - Int(old)
            d < 0 && push!(get!(D, (Int(f.side[r]), f.p[r]), Tuple{Int64,Int}[]), (f.mt[m], -d)); end; end
        apply_msg!(F, f, m)
    end
    L = Float64[]; n = 0
    for j in 1:min(length(tr.t), 40000)
        tr.v[j] >= 500 || continue
        n += 1; c = get(D, (-Int(tr.s[j]), tr.p[j]), nothing); c === nothing && continue
        a = searchsortedfirst(c, (tr.t[j] - 3_000_000, 0)); best = NaN
        while a <= length(c) && c[a][1] <= tr.t[j] + 3_000_000
            c[a][2] == tr.v[j] && (isnan(best) || abs(c[a][1] - tr.t[j]) < abs(best)) && (best = c[a][1] - tr.t[j]); a += 1
        end
        isnan(best) || push!(L, best / 1000)
    end
    return L, n
end
L, n = lags(f, tr); @printf("  сделок %d, найдено %d; сдвиг мс, квантили 1/5/25/50/75/95/99: %s; доля >= 0: %.3f, >= 2: %.3f\n", n, length(L), join(round.(quantile(L, [0.01, 0.05, 0.25, 0.5, 0.75, 0.95, 0.99]), digits = 1), " / "), mean(L .>= 0), mean(L .>= 2))
