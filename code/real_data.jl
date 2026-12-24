# Загрузчик реального потока ордеров RTS (diplom/ordint_01072014.txt).
# Поля строки: год месяц день час минута секунда мс тип направление цена объём лучший_бид лучший_аск
#              затем 10 чисел: b1 a1 b2 a2 ... b5 a5.
# Снимок в строке относится к состоянию ДО события этой строки (проверено в explore_real.jl).

const TICK = 10          # шаг цены, пункты
const RTS_PATH = joinpath(@__DIR__, "..", "data", "ordint_01072014.txt")

struct RawData
    t::Vector{Float64}       # секунды от полуночи
    typ::Vector{Int8}        # 0 лимитная, 1 рыночная, 2 отмена
    dir::Vector{Int8}        # +1 покупка, -1 продажа
    price::Vector{Int32}
    vol::Vector{Int32}
    bb::Vector{Int32}        # лучший бид до события
    ba::Vector{Int32}        # лучший аск до события
    depth::Matrix{Int32}     # 10×N: b1 a1 b2 a2 ... до события
end
Base.length(d::RawData) = length(d.t)

# Читает строки с временем в [t_from, t_to). Строки вне интервала не разбираются дальше времени,
# поэтому калибровочный запуск физически не держит в памяти проверочную часть.
function load_raw(path = RTS_PATH; t_from = 0.0, t_to = Inf)
    bytes = read(path)
    n = length(bytes)
    nmax = count(==(UInt8('\n')), bytes) + 1
    t = Vector{Float64}(undef, nmax); typ = Vector{Int8}(undef, nmax); dir = Vector{Int8}(undef, nmax)
    price = Vector{Int32}(undef, nmax); vol = Vector{Int32}(undef, nmax)
    bb = Vector{Int32}(undef, nmax); ba = Vector{Int32}(undef, nmax)
    depth = Matrix{Int32}(undef, 10, nmax)
    vals = zeros(Int64, 23)
    pos = 1
    k = 0
    @inbounds while pos <= n
        col = 0
        cur = 0
        sign = 1
        inside = false
        while pos <= n && bytes[pos] != UInt8('\n')
            ch = bytes[pos]
            if ch == UInt8('\t') || ch == UInt8('\r') || ch == UInt8(' ')
                if inside
                    col += 1
                    col <= 23 && (vals[col] = sign * cur)
                    cur = 0; sign = 1; inside = false
                end
            elseif ch == UInt8('-')
                sign = -1; inside = true
            elseif ch == UInt8('+')
                inside = true
            else
                cur = 10cur + (ch - UInt8('0')); inside = true
            end
            pos += 1
        end
        if inside
            col += 1
            col <= 23 && (vals[col] = sign * cur)
        end
        pos += 1
        col == 23 || continue
        tt = 3600.0 * vals[4] + 60.0 * vals[5] + vals[6] + vals[7] / 1000
        (tt < t_from || tt >= t_to) && continue
        k += 1
        t[k] = tt; typ[k] = vals[8]; dir[k] = vals[9]; price[k] = vals[10]; vol[k] = vals[11]
        bb[k] = vals[12]; ba[k] = vals[13]
        for j in 1:10
            depth[j, k] = vals[13 + j]
        end
    end
    return RawData(t[1:k], typ[1:k], dir[1:k], price[1:k], vol[1:k], bb[1:k], ba[1:k], depth[:, 1:k])
end

hms(s) = hms_str(Int(floor(s)))
hms_str(s) = string(lpad(s ÷ 3600, 2, '0'), ":", lpad((s % 3600) ÷ 60, 2, '0'), ":", lpad(s % 60, 2, '0'))

# ---- Деление дня. Граница — клиринг: в файле нет строк с 13:59:59 до 14:03:00. ----
const T_OPEN = 10 * 3600.0
const T_CALIB_END = 14 * 3600.0                # калибровка: [10:00, 14:00)
const T_TEST_START = 14 * 3600.0 + 3 * 60.0    # проверка:   [14:03, 18:45)
const T_CLOSE = 18 * 3600.0 + 45 * 60.0
const T_FIT_END = 12 * 3600.0                  # внутри калибровки: [10:00,12:00) пул, [12:00,14:00) выбор настроек

load_calib(path = RTS_PATH) = load_raw(path; t_to = T_CALIB_END)
load_test(path = RTS_PATH) = load_raw(path; t_from = T_TEST_START, t_to = T_CLOSE)

goodrow(d::RawData, i) = d.bb[i] > 0 && d.ba[i] > d.bb[i]

# Индексы строк с временем в [t0, t1)
rows_between(d::RawData, t0, t1) = searchsortedfirst(d.t, t0):(searchsortedfirst(d.t, t1)-1)

# Пара «заявка и её отмена» подряд, не дольше 2 мс, с той же стороной, ценой и объёмом не меняет стакан и ни с кем не может
# встретиться. В ленте после РО, съевшего цену, такая пара идёт как след агрессора. Возвращает маску строк, которые пропустить.
# Время сравнивается в целых микросекундах: в двоичных дробях разность ровно в 2 мс бывает чуть больше 0,002.
function phantom_mask(d::RawData)
    m = falses(length(d))
    i = 1
    while i < length(d)
        if d.typ[i] == 0 && d.typ[i+1] == 2 && d.dir[i] == d.dir[i+1] && d.price[i] == d.price[i+1] && d.vol[i] == d.vol[i+1] && round(Int, 1e6 * (d.t[i+1] - d.t[i])) <= 2000
            m[i] = true
            m[i+1] = true
            i += 2
        else
            i += 1
        end
    end
    return m
end

