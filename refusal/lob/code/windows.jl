# Таблица окон. Каждые 10 с (момент T) ставим воображаемые заявки: 2 стороны x 5 цен (лучшая и дальше неё на 1, 2, 4, 8 б.п.).
# Для каждой считается x — сколько объёма дошло бы до заявки любого размера за 10, 30 и 60 с. Исполнится min(v, x).
# Решение видит состояние на T, заявка встаёт в T + LAT за всем видимым объёмом своей цены, снимается в T + H + LAT.
# Очередь: сделка на нашей цене съедает объём впереди, остаток достаётся нам; сделка дальше нашей цены достаётся нам целиком (по объёму).
# Снятия из очереди — пропорционально. Снятие, которое объясняется уже учтённой сделкой, второй раз не считается (pend).
# Правило Б — x только из сделок ленты. Правило А — ещё и флаг cr: чужая заявка дошла до нашей цены, значит исполнены полностью.
# Свои заявки не мешают друг другу и не двигают рынок.
isdefined(@__MODULE__, :Feed) || include("tape.jl")
const STEP = 10_000_000; const LATUS = 20_000; const HS = (1, 3, 6)          # окна 10, 30, 60 с в шагах по 10 с
const OFFS = (0.0, 1.0, 2.0, 4.0, 8.0); const NLV = length(OFFS); const KK = DAY_US ÷ STEP; const PEND_US = 500_000
const NCOL = 8 + 2NLV * 8
mutable struct Bat
    k::Int; c::Int; i::Int; p::Int          # окно, номер заявки 1..10, сторона (1 бид, 2 аск), индекс цены
    ah::Float64; eb::Float64; pend::Float64; tp::Int64; x::Float64; cr::Bool
end
function trade!(b::Bat, s, at, beyond, t)
    b.i == (s == 1 ? 2 : 1) && at + beyond > 0 || return
    ah = beyond > 0 ? min(b.ah, at) : b.ah                    # цена пройдена насквозь: впереди никого не осталось
    b.x += max(at + beyond - ah, 0.0); b.ah = max(ah - at, 0.0); b.pend += at; b.tp = t
    return
end
function book!(b::Bat, E, t)                                  # E — новый видимый объём на цене заявки
    if E < b.eb
        d = b.eb - E; u = min(d, b.pend); b.pend -= u; d -= u
        d > 0 && (b.ah *= E / (E + d))
        b.ah = min(b.ah, E)
    end
    b.pend > 0 && t - b.tp > PEND_US && (b.pend = 0.0)
    b.eb = E
    return
end
lnp(x) = 1e4 * log(x)
function visible(F, i, p)          # видна ли цена p: не дальше самой далёкой видимой
    if i == 1; p > F.bb && return true; n = 0; j = F.bb; while j >= p && n < F.nb; n += F.bid[j] > 0; j -= 1; end; return n < F.nb || j < p
    else; p < F.ba && return true; n = 0; j = F.ba; while j <= p && n < F.na; n += F.ask[j] > 0; j += 1; end; return n < F.na || j > p; end
