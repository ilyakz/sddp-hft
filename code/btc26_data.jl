# Загрузчик потока BTCUSD (обратный бессрочный контракт Bybit) за 1 ноября и 1 декабря 2026 года, файлы Tardis.dev, в структуру RawData.
# Раздел Г плана проверки. Запись событий, сделка в рабочем стакане, проверка ленты и формат файла — из btc_data.jl.
#
#   julia btc26_data.jl 2026-11-01      собрать btc26/btc_2026-11-01.bin.gz из ../data/tardis (CSV читается потоком)
#   d = load_btc26("2026-11-01"; t_from, t_to)
#
# Единицы. Шаг цены биржи 0,1 доллара. Сетка укрупнена до STEP26 = 5 долларов = TICK = 10, то есть единица цены = 0,5 доллара.
# Бид округляется вниз, аск вверх. Лот = BTC_LOT = 100 долларов контракта. Доллары прибыли, как в 2020 году, pnl·100/середина:
# единица цены сокращается, потому что контракт обратный.
#
# Что известно о файлах (установлено по 1 ноября, см. btc26/describe_2026-11-01.txt и test_btc26.jl):
#  * Строки стакана с одним временем — одно сообщение, сетка около 20 мс. После сообщения видно ровно 50 цен каждой стороны.
#    Цена, вышедшая за 50-ю, приходит строкой с объёмом 0, а вошедшая — с её объёмом: это не отмена и не новая заявка.
#  * Файл начинается с нескольких обновлений до первого снимка: по ним стакан неизвестен, они пропускаются.
#  * Снимок посреди дня — новое подключение поставщика. Его время бывает старше последнего сообщения, тогда часть
#    обновлений приходит второй раз.
#  * side сделки — сторона агрессора. Строки с одним временем и стороной — один рыночный ордер.
#  * Сделка с временем s учтена в первом сообщении со штампом не раньше s + 2 мс, в соседних — не чаще случайного совпадения.
#    Поэтому поиск подходящего сообщения, как в btc_data.jl, не нужен.
using Dates
isdefined(@__MODULE__, :ConvStats) || include("btc_data.jl")

const BTC26_DIR = joinpath(@__DIR__, "btc26")
const BTC26_SRC = joinpath(@__DIR__, "..", "data")
const BTC26_TRAIN = "2026-11-01"
const BTC26_TEST = "2026-12-01"        # проверка: до запуска final печатаются только счётчики и итог проверок

const STEPS26 = (1, 5, 10, 20, 50, 100, 200, 500)   # шаги сетки из плана, в шагах биржи по 0,1 доллара
const STEP26 = 50                      # выбран правилом choose_step на 1 ноября: 5 долларов
const VMAX26 = 3.0                     # лотов: медианный рыночный ордер 1 ноября, 301 доллар
const DEPTH26 = 50                     # цен каждой стороны в ленте
const LAG26_US = 2_000                 # сделка попадает в сообщение со штампом не раньше s + 2 мс

# Правило плана: наименьший шаг, при котором ст. отклонение середины за 5 с (sd, доллары) не больше двух шагов
choose_step(sd) = STEPS26[findfirst(s -> sd <= 2 * s / 10, STEPS26)]

# ---- Разбор CSV ----

struct BookFeed
    mt::Vector{Int64}        # время биржи сообщения, мкс от полуночи
    snap::Vector{Bool}       # начало полного снимка
    first::Vector{Int}       # первая строка сообщения; на одну запись больше, чем сообщений
    side::Vector{Int8}       # +1 бид, −1 аск
    p::Vector{Int32}         # цена, шаги 0,1 доллара
    a::Vector{Int32}         # новый объём цены, доллары
    nlines::Int
    nbad::Int
    back::Int                # сообщений со временем раньше предыдущего, не считая снимков
end

struct Orders26              # рыночные ордера: строки сделок с одним временем и стороной
    t::Vector{Int64}         # мкс от полуночи
    s::Vector{Int8}          # агрессор: +1 покупка, −1 продажа
    near::Vector{Int32}      # лучшая и худшая для агрессора цены, шаги 0,1 доллара
    far::Vector{Int32}
    v::Vector{Int64}         # доллары
    nlines::Int
    nbad::Int
end

