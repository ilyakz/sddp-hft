# Один день -> таблица окон. julia build.jl биржа символ день [папка исходных] ; выход data/win/<биржа>_<символ>_<день>.bin.gz и строка описания
include("windows.jl"); using Statistics, Printf
function main()
    ex, sym, day = ARGS[1:3]; raw = length(ARGS) > 3 ? ARGS[4] : "../data/raw"; key = "$(ex)_$(sym)"
    bk = "$raw/$(key)_book_$day.csv.gz"; tk = "$raw/$(key)_trades_$day.csv.gz"; best = nothing; info = String[]
    order = LOCAL[ex] ? [true] : [false, true]
    for loc in order                      # часы биржи; если они не годятся — часы приёма
        LOCAL[ex] = loc; tr = load_trades(tk, day, ex, sym); f = load_book(bk, day, ex, sym, tr); g, L, n = match_lag(f, tr, tr.t, f.mt)
        push!(info, @sprintf("%s: %.3f из %d, сдвиг %.1f/%.1f/%.1f мс", loc ? "приём" : "биржа", g, n, (isempty(L) ? [NaN, NaN, NaN] : quantile(L, [0.05, 0.5, 0.95]))...))
        (best === nothing || g > best[1]) && (best = (g, loc, f, tr)); g > 0.5 && !loc && break
    end
    g, loc, f, tr = best; M, tick, hid = windows(f, tr, loc ? -100_000 : LAG[ex])
    mkpath("../data/win"); out = "../data/win/$(key)_$day.bin.gz"; open(`gzip -c`, "w", open(out, "w")) do io; write(io, M); end
    ok = .!isnan.(M[:, 1]); r = [k + 1 <= KK ? M[k+1, 1] - M[k, 1] : NaN32 for k in 1:KK]; r = r[.!isnan.(r)]
    println(join((ex, sym, day, loc ? "приём" : "биржа", round(g; digits = 3), length(f.p), f.bad, tr.bad, f.back, count(f.snap), length(tr.first) - 1, round(sum(tr.v) / 1e6; digits = 2), tick, count(ok), hid, round(mean(M[ok, 2]); digits = 3), round(std(r); digits = 3), join(info, " | ")), ";"))
end
main()