end
function windows(f::Feed, tr::Trades, lag)
    F = FullBook(f, tr); tick = reduce(gcd, f.p); M = fill(NaN32, KK, NCOL); live = Bat[]; ref = NaN
    base = zeros(KK + 1); pl = zeros(Int, KK + 1, 2)
    known = false; shown = typemin(Int64); kd = 1; ka = 1; j = 1; no = length(tr.first) - 1; hid = 0
    col(c) = 8 + 8 * (c - 1)
    function decide(k)
        book_ok(F) && known || return
        pl[k, 1] = F.bb; pl[k, 2] = F.ba
    end
    function act(k)                # сначала снимки старых окон, потом новые заявки
        ok = book_ok(F) && known
        if ok
            for (h, H) in enumerate(HS)
                q = k - H; q >= 1 && base[q] != 0 || continue
                M[q, 2+2h-1] = lnp(F.lo - 1 + F.bb) - base[q]; M[q, 2+2h] = lnp(F.lo - 1 + F.ba) - base[q]
            end
            for b in live
                h = findfirst(==(k - b.k), HS); h === nothing && continue
                M[b.k, col(b.c)+2+h] = b.x; M[b.k, col(b.c)+5+h] = b.cr
            end
        end
        filter!(b -> k - b.k < HS[end], live)
        (k <= KK && ok && pl[k, 1] > 0) || return
        bb, ba = pl[k, 1], pl[k, 2]; m = F.lo - 1 + (bb + ba) / 2; base[k] = lnp(m); isnan(ref) && (ref = base[k])
        M[k, 1] = base[k] - ref; M[k, 2] = lnp(F.lo - 1 + ba) - lnp(F.lo - 1 + bb)
        for i in 1:2
            last = 0
            for l in 1:NLV
                d = round(Int, OFFS[l] * 1e-4 * m / tick) * tick; p = i == 1 ? bb - d : ba + d
                (l > 1 && p == last) && continue
                last = p; c = (i - 1) * NLV + l
                (1 <= p <= length(F.bid) && (i == 1 ? p < F.ba : p > F.bb)) || continue
                visible(F, i, p) || (hid += 1; continue)
                E = Float64(i == 1 ? F.bid[p] : F.ask[p])
                push!(live, Bat(k, c, i, p, E, E, 0.0, 0, 0.0, false)); M[k, col(c)+1] = lnp(F.lo - 1 + p) - base[k]; M[k, col(c)+2] = E
            end
        end
    end
    function upto(t)
        while true
            Ta = ka <= KK + 1 && ka < kd ? (ka - 1) * STEP + LATUS : typemax(Int64); Td = kd <= KK + 1 ? (kd - 1) * STEP : typemax(Int64)
            if Ta <= Td; Ta < t || return; act(ka); ka += 1 else; Td < t || return; decide(kd); kd += 1; end
        end
    end
    function trade(j)
        r1, r2 = tr.first[j], tr.first[j+1] - 1; s = tr.s[r1]; t = tr.t[r1]
        for b in live
            b.i == (s == 1 ? 2 : 1) || continue
            at = 0.0; be = 0.0
            for r in r1:r2; x = tr.p[r] - F.lo + 1; x == b.p ? (at += tr.v[r]) : s * (x - b.p) > 0 && (be += tr.v[r]); end
            trade!(b, s, at, be, t)
        end
    end
    while j <= no && tr.t[tr.first[j]] < 0; j += 1; end
    for m in eachindex(f.mt)
        t = f.mt[m]; known |= f.snap[m]; known || continue
        if t >= shown
            while j <= no && tr.t[tr.first[j]] + lag <= t; tj = tr.t[tr.first[j]]; upto(tj); shown > typemin(Int64) && trade(j); j += 1; end
            upto(t)
        end
        apply_msg!(F, f, m); t < shown && continue
        shown = t; ok = book_ok(F)
        for b in live
            book!(b, Float64(b.i == 1 ? F.bid[b.p] : F.ask[b.p]), t)
            ok && !b.cr && (b.i == 1 ? F.ba <= b.p : F.bb >= b.p) && (b.cr = true)
        end
    end
    upto(DAY_US + LATUS + 1)
    return M, tick, hid
end
# Часы дня: те, при которых снятие объёма в стакане чаще идёт в пределах 0,2 с ПОСЛЕ своей сделки
function match_lag(f, tr, tt, mt)
    F = FullBook(f, tr); D = Dict{Tuple{Int,Int32,Int},Vector{Int64}}()
    for m in eachindex(f.mt)
        if !f.snap[m]; for r in f.first[m]:(f.first[m+1]-1)
            i = f.p[r] - F.lo + 1; d = Int(f.side[r] == 1 ? F.bid[i] : F.ask[i]) - Int(f.a[r]); d > 0 && push!(get!(D, (Int(f.side[r]), f.p[r], d), Int64[]), mt[m]); end; end
        apply_msg!(F, f, m)
    end
    n = 0; good = 0; L = Float64[]
    for j in 1:max(1, length(tr.t) ÷ 20000):length(tr.t)
        tr.v[j] >= 100 || continue
        n += 1; c = get(D, (-Int(tr.s[j]), tr.p[j], Int(tr.v[j])), nothing); c === nothing && continue
        z = c .- tt[j]; w = z[argmin(abs.(z))]; abs(w) <= 2_000_000 && (push!(L, w / 1000); good += -1000 <= w <= 200_000)
    end
    return good / max(n, 1), L, n
end