midnight_us(day) = Dates.value(Date(day) - Date(1970)) * 86_400_000_000

# Целое число до запятой или конца строки: (число или −1, место после запятой)
function read_int(c, i)
    x = 0
    k = i
    @inbounds while k <= length(c) && c[k] != UInt8(',')
        d = c[k] - UInt8('0')
        d > 9 && return -1, k
        x = 10x + d
        k += 1
    end
    return k == i ? -1 : x, k + 1
end

# Цена в шагах 0,1 доллара; −1 — не кратна шагу или не число
function read_price(c, i)
    x = 0
    k = i
    frac = -1           # −1 целая часть, иначе сколько цифр после точки прочитано
    @inbounds while k <= length(c) && c[k] != UInt8(',')
        if c[k] == UInt8('.') && frac < 0 && k > i
            frac = 0
        else
            d = c[k] - UInt8('0')
            (d > 9 || frac >= 1 && d != 0) && return -1, k
            frac < 1 && (x = 10x + d)
            frac >= 0 && (frac += 1)
        end
        k += 1
    end
    return k == i ? -1 : frac < 1 ? 10x : x, k + 1
end

const PREFIX26 = "bybit,BTCUSD,"

function parse_book26(io, day)
    readline(io) == "exchange,symbol,timestamp,local_timestamp,is_snapshot,side,price,amount" || error("неожиданный заголовок стакана")
    t0 = midnight_us(day)
    mt = Int64[]; snap = Bool[]; first = Int[]; side = Int8[]; p = Int32[]; a = Int32[]
    nl = 0; nbad = 0; back = 0
    pt = plt = typemin(Int64)
    psn = false
    for line in eachline(io)
        nl += 1
        c = codeunits(line)
        t, i = startswith(line, PREFIX26) ? read_int(c, length(PREFIX26) + 1) : (-1, 1)
        lt, i = t < 0 ? (-1, i) : read_int(c, i)
        ok = lt >= 0
        sn = ok && startswith(SubString(line, i), "true,")
        ok &= sn || startswith(SubString(line, i), "false,")
        i += sn ? 5 : 6
        sd = !ok ? 0 : startswith(SubString(line, i), "bid,") ? 1 : startswith(SubString(line, i), "ask,") ? -1 : 0
        x, i = sd == 0 ? (-1, i) : read_price(c, i + 4)
        v, i = x <= 0 ? (-1, i) : read_int(c, i)
        if !(0 <= v <= typemax(Int32)) || i <= length(c)
            nbad += 1
            continue
        end
        if t != pt || lt != plt || sn != psn
            back += !sn && t < pt && !psn
            push!(mt, t - t0); push!(first, length(p) + 1)
            push!(snap, sn && !(psn && lt == plt))
            pt = t; plt = lt; psn = sn
        end
        push!(side, sd); push!(p, x); push!(a, v)
    end
    push!(first, length(p) + 1)
    return BookFeed(mt, snap, first, side, p, a, nl, nbad, back)
end

function parse_trades26(io, day)
    readline(io) == "exchange,symbol,timestamp,local_timestamp,id,side,price,amount" || error("неожиданный заголовок сделок")
    t0 = midnight_us(day)
    o = Orders26(Int64[], Int8[], Int32[], Int32[], Int64[], 0, 0)
    nl = 0; nbad = 0
    for line in eachline(io)
        nl += 1
        f = split(line, ',')
        ok = length(f) == 8 && f[1] == "bybit" && f[2] == "BTCUSD" && f[6] in ("buy", "sell")
        t = ok ? something(tryparse(Int64, f[3]), -1) : -1
        x = ok ? first(read_price(codeunits(f[7]), 1)) : -1
        v = ok ? something(tryparse(Int64, f[8]), -1) : -1
        if t < 0 || x <= 0 || v <= 0
            nbad += 1
            continue
        end
        s = f[6] == "buy" ? 1 : -1
        if !isempty(o.t) && o.t[end] == t - t0 && o.s[end] == s
            o.near[end] = s * min(s * o.near[end], s * x)
            o.far[end] = s * max(s * o.far[end], s * x)
            o.v[end] += v
        else
            push!(o.t, t - t0); push!(o.s, s); push!(o.near, x); push!(o.far, x); push!(o.v, v)
        end
    end
    return Orders26(o.t, o.s, o.near, o.far, o.v, nl, nbad)