# Событие окна потока: rel — уровень относительно лучшего бида В НАЧАЛЕ окна (шаги цены, вверх положительно).
# У РО это предельная цена: дальше неё объём не идёт, остаток встаёт в стакан агрессора.
struct RelEvent
    kind::Int8      # 1 mo_buy, 2 mo_sell, 3 lo_bid, 4 lo_ask, 5 cxv_bid, 6 cxv_ask
    rel::Int16
    x::Float32
end

const REL_MAX = 25     # события дальше этого уровня в сценарий не входят

function rel_event(d::RawData, i, anchor)
    t, s, p, v = d.typ[i], d.dir[i], d.price[i], Float32(d.vol[i])
    v > 0 || return nothing
    rel = (Int(p) - Int(anchor)) ÷ TICK
    t == 1 && return RelEvent(s == 1 ? 1 : 2, Int16(clamp(rel, -REL_MAX, REL_MAX)), v)
    abs(rel) > REL_MAX && return nothing
    kind = t == 0 ? (s == 1 ? 3 : 4) : (s == 1 ? 5 : 6)
    return RelEvent(kind, Int16(rel), v)
end

# Признаки начала окна для условного бутстрапа
imbalance(b1, a1) = (b1 + a1) > 0 ? (b1 - a1) / (b1 + a1) : 0.0
imb_bucket(x) = x < -1 / 3 ? 1 : x > 1 / 3 ? 3 : 2
spread_bucket(spread_ticks) = spread_ticks <= 1 ? 1 : spread_ticks == 2 ? 2 : 3

# Пул окон потока длины dt на сетке с шагом stride. Окно: события в уровнях от своего лучшего бида и стартовый стакан
# из снимка в начале окна. Часть дня задаётся (t0, t1); позже конца калибровки пул строить запрещено.
struct FlowPool
    dt::Float64
    ev::Vector{RelEvent}
    ranges::Vector{UnitRange{Int}}                 # события окна в ev
    start::Vector{Float64}                         # время начала окна
    spread::Vector{Int16}                          # спред начала окна, шаги
    bid0::Matrix{Float32}                          # 5×окна: объёмы бида от лучшей цены вглубь
    ask0::Matrix{Float32}
    strata::Dict{Tuple{Int,Int,Int},Vector{Int}}   # (спред, дисбаланс, глубина у лучших цен) -> окна
    bysp::Dict{Int,Vector{Int}}                    # спред -> окна
    deep_fill::Float64                             # медиана объёма 5-го уровня: чем заполнять цены глубже снимка
    touch_med::Float64                             # медиана b1+a1: порог глубины у лучших цен
    t0::Float64
    t1::Float64
end

touch_bucket(b1, a1, med) = b1 + a1 < med ? 1 : 2

function FlowPool(d::RawData, t0, t1, dt; stride = dt)
    t1 <= T_CALIB_END || error("пул окон потока может содержать только калибровочную часть")
    idx = rows_between(d, t0, t1)
    ph = phantom_mask(d)
    clean(i) = goodrow(d, i) && !(ph[i] && d.typ[i] == 2)
    touch = sort!([Float64(d.depth[1, i] + d.depth[2, i]) for i in idx if goodrow(d, i)])
    tmed = touch[length(touch)÷2+1]
    sub = vec(@view d.depth[9:10, idx])
    fill = Float64(sort(sub)[length(sub)÷2+1])

    ev = RelEvent[]
    ranges = UnitRange{Int}[]
    start = Float64[]
    spread = Int16[]
    bids = Float32[]
    asks = Float32[]
    strata = Dict{Tuple{Int,Int,Int},Vector{Int}}()
    bysp = Dict{Int,Vector{Int}}()
    tw = Float64(t0)
    while tw + dt <= t1 + 1e-9
        rows = rows_between(d, tw, tw + dt)
        k0 = isempty(rows) ? 0 : (something(findfirst(clean, rows), 0))
        if k0 > 0
            i0 = rows[k0]
            anchor = d.bb[i0]
            a = length(ev) + 1
            for i in rows
                i < i0 && continue
                (ph[i] || !goodrow(d, i)) && continue
                e = rel_event(d, i, anchor)
                e === nothing || push!(ev, e)
            end
            push!(ranges, a:length(ev))
            push!(start, tw)
            sp = (d.ba[i0] - d.bb[i0]) ÷ TICK
            push!(spread, Int16(sp))
            for k in 0:4
                push!(bids, d.depth[2k+1, i0])
                push!(asks, d.depth[2k+2, i0])
            end
            w = length(ranges)
            b1, a1 = d.depth[1, i0], d.depth[2, i0]
            key = (spread_bucket(sp), imb_bucket(imbalance(b1, a1)), touch_bucket(b1, a1, tmed))
            push!(get!(strata, key, Int[]), w)
            push!(get!(bysp, spread_bucket(sp), Int[]), w)
        end
        tw += stride
    end
    return FlowPool(Float64(dt), ev, ranges, start, spread, reshape(bids, 5, :), reshape(asks, 5, :),
        strata, bysp, fill, tmed, Float64(t0), Float64(t1))
end

# Выбор окна: conditional=true — из окон с тем же спредом, дисбалансом и глубиной, иначе из всех.
function draw_window(rng, pool::FlowPool, spread_ticks, b1, a1; conditional = true)
    if conditional
        sp = spread_bucket(spread_ticks)
        cand = get(pool.strata, (sp, imb_bucket(imbalance(b1, a1)), touch_bucket(b1, a1, pool.touch_med)), Int[])
        length(cand) >= 20 && return rand(rng, cand)
        cand = get(pool.bysp, sp, Int[])
        length(cand) >= 20 && return rand(rng, cand)
    end
    return rand(rng, 1:length(pool.ranges))
end
