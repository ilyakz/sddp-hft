# Чтение дня Tardis (Bybit, BitMEX) с настоящим шагом цены биржи, без укрупнения. Скопировано из profit/code/tape.jl, биржа стала параметром.
# Правила сборки — те же, что в проверенном загрузчике code/btc26_data.jl: строки с одним временем — одно сообщение;
# снимок обнуляет стакан; сообщение старше показанного применяется, но не показывается; сделка со временем s учтена в первом
# сообщении со временем не раньше s + 2 мс. Отличие: сделки хранятся построчно, по ценам.
using Dates

# Сделка со временем s учитывается перед первым сообщением стакана со временем не раньше s + LAG (мкс). Проверка по данным — lag.jl.
# Часы. Bybit: время биржи. BitMEX: время приёма, потому что времени биржи у стакана нет.
const LOCAL = Dict("bybit" => false, "bitmex" => true)
# У BitMEX снятие объёма часто приходит на 1–60 мс раньше сделки, поэтому сделка учитывается заранее, а pend не даёт посчитать снятие дважды.
const LAG = Dict("bybit" => 2_000, "bitmex" => -100_000)
const DAY_US = 86_400_000_000

struct Feed
    mt::Vector{Int64}; snap::Vector{Bool}; first::Vector{Int}
    side::Vector{Int8}; p::Vector{Int32}; a::Vector{Int32}
    bad::Int; back::Int
end
struct Trades          # строка — одна цена одного рыночного ордера
    t::Vector{Int64}; s::Vector{Int8}; p::Vector{Int32}; v::Vector{Int64}
    first::Vector{Int}     # начало каждого ордера (время и сторона); на одну запись больше, чем ордеров
    bad::Int
end

midnight_us(day) = Dates.value(Date(day) - Date(1970)) * DAY_US

function rd_int(c, i)
    x = 0; k = i
    @inbounds while k <= length(c) && c[k] != UInt8(',')
        d = c[k] - UInt8('0')
        d > 9 && return -1, k
        x = 10x + d; k += 1
    end
    return k == i ? -1 : x, k + 1
end
# Цена в единицах 10^-dec; −1 — лишние знаки или не число
function rd_price(c, i, dec)
    x = 0; k = i; f = -1
    @inbounds while k <= length(c) && c[k] != UInt8(',')
        if c[k] == UInt8('.') && f < 0 && k > i
            f = 0
        else
            d = c[k] - UInt8('0')
            (d > 9 || f >= dec && d != 0) && return -1, k
            f < dec && (x = 10x + d)
            f >= 0 && (f += 1)
        end
        k += 1
    end
    k == i && return -1, k + 1
    for _ in (max(f, 0)+1):dec; x *= 10; end
    return x, k + 1
end

function parse_book(io, day, ex, sym, dec, pmin = 0, pmax = typemax(Int32))
    readline(io) == "exchange,symbol,timestamp,local_timestamp,is_snapshot,side,price,amount" || error("заголовок стакана")
    t0 = midnight_us(day); pre = "$ex,$sym,"; loc = LOCAL[ex]
    mt = Int64[]; snap = Bool[]; first = Int[]; side = Int8[]; p = Int32[]; a = Int32[]
    bad = 0; back = 0; pt = plt = typemin(Int64); psn = false
    for line in eachline(io)
        c = codeunits(line)
        t, i = startswith(line, pre) ? rd_int(c, length(pre) + 1) : (-1, 1)
        lt, i = t < 0 ? (-1, i) : rd_int(c, i)
        ok = lt >= 0
        sn = ok && c[i] == UInt8('t'); i += sn ? 5 : 6
        sd = !ok ? 0 : c[i] == UInt8('b') ? 1 : c[i] == UInt8('a') ? -1 : 0
        x, i = sd == 0 ? (-1, i) : rd_price(c, i + 4, dec)
        v, i = x <= 0 ? (-1, i) : rd_int(c, i)
        if !(0 <= v <= typemax(Int32)) || i <= length(c)
            bad += 1; continue
        end
        if t != pt || lt != plt || sn != psn
            back += !sn && t < pt && !psn
            push!(mt, (loc ? lt : t) - t0); push!(first, length(p) + 1); push!(snap, sn && !(psn && lt == plt))
            pt = t; plt = lt; psn = sn
        end
        pmin <= x <= pmax || continue
        push!(side, sd); push!(p, x); push!(a, v)
    end
    push!(first, length(p) + 1)
    return Feed(mt, snap, first, side, p, a, bad, back)