end

function src26(kind, day)
    name = "tardis/BTCUSD_$(kind)_$day.csv.gz"
    path = joinpath(BTC26_SRC, name)
    want = [first(split(l)) for l in eachline(joinpath(BTC26_SRC, "SHA256SUMS")) if endswith(l, name)]
    length(want) == 1 && sha(path) == want[1] || error("контрольная сумма $name не совпала с SHA256SUMS")
    return path
end
read_book26(day) = open(io -> parse_book26(io, day), `gzip -dc $(src26("book", day))`)
read_trades26(day) = open(io -> parse_trades26(io, day), `gzip -dc $(src26("trades", day))`)

# ---- Полный стакан по обновлениям, шаг 0,1 доллара, и суммы по укрупнённым ценам ----

mutable struct FullBook
    lo::Int                  # цена первой ячейки, шаги биржи
    step::Int                # шаг укрупнения, шаги биржи
    klo::Int                 # номер укрупнённой цены первой ячейки сумм
    bid::Vector{Int32}
    ask::Vector{Int32}
    sb::Vector{Int64}        # объёмы укрупнённых цен, доллары
    sa::Vector{Int64}
    bb::Int                  # лучшие и самые дальние видимые цены, индексы
    ba::Int
    lb::Int
    ha::Int
    nb::Int                  # сколько цен видно
    na::Int
    ghosts::Int              # снята цена, которой в стакане не было
end

function FullBook(lo, hi, step)
    n = hi - lo + 1
    klo = fld(lo, step) - 6
    L = cld(hi, step) - klo + 7
    return FullBook(lo, step, klo, zeros(Int32, n), zeros(Int32, n), zeros(Int64, L), zeros(Int64, L), 0, n + 1, n + 1, 0, 0, 0, 0)
end
price_range(b::BookFeed, tr::Orders26) = (Int(min(minimum(b.p), minimum(tr.far; init = typemax(Int32)), minimum(tr.near; init = typemax(Int32)))),
    Int(max(maximum(b.p), maximum(tr.far; init = Int32(0)), maximum(tr.near; init = Int32(0)))))

# Ячейка укрупнённой сетки для цены p в шагах биржи: бид вниз, аск вверх
cell_dn(F::FullBook, p) = fld(Int(p), F.step) - F.klo + 1
cell_up(F::FullBook, p) = cld(Int(p), F.step) - F.klo + 1

function reset!(F::FullBook)
    fill!(F.bid, 0); fill!(F.ask, 0); fill!(F.sb, 0); fill!(F.sa, 0)
    F.bb = F.ha = F.nb = F.na = 0
    F.ba = F.lb = length(F.bid) + 1
    return
end

function apply_msg!(F::FullBook, b::BookFeed, m)
    b.snap[m] && reset!(F)
    @inbounds for r in b.first[m]:(b.first[m+1]-1)
        i = b.p[r] - F.lo + 1
        v = b.a[r]
        if b.side[r] == 1
            old = F.bid[i]
            F.bid[i] = v
            F.sb[cell_dn(F, b.p[r])] += v - old
            F.nb += (v > 0) - (old > 0)
            v > 0 && (F.bb = max(F.bb, i); F.lb = min(F.lb, i))
        else
            old = F.ask[i]
            F.ask[i] = v
            F.sa[cell_up(F, b.p[r])] += v - old
            F.na += (v > 0) - (old > 0)
            v > 0 && (F.ba = min(F.ba, i); F.ha = max(F.ha, i))
        end
        F.ghosts += v == 0 && old == 0
    end
    n = length(F.bid)
    while F.bb >= 1 && F.bid[F.bb] == 0
        F.bb -= 1
    end
    while F.lb <= n && F.bid[F.lb] == 0
        F.lb += 1
    end
    while F.ba <= n && F.ask[F.ba] == 0
        F.ba += 1
    end
    while F.ha >= 1 && F.ask[F.ha] == 0
        F.ha -= 1
    end
    return
end

book_ok(F::FullBook) = F.nb > 0 && F.na > 0 && F.bb < F.ba

# ---- Стакан и сделки -> события ----

Base.@kwdef mutable struct FeedStats
    snaps::Int = 0
    replayed::Int = 0         # сообщений, пришедших второй раз после снимка
    compared::Int = 0         # снимков, сверенных с накопленным стаканом: после повтора оба относятся к одному времени
    snap_diff::Int = 0        #   цен с расхождением
    lost::Int = 0             # снимков, перед которыми сообщения могли потеряться
    pause_us::Int = 0         # наибольший промежуток между сообщениями
    crossed::Int = 0          # сообщений, после которых лучший бид не ниже лучшего аска
    crossed_us::Int = 0       #   и сколько это длилось
    not_full::Int = 0         # сообщений, после которых видно не 50 цен стороны
    ghosts::Int = 0
    msgs::Int = 0             # сообщений, по которым строились события
    part5::Int = 0            #   из них пятая от лучшей укрупнённая цена видна не целиком (по сторонам)
    blind5::Int = 0           #   или не видна совсем
end

# Довести рабочий стакан w до полного стакана событиями со временем tns. В ленте видно 50 цен, это около 30 долларов, поэтому
# укрупнённая цена бывает видна не целиком. Правила:
#  * цена видна целиком — её объём равен сумме, любое изменение — событие;
#  * цена видна частично — объём не меньше видимого и не меньше последнего полностью известного;
#  * цена вне пяти лучших, видная частично или только что ставшая видимой, меняется без события: это не заявка, а обзор.
function sync_work!(o::Tape, w::WorkBook, F::FullBook, tns)
    tbb = cell_dn(F, F.lo + F.bb - 1); tba = cell_up(F, F.lo + F.ba - 1)          # лучшие укрупнённые цены
    vb = cell_dn(F, F.lo + F.lb - 1); va = cell_up(F, F.lo + F.ha - 1)            # самые дальние, видные хотя бы частично
    fullb = cell_up(F, F.lo + F.lb - 1); fulla = cell_dn(F, F.lo + F.ha - 1)      # самые дальние, видные целиком
    target_b(l) = l >= fullb ? level_lots(F.sb[l]) : max(Int(w.bid[l]), level_lots(F.sb[l]))
    target_a(l) = l <= fulla ? level_lots(F.sa[l]) : max(Int(w.ask[l]), level_lots(F.sa[l]))
    for l in vb:(w.bb-5)
        (l < w.kb || l < fullb) && (w.bid[l] = target_b(l))
    end
    for l in (w.ba+5):va
        (l > w.ka || l > fulla) && (w.ask[l] = target_a(l))
    end
    w.minb = min(w.minb, vb); w.maxa = max(w.maxa, va)
    # Сначала всё, что уменьшилось, от лучшей цены вглубь; последняя цена стороны снимается только после новых заявок
    lastb = lasta = 0
    for l in w.bb:-1:vb
        x = target_b(l)
        w.bid[l] > x || continue
        x == 0 && only_level(w, 1, l) ? (lastb = l) : set_level!(o, w, tns, 1, l, x)
    end
    for l in w.ba:va
        x = target_a(l)
        w.ask[l] > x || continue
        x == 0 && only_level(w, -1, l) ? (lasta = l) : set_level!(o, w, tns, -1, l, x)
    end
    # Первой растёт сторона, от которой цена уходит: иначе новые заявки пересекли бы ещё не снятую последнюю цену другой стороны
    for s in (tbb >= w.ba ? (-1, 1) : (1, -1))
        if s == 1
            for l in vb:tbb
                w.bid[l] < target_b(l) && set_level!(o, w, tns, 1, l, target_b(l))
            end
            lastb > 0 && set_level!(o, w, tns, 1, lastb, 0)
        else
            for l in va:-1:tba
                w.ask[l] < target_a(l) && set_level!(o, w, tns, -1, l, target_a(l))
            end
            lasta > 0 && set_level!(o, w, tns, -1, lasta, 0)
        end
    end
    # Ушедшее из обзора забывается без событий, но пять лучших цен остаются с последним известным объёмом
    fb = min(vb, tbb - 4); fa = max(va, tba + 4)
    for l in w.minb:(fb-1)
        w.bid[l] = 0
    end
    for l in (fa+1):w.maxa
        w.ask[l] = 0
    end
    w.minb = fb; w.maxa = fa
    w.kb = fullb; w.ka = fulla
    w.bb == tbb && w.ba == tba || error("лучшие цены разошлись с полным стаканом")
    all(l -> w.bid[l] == level_lots(F.sb[l]), fullb:tbb) && all(l -> w.ask[l] == level_lots(F.sa[l]), tba:fulla) ||
        error("объём разошёлся с полным стаканом")
    return (tbb - 4 < fullb) + (tba + 4 > fulla), (tbb - 4 < vb) + (tba + 4 > va)