end

function parse_trades(io, day, ex, sym, dec)
    readline(io) == "exchange,symbol,timestamp,local_timestamp,id,side,price,amount" || error("заголовок сделок")
    t0 = midnight_us(day)
    t = Int64[]; s = Int8[]; p = Int32[]; v = Int64[]; first = Int[]; bad = 0
    for line in eachline(io)
        f = split(line, ',')
        ok = length(f) == 8 && f[1] == ex && f[2] == sym && f[6] in ("buy", "sell")
        tt = ok ? something(tryparse(Int64, f[LOCAL[ex] ? 4 : 3]), -1) : -1
        x = ok ? rd_price(codeunits(f[7]), 1, dec)[1] : -1
        vv = ok ? something(tryparse(Int64, f[8]), -1) : -1
        if tt < 0 || x <= 0 || vv <= 0; bad += 1; continue; end
        sd = f[6] == "buy" ? 1 : -1
        if isempty(t) || t[end] != tt - t0 || s[end] != sd
            push!(first, length(t) + 1)
        elseif p[end] == x
            v[end] += vv; continue
        end
        push!(t, tt - t0); push!(s, sd); push!(p, x); push!(v, vv)
    end
    push!(first, length(t) + 1)
    issorted(t) || error("время сделок убывает")
    return Trades(t, s, p, v, first, bad)
end

const DEC = Dict("BTCUSD" => 2, "ETHUSD" => 2, "XRPUSD" => 5, "XBTUSD" => 2)
openz(f, path) = open(f, `gzip -dc $path`)
# Уровни дальше чем вдвое от цен дня отбрасываются: у BitMEX в стакане есть заявки до миллиона долларов
function load_book(path, day, ex, sym, tr)
    lo, hi = extrema(tr.p); return openz(io -> parse_book(io, day, ex, sym, DEC[sym], lo ÷ 2, 2 * Int(hi)), path)
end
load_trades(path, day, ex, sym) = openz(io -> parse_trades(io, day, ex, sym, DEC[sym]), path)

# Полный стакан. Лучшие цены по каждой стороне ведутся указателями.
mutable struct FullBook
    lo::Int
    bid::Vector{Int32}; ask::Vector{Int32}
    bb::Int; ba::Int; nb::Int; na::Int      # bb, ba — индексы; nb, na — сколько цен видно
end
function FullBook(f::Feed, tr::Trades)
    lo = Int(min(minimum(f.p), minimum(tr.p; init = typemax(Int32)))) - 2
    hi = Int(max(maximum(f.p), maximum(tr.p; init = Int32(0)))) + 2
    n = hi - lo + 1
    return FullBook(lo, zeros(Int32, n), zeros(Int32, n), 0, n + 1, 0, 0)
end
function apply_msg!(F::FullBook, f::Feed, m)
    if f.snap[m]
        fill!(F.bid, 0); fill!(F.ask, 0); F.bb = 0; F.ba = length(F.bid) + 1; F.nb = F.na = 0
    end
    @inbounds for r in f.first[m]:(f.first[m+1]-1)
        i = f.p[r] - F.lo + 1; v = f.a[r]
        if f.side[r] == 1
            F.nb += (v > 0) - (F.bid[i] > 0); F.bid[i] = v; v > 0 && (F.bb = max(F.bb, i))
        else
            F.na += (v > 0) - (F.ask[i] > 0); F.ask[i] = v; v > 0 && (F.ba = min(F.ba, i))
        end
    end
    n = length(F.bid)
    @inbounds while F.bb >= 1 && F.bid[F.bb] == 0; F.bb -= 1; end
    @inbounds while F.ba <= n && F.ask[F.ba] == 0; F.ba += 1; end
    return
end
book_ok(F) = F.nb > 0 && F.na > 0 && F.bb < F.ba