end

# watch(F, m, число событий) вызывается после каждого показанного сообщения: этим пользуются описание дня и тест
function to_events26(b::BookFeed, tr::Orders26; step = STEP26, watch = (F, m, n) -> nothing)
    st = ConvStats(trades = length(tr.t), usd = sum(tr.v; init = 0))
    fs = FeedStats()
    F = FullBook(price_range(b, tr)..., step)
    L = length(F.sb)
    w = WorkBook(F.klo, zeros(Int32, L), zeros(Int32, L), 0, L + 1, 1, L, 1, L, typemin(Int) ÷ 2)
    o = Tape(Float64[], Int8[], Int8[], Int32[], Int32[], Int32[], Int32[], Int32[])
    j = 1
    known = false            # был ли первый снимок
    started = false
    shown = typemin(Int64)   # время последнего показанного сообщения
    old = nothing            # стакан до снимка, пришедшего с более ранним временем
    for m in eachindex(b.mt)
        t = b.mt[m]
        if b.snap[m]
            fs.snaps += 1
            if known && t > shown
                fs.lost += 1
            elseif known
                old = (copy(F.bid), copy(F.ask))
            end
            known = true
        end
        known || continue
        # Рабочий стакан начинается с состояния на полночь
        if !started && t >= 0 && book_ok(F)
            started = true
            init_work!(w, F)
            while j <= length(tr.t) && (tr.t[j] < 0 || tr.t[j] + LAG26_US <= shown)
                st.trades_edge += 1
                j += 1
            end
        end
        apply_msg!(F, b, m)
        if t < shown
            fs.replayed += 1
            continue
        end
        if old !== nothing
            if t == shown
                fs.compared += 1
                fs.snap_diff += count(old[1] .!= F.bid) + count(old[2] .!= F.ask)
            end
            old = nothing
        end
        shown > typemin(Int64) && (fs.pause_us = max(fs.pause_us, t - shown))
        shown = t
        fs.not_full += (F.nb != DEPTH26) + (F.na != DEPTH26)
        if !book_ok(F)
            fs.crossed += 1
            fs.crossed_us += m < length(b.mt) ? max(b.mt[m+1] - t, 0) : 0
            continue
        end
        started || continue
        while j <= length(tr.t) && tr.t[j] + LAG26_US <= t
            order!(o, w, F, tr, j, st)
            j += 1
        end
        part, blind = sync_work!(o, w, F, 1000t)
        fs.msgs += 1
        fs.part5 += part
        fs.blind5 += blind
        watch(F, m, length(o.t))
    end
    fs.ghosts = F.ghosts
    st.trades_edge += length(tr.t) - j + 1
    return RawData(o.t, o.typ, o.dir, o.price, o.vol, o.bb, o.ba, reshape(o.depth, 10, :)), st, fs
end

function init_work!(w::WorkBook, F::FullBook)
    foreach(l -> w.bid[l] = level_lots(F.sb[l]), eachindex(w.bid))
    foreach(l -> w.ask[l] = level_lots(F.sa[l]), eachindex(w.ask))
    w.bb = cell_dn(F, F.lo + F.bb - 1); w.ba = cell_up(F, F.lo + F.ba - 1)
    w.kb = cell_up(F, F.lo + F.lb - 1); w.ka = cell_dn(F, F.lo + F.ha - 1)
    w.minb = min(cell_dn(F, F.lo + F.lb - 1), w.bb - 4); w.maxa = max(cell_up(F, F.lo + F.ha - 1), w.ba + 4)
    return
end

function order!(o::Tape, w::WorkBook, F::FullBook, tr::Orders26, j, st::ConvStats)
    v = trade_lots(tr.v[j])
    if v == 0
        st.trades_small += 1
        st.usd_small += tr.v[j]
        return
    end
    a, z = tr.s[j] == 1 ? (cell_up(F, tr.near[j]), cell_up(F, tr.far[j])) : (cell_dn(F, tr.far[j]), cell_dn(F, tr.near[j]))
    if !trade!(o, w, 1000tr.t[j], Int(tr.s[j]), a, z, v, st)
        st.trades_cross += 1
        st.usd_cross += tr.v[j]
    end
    return
end

# Лучшие бид и аск полного стакана (2×K, шаги биржи) на сетке времени с шагом h секунд от полуночи: последнее сообщение не позже
# отметки; 0 — стакан неизвестен
function best_grid(b::BookFeed, h)
    F = FullBook(Int(minimum(b.p)), Int(maximum(b.p)), STEP26)
    grid = 0:round(Int64, 1e6h):(86_400_000_000-1)
    out = zeros(Int, 2, length(grid))
    k = 1
    known = false
    put!() = known && book_ok(F) && (out[1, k] = F.lo + F.bb - 1; out[2, k] = F.lo + F.ba - 1)
    for m in eachindex(b.mt)
        while k <= length(grid) && b.mt[m] > grid[k]
            put!()
            k += 1
        end
        known |= b.snap[m]
        known && apply_msg!(F, b, m)
    end
    while k <= length(grid)
        put!()
        k += 1
    end
    return out
end

# ---- Хранение и сборка ----

btc26_path(day) = joinpath(BTC26_DIR, "btc_$(day).bin.gz")
load_btc26(day::String; path = btc26_path(day), kw...) = load_btc(day; path, kw...)

# Разбор и преобразование дня; исходные строки после выхода отсюда не держатся в памяти
function convert_day26(day)
    b = read_book26(day)
    tr = read_trades26(day)
    issorted(tr.t) || error("время сделок убывает")
    return to_events26(b, tr)..., (book = b.nlines, trades = tr.nlines, orders = length(tr.t), bad = b.nbad + tr.nbad, back = b.back)
end

# Для обоих дней печатается одно и то же: число строк, событий, отброшенных строк и итог проверок.
function build_btc26(day::String)
    d, st, fs, src = convert_day26(day)
    bad = check_events(d)
    mkpath(BTC26_DIR)
    path = btc26_path(day)
    save_btc(d, path)
    e = load_btc26(day)
    same = all(getfield(d, f) == getfield(e, f) for f in fieldnames(RawData))
    checks = ["строк не разобрано" => src.bad, "время сообщений убывает вне снимков" => src.back,
        "сообщений с перекрещенным или пустым стаканом" => fs.crossed, "сообщений, после которых видно не 50 цен стороны" => fs.not_full,
        "снято несуществующих цен" => fs.ghosts, "расхождений снимка с накопленным стаканом" => fs.snap_diff,
        "переходов снимка строки в следующий с расхождением" => bad, "файл не совпал с памятью" => Int(!same)]
    msg = """
    $day: строк CSV стакана $(src.book), сделок $(src.trades) ($(src.orders) ордеров); событий $(length(d))
    отброшено: не разобрано строк $(src.bad), ордеров меньше половины лота $(st.trades_small), вне ряда сообщений $(st.trades_edge), с ценой по другую сторону стакана $(st.trades_cross)
    снимков $(fs.snaps), из них сверено с накопленным стаканом $(fs.compared), после возможной потери сообщений $(fs.lost); повторных сообщений $(fs.replayed)
    проверки: $(join(("$k $v" for (k, v) in checks), "; ")) — $(all(x -> x[2] == 0, checks) ? "пройдены" : "НЕ ПРОЙДЕНЫ")
    шаг сетки $(STEP26 / 10) доллара, лот $BTC_LOT долларов
    sha256 кода $(sha(@__FILE__)) btc26_data.jl, $(sha(joinpath(@__DIR__, "btc_data.jl"))) btc_data.jl
    sha256 данных $(sha(path))
    """
    print(msg)
    write(joinpath(BTC26_DIR, "btc_$(day).meta.txt"), msg)
    return
end

if abspath(PROGRAM_FILE) == @__FILE__
    foreach(build_btc26, ARGS)
end
