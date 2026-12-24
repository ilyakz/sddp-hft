# Загрузчик потока BTCUSD (обратный бессрочный контракт Bybit, 21 и 22 октября 2020) в структуру RawData из real_data.jl,
# чтобы replay.jl, bootstrap.jl и run_window работали без изменений.
#
#   julia btc_data.jl 2020-10-21      пересобрать btc/btc_2020-10-21.bin.gz из архива (CSV на диск не распаковывается)
#   d = load_btc("2020-10-21"; t_from, t_to)
#
# Единицы. Цена: шаг 0,5 доллара = TICK = 10, то есть price = доллары × 20. Объём: лот = BTC_LOT долларов контракта.
# Прибыль run_window получается в «единицах цены × лотах». В долларах это приблизительно pnl/20 · BTC_LOT / цена: контракт
# обратный, точная прибыль считается в биткоинах, BTC_LOT·(1/p_покупки − 1/p_продажи). Внутри короткого окна различие второго порядка.
#
# Что значат поля файла (установлено по 21 октября, см. btc/describe_2020-10-21.txt и test_btc.jl):
#  * Строки идут по времени приёма (local_time). exch_time у строк стакана строго растёт, у сделок не убывает, но между собой
#    они перемешаны: сделка приходит позже сообщения стакана, в котором уже учтена.
#  * Строка qtype=0 — одно сообщение стакана с сеткой около 20 мс. price и volume — цена и НОВЫЙ объём одного из уровней,
#    изменённых сообщением (0 — уровень исчез); остальные изменения сообщения видны только по следующему снимку.
#  * Снимок строки qtype=0 — состояние ДО её сообщения.
#  * lob_actual=1 у строки стакана: до следующей строки были ещё сообщения, в файл не попавшие. При lob_actual=0 следующий снимок
#    отличается от текущего ровно на это сообщение.
#  * trade_dir — сторона СТОЯВШЕЙ заявки: +1 сделка по биду (агрессор продавал), −1 по аску (агрессор покупал).
#  * Сделка с временем s учтена в первом сообщении со штампом не раньше s + 7 мс.
#  * break_bbo — сообщение или сделка убирает лучший уровень; lob_discrepancy_count — сколько сделок пачки не сошлись по цене
#    с лучшей ценой снимка; lob_update_failure — поставщик не смог согласовать сделку со стаканом. Здесь не используются.
isdefined(@__MODULE__, :RawData) || include("real_data.jl")

const BTC_LOT = 100                    # долларов контракта в лоте
const BTC_DIR = joinpath(@__DIR__, "btc")
const BTC_ARCHIVE = joinpath(@__DIR__, "..", "data", "BTCUSD_data.tar.gz")
const BTC_TRAIN = "2020-10-21"
const BTC_TEST = "2020-10-22"          # нетронутая проверка: до заморозки настроек не читать и статистик не печатать
const BTC_T0 = 180.0                   # запись 21 октября начинается в 00:03:05
const BTC_POOL = (BTC_T0, 14 * 3600.0) # пул сценариев на 21 октября; позже 14:00 FlowPool строить не даёт
const BTC_VAL = (14 * 3600.0, 86400.0) # оценка настроек на 21 октября

const LAG_NS = 7_000_000               # сделка попадает в сообщение со штампом не раньше s + 7 мс
const HIDDEN_NS = 28_000_000           # дальше этого от следующей строки сделку учло пропущенное сообщение
const RESID_NS = 15_000_000            # пропущенные сообщения закончились не позже чем за один шаг сетки до следующей строки

# ---- Разбор CSV ----

struct BybitDay
    lt::Vector{Int64}        # exch_time сообщения стакана, нс от полуночи
    lp::Vector{Int32}        # цена изменённого уровня, шаги по 0,5 доллара
    lv::Vector{Int32}        # новый объём уровня, доллары
    hid::Vector{Bool}        # lob_actual: до следующей строки есть пропущенные сообщения
    bp::Matrix{Int32}        # 10×N, снимок до сообщения: цены в шагах, объёмы в долларах, от лучшей вглубь
    bv::Matrix{Int32}
    ap::Matrix{Int32}
    av::Matrix{Int32}
    tt::Vector{Int64}        # exch_time сделки, нс от полуночи
    tlo::Vector{Int32}       # наименьшая и наибольшая цена пачки сделок, шаги
    thi::Vector{Int32}
    tv::Vector{Int32}        # объём, доллары
    td::Vector{Int8}         # сторона агрессора: +1 покупка, −1 продажа
    nlines::Int
    nbad::Int                # строк не разобрано
end

const CSV_COLS = 100

# Поле: целая часть, первая цифра дробной, состояние (0 пусто, 1 целое, 2 одна цифра после точки, 3 прочее)
function split_fields!(num::Vector{Int64}, fr::Vector{Int8}, st::Vector{Int8}, s)
    col = 1
    cur = 0
    f = Int8(0)
    state = Int8(0)
    neg = false
    @inbounds for ch in s
        if ch == UInt8('\t')
            col <= CSV_COLS && (num[col] = neg ? -cur : cur; fr[col] = f; st[col] = state)
            col += 1
            cur = 0; f = Int8(0); state = Int8(0); neg = false
        elseif UInt8('0') <= ch <= UInt8('9')
            v = ch - UInt8('0')
            if state <= 1
                cur = 10cur + v; state = Int8(1)
            elseif state == 2 && f == -1
                f = Int8(v)
            elseif v != 0
                state = Int8(3)
            end
        elseif ch == UInt8('.') && state <= 1
            state = Int8(2); f = Int8(-1)
        elseif ch == UInt8('-') && state == 0
            neg = true
        elseif ch != UInt8('\r')
            state = Int8(3)
        end
    end
    col <= CSV_COLS && (num[col] = neg ? -cur : cur; fr[col] = f; st[col] = state)
    return col
end

# Цена в шагах 0,5 доллара; −1 — не кратна шагу или не число
function half_ticks(num, fr, st, k)
    st[k] == 1 && return 2num[k]
    st[k] == 2 && (fr[k] == 5 || fr[k] <= 0) && return 2num[k] + (fr[k] == 5)
    return -1
end

const CSV_HEADER = Dict(1 => "qtype", 2 => "exch_time", 5 => "low_price", 6 => "high_price", 7 => "price", 8 => "volume", 10 => "trade_dir",
    12 => "lob_actual", 15 => "bid_price_0", 16 => "bid_volume_0", 34 => "bid_volume_9", 35 => "ask_price_0", 54 => "ask_volume_9")

function parse_bybit(io, day::String)
    y, m, dd = parse.(Int, split(day, "-"))
    # 21 октября 2020 — 18556-й день от 1970-01-01; оба дня архива в одном месяце
    (y, m) == (2020, 10) || error("ожидается октябрь 2020")
    midnight = Int64(18535 + dd) * 86_400 * 1_000_000_000
    head = split(chomp(readline(io)), '\t')
    length(head) == CSV_COLS && all(head[k] == v for (k, v) in CSV_HEADER) || error("неожиданный заголовок CSV")
    lt = Int64[]; lp = Int32[]; lv = Int32[]; hid = Bool[]
    bp = Int32[]; bv = Int32[]; ap = Int32[]; av = Int32[]
    tt = Int64[]; tlo = Int32[]; thi = Int32[]; tv = Int32[]; td = Int8[]
    num = zeros(Int64, CSV_COLS); fr = zeros(Int8, CSV_COLS); st = zeros(Int8, CSV_COLS)
    snap = zeros(Int32, 40)
    nl = 0
    nbad = 0
    for line in eachline(io)
        nl += 1
        if split_fields!(num, fr, st, codeunits(line)) != CSV_COLS || st[1] != 1 || st[2] != 1 || st[8] == 0 || st[8] == 3 || num[8] < 0
            nbad += 1
            continue
        end
        t = num[2] - midnight
        if num[1] == 0
            p = half_ticks(num, fr, st, 7)
            ok = p > 0 && st[12] == 1
            for k in 0:19
                x = half_ticks(num, fr, st, 15 + 2k)
                ok &= x > 0 && 1 <= st[16+2k] <= 2 && num[16+2k] > 0
                snap[2k+1] = max(x, 0)
                snap[2k+2] = num[16+2k]
            end
            # Снимок: 10 уровней стороны строго упорядочены, стороны не пересекаются
            for k in 1:9
                ok &= snap[2k+1] < snap[2k-1] && snap[20+2k+1] > snap[20+2k-1]
            end
            ok &= snap[21] > snap[1]
            if !ok
                nbad += 1
                continue
            end
            push!(lt, t); push!(lp, p); push!(lv, num[8]); push!(hid, num[12] == 1)
            for k in 0:9
                push!(bp, snap[2k+1]); push!(bv, snap[2k+2]); push!(ap, snap[2k+21]); push!(av, snap[2k+22])
            end
        elseif num[1] == 1
            a = half_ticks(num, fr, st, 5)
            b = half_ticks(num, fr, st, 6)
            if !(0 < a <= b) || abs(num[10]) != 1 || num[8] == 0
                nbad += 1
                continue
            end
            push!(tt, t); push!(tlo, a); push!(thi, b); push!(tv, num[8]); push!(td, -num[10])
        else
            nbad += 1
        end
    end
    return BybitDay(lt, lp, lv, hid, reshape(bp, 10, :), reshape(bv, 10, :), reshape(ap, 10, :), reshape(av, 10, :),
        tt, tlo, thi, tv, td, nl, nbad)
end

read_bybit(day::String; archive = BTC_ARCHIVE) =
    open(io -> parse_bybit(io, day), `tar -xzOf $archive test_bybit_BTCUSD_$(day).csv`)

# ---- Снимки и сделки -> события ----

# Непустой уровень не меньше лота: иначе лучшая цена сдвигалась бы из-за округления
level_lots(v) = v <= 0 ? 0 : max(1, (Int(v) + BTC_LOT ÷ 2) ÷ BTC_LOT)
trade_lots(v) = (Int(v) + BTC_LOT ÷ 2) ÷ BTC_LOT

# Место сделки в ряду снимков: 2i — объём ушёл сообщением строки i, 2i+1 — пропущенным сообщением между строками i и i+1.
# По времени сделка относится к первому сообщению не раньше s + LAG_NS. При резком движении сообщения отстают сильнее, поэтому
# среди ближайших промежутков выбирается тот, где снимок до допускает цену сделки (лучшая цена не хуже неё), снимок после её
# отражает (лучшей цены, более выгодной, чем цена сделки, уже нет) и объём на цене упал не меньше чем на сделку.
const LAG_MAX_NS = 300_000_000

function snap_vol(b::BybitDay, i, s, p)     # объём цены p, стоявший против агрессора s, в снимке строки i
    P, V = s == 1 ? (b.ap, b.av) : (b.bp, b.bv)
    for k in 1:10
        P[k, i] == p && return Int(V[k, i])
    end
    return 0
end

function assign_trades(b::BybitDay)
    n = length(b.lt)
    pos = Vector{Int}(undef, length(b.tt))
    prev = 0
    for (j, t) in enumerate(b.tt)
        i = searchsortedfirst(b.lt, t + LAG_NS)
        c0 = i > 1 && b.hid[i-1] && (i > n || b.lt[i] - t > HIDDEN_NS) ? i - 1 : i
        s = Int(b.td[j])
        near, far = s == 1 ? (b.tlo[j], b.thi[j]) : (b.thi[j], b.tlo[j])
        best = c0
        bestq = Inf
        for c in (c0-1):(c0+15)
            (1 <= c < n && 2c + 1 >= prev && (c <= c0 || b.lt[c] <= t + LAG_MAX_NS)) || continue
            b.lt[c] >= t || b.hid[c] && b.lt[c+1] >= t || continue
            pre, post = s == 1 ? (b.ap[1, c], b.ap[1, c+1]) : (b.bp[1, c], b.bp[1, c+1])
            q = 4.0 * (s * (pre - near) > 0) + 4.0 * (s * (far - post) > 0) +
                (snap_vol(b, c, s, far) - snap_vol(b, c + 1, s, far) < b.tv[j]) + 0.4 * abs(c - c0)
            q < bestq && (best = c; bestq = q)
        end
        p = best <= n && best >= 1 && b.hid[best] && t > b.lt[best] - LAG_NS ? 2best + 1 : 2best
        prev = max(prev, p)
        pos[j] = prev
    end
    return pos
end

# Счётчики преобразования. На диск не пишутся; печатать их можно только для обучающего дня.
Base.@kwdef mutable struct ConvStats
    trades::Int = 0
    trades_small::Int = 0         # меньше половины лота, отброшены
    usd::Int = 0
    usd_small::Int = 0
    trades_edge::Int = 0          # до первого или после последнего снимка, отброшены
    price_ok::Int = 0             # первая цена сделки равна лучшей цене снимка
    full_ok::Int = 0              # и объём на ценах сделки не меньше её объёма
    trades_cross::Int = 0         # цена сделки по другую сторону стакана, отброшены
    usd_cross::Int = 0
    trades_clipped::Int = 0       # часть цен сделки по другую сторону стакана
    pre_cancel::Int = 0           # событий, без которых сделка невозможна: снять более выгодные цены
    pre_limit::Int = 0            #   добавить недостающий объём
    lots_mo::Int = 0
    lots_pre_limit::Int = 0
end

mutable struct Tape
    t::Vector{Float64}
    typ::Vector{Int8}
    dir::Vector{Int8}
    price::Vector{Int32}
    vol::Vector{Int32}
    bb::Vector{Int32}
    ba::Vector{Int32}
    depth::Vector{Int32}
end

# Рабочий стакан: объёмы в лотах на плотной сетке шагов, lo — шаг цены первой ячейки
mutable struct WorkBook
    lo::Int
    bid::Vector{Int32}
    ask::Vector{Int32}
    bb::Int      # лучшие цены, индексы сетки; 0 и length+1 — стороны нет
    ba::Int
    kb::Int      # ниже kb биды и выше ka аски неизвестны
    ka::Int
    minb::Int    # ниже minb и выше maxa сетка заведомо пуста
    maxa::Int
    tns::Int     # время последнего события
end

function rescan!(w::WorkBook)
    while w.bb >= 1 && w.bid[w.bb] == 0
        w.bb -= 1
    end
    while w.ba <= length(w.ask) && w.ask[w.ba] == 0
        w.ba += 1
    end
    return
end

function emit!(o::Tape, w::WorkBook, tns, typ, dir, l, v)
    w.tns = max(w.tns, tns)
    push!(o.t, (w.tns ÷ 1000) / 1e6)
    push!(o.typ, typ); push!(o.dir, dir); push!(o.price, TICK * (w.lo + l - 1)); push!(o.vol, v)
    L = length(w.bid)
    push!(o.bb, w.bb >= 1 ? TICK * (w.lo + w.bb - 1) : 0)
    push!(o.ba, w.ba <= L ? TICK * (w.lo + w.ba - 1) : 0)
    for k in 0:4
        push!(o.depth, 1 <= w.bb - k ? w.bid[w.bb-k] : 0)
        push!(o.depth, w.ba + k <= L ? w.ask[w.ba+k] : 0)
    end
    return
end

# Довести объём цены до x событием: рост — лимитная, падение — отмена
function set_level!(o::Tape, w::WorkBook, tns, s, l, x)
    side = s == 1 ? w.bid : w.ask
    v = x - side[l]
    v == 0 && return
    emit!(o, w, tns, v > 0 ? 0 : 2, s, l, abs(v))
    side[l] = x
    if x > 0
        s == 1 ? (w.bb = max(w.bb, l); w.minb = min(w.minb, l)) : (w.ba = min(w.ba, l); w.maxa = max(w.maxa, l))
    end
    rescan!(w)
    return
end

# Единственный ли это уровень стороны. Последний уровень никогда не снимается: пустой стороны в ленте быть не должно.
only_level(w::WorkBook, s, l) = s == 1 ? w.bb == l && !any(>(0), @view w.bid[1:(l-1)]) : w.ba == l && !any(>(0), @view w.ask[(l+1):end])

# Сделка агрессора s на ценах [a, z] (индексы сетки) объёмом v лотов. Если рабочий стакан её не допускает, сначала добавляются
# события, без которых она не могла пройти: недостающий объём подан, более выгодные цены сняты. Сделка, все цены которой лежат
# по другую сторону стакана, отбрасывается (false); если туда попала часть цен, весь объём относится к остальным.
function trade!(o::Tape, w::WorkBook, tns, s, a, z, v, st::ConvStats)
    a0, z0 = a, z
    s == 1 ? (a = max(a, w.bb + 1)) : (z = min(z, w.ba - 1))
    a > z && return false
    clipped = (a, z) != (a0, z0)
    st.trades_clipped += clipped
    first_l, last_l = s == 1 ? (a, z) : (z, a)
    book = s == 1 ? w.ask : w.bid
    have = sum(Int(book[l]) for l in a:z)
    if !clipped && (s == 1 ? w.ba : w.bb) == first_l
        st.price_ok += 1
        st.full_ok += have >= v - 1
    end
    have > 0 && v - have == 1 && (v = have)      # разница одного лота — округление
    beyond = s == 1 ? any(>(0), @view w.ask[(z+1):end]) : any(>(0), @view w.bid[1:(a-1)])
    need = v - have + !beyond                    # за сделкой должен остаться хотя бы один лот стороны
    if need > 0
        set_level!(o, w, tns, -s, last_l, Int(book[last_l]) + need)
        st.pre_limit += 1
        st.lots_pre_limit += need
    end
    while s == 1 ? w.ba < first_l : w.bb > first_l
        set_level!(o, w, tns, -s, s == 1 ? w.ba : w.bb, 0)
        st.pre_cancel += 1
    end
    emit!(o, w, tns, 1, s, last_l, v)
    st.lots_mo += v
    rem = v
    for l in (s == 1 ? (a:z) : (z:-1:a))
        x = min(rem, Int(book[l]))
        book[l] -= x
        rem -= x
    end
    rescan!(w)
    return true
end

function to_events(b::BybitDay)
    n = length(b.lt)
    st = ConvStats(trades = length(b.tt), usd = sum(Int, b.tv; init = 0))
    lo = min(minimum(b.bp), minimum(b.tlo; init = typemax(Int32))) - 10
    hi = max(maximum(b.ap), maximum(b.thi; init = Int32(0))) + 10
    L = hi - lo + 1
    ix(p) = Int(p) - lo + 1
    w = WorkBook(lo, zeros(Int32, L), zeros(Int32, L), 0, L + 1, 1, L, 1, L, typemin(Int) ÷ 2)
    o = Tape(Float64[], Int8[], Int8[], Int32[], Int32[], Int32[], Int32[], Int32[])
    tb = zeros(Int32, L)     # целевой снимок на той же сетке
    ta = zeros(Int32, L)
    pos = assign_trades(b)
    j = 1
    while j <= length(pos) && pos[j] < 2
        st.trades_edge += 1
        j += 1
    end
    function load!(i)
        fill!(w.bid, 0); fill!(w.ask, 0)
        for k in 1:10
            w.bid[ix(b.bp[k, i])] = level_lots(b.bv[k, i])
            w.ask[ix(b.ap[k, i])] = level_lots(b.av[k, i])
        end
        w.bb = ix(b.bp[1, i]); w.ba = ix(b.ap[1, i]); w.kb = w.minb = ix(b.bp[10, i]); w.ka = w.maxa = ix(b.ap[10, i])
        return
    end
    function run_trades!(upto)
        while j <= length(pos) && pos[j] <= upto
            v = trade_lots(b.tv[j])
            if v == 0
                st.trades_small += 1
                st.usd_small += b.tv[j]
            else
                if !trade!(o, w, b.tt[j], Int(b.td[j]), ix(b.tlo[j]), ix(b.thi[j]), v, st)
                    st.trades_cross += 1
                    st.usd_cross += b.tv[j]
                end
            end
            j += 1
        end
        return
    end
    # Все отличия от целевого снимка на ценах от cb до ca. Только что ставшие известными уровни уже равны целевым, поэтому
    # событие на них возможно, лишь если их задела сделка.
    function to_target!(tns, cb, ca, tbb, tba)
        lb = 0
        la = 0
        for l in w.bb:-1:cb
            w.bid[l] > tb[l] || continue
            tb[l] == 0 && only_level(w, 1, l) ? (lb = l) : set_level!(o, w, tns, 1, l, Int(tb[l]))
        end
        for l in w.ba:ca
            w.ask[l] > ta[l] || continue
            ta[l] == 0 && only_level(w, -1, l) ? (la = l) : set_level!(o, w, tns, -1, l, Int(ta[l]))
        end
        # Подачи: первой идёт сторона, от которой цена уходит, иначе новые заявки пересекли бы ещё не снятый последний уровень
        for s in (tbb >= w.ba ? (-1, 1) : (1, -1))
            if s == 1
                for l in cb:tbb
                    w.bid[l] < tb[l] && set_level!(o, w, tns, 1, l, Int(tb[l]))
                end
                lb > 0 && set_level!(o, w, tns, 1, lb, 0)
            else
                for l in ca:-1:tba
                    w.ask[l] < ta[l] && set_level!(o, w, tns, -1, l, Int(ta[l]))
                end
                la > 0 && set_level!(o, w, tns, -1, la, 0)
            end
        end
        return
    end
    load!(1)
    upto = zeros(Int, n)     # сколько событий предшествует снимку строки i: для сверки ленты с исходными снимками
    for i in 1:(n-1)
        for k in 1:10
            tb[ix(b.bp[k, i+1])] = level_lots(b.bv[k, i+1])
            ta[ix(b.ap[k, i+1])] = level_lots(b.av[k, i+1])
        end
        tbb = ix(b.bp[1, i+1]); tba = ix(b.ap[1, i+1])
        tkb = ix(b.bp[10, i+1]); tka = ix(b.ap[10, i+1])
        # Уровни, вошедшие в видимую глубину снизу, событиями не являются: они просто становятся известны
        for k in 1:10
            l = ix(b.bp[k, i+1]); l < w.kb && (w.bid[l] = tb[l])
            l = ix(b.ap[k, i+1]); l > w.ka && (w.ask[l] = ta[l])
        end
        w.minb = min(w.minb, tkb); w.maxa = max(w.maxa, tka)
        w.bb = max(w.bb, min(tbb, w.kb - 1)); w.ba = min(w.ba, max(tba, w.ka + 1))
        rescan!(w)
        cb = tkb
        ca = tka
        run_trades!(2i)
        if !b.hid[i]
            to_target!(b.lt[i], cb, ca, tbb, tba)
        else
            # Точно известно одно изменение сообщения. Остальные могли случиться позже, их время — перед следующей строкой:
            # так лента никогда не показывает изменение раньше, чем оно произошло.
            l = ix(b.lp[i])
            x = level_lots(b.lv[i])
            s = l <= tbb ? 1 : l >= tba ? -1 : l <= w.bb ? 1 : l >= w.ba ? -1 : 0
            if s == 1 && cb <= l
                while x > 0 && w.ba <= l && !only_level(w, -1, w.ba)
                    set_level!(o, w, b.lt[i], -1, w.ba, 0)
                end
                (x > 0 ? l < w.ba : !only_level(w, 1, l)) && set_level!(o, w, b.lt[i], 1, l, x)
            elseif s == -1 && l <= ca
                while x > 0 && w.bb >= l && !only_level(w, 1, w.bb)
                    set_level!(o, w, b.lt[i], 1, w.bb, 0)
                end
                (x > 0 ? l > w.bb : !only_level(w, -1, l)) && set_level!(o, w, b.lt[i], -1, l, x)
            end
            run_trades!(2i + 1)
            # Сделка, отнесённая к сообщению i+1, может быть старше этого момента. Тогда позже становится она (emit! не даёт времени
            # убывать), а не раньше — изменения стакана: их время неизвестно, и до следующей строки их могло ещё не быть.
            to_target!(max(b.lt[i+1] - RESID_NS, b.lt[i]), cb, ca, tbb, tba)
        end
        # Ушедшие из видимой глубины уровни забываются без событий; w становится снимком строки i+1
        for l in w.minb:(tkb-1)
            w.bid[l] = 0
        end
        for l in (tka+1):w.maxa
            w.ask[l] = 0
        end
        w.kb = w.minb = tkb; w.ka = w.maxa = tka
        for k in 1:10
            tb[ix(b.bp[k, i+1])] = 0
            ta[ix(b.ap[k, i+1])] = 0
        end
        w.bb == tbb && w.ba == tba || error("строка $i: лучшие цены разошлись со снимком")
        for k in 1:10
            w.bid[ix(b.bp[k, i+1])] == level_lots(b.bv[k, i+1]) && w.ask[ix(b.ap[k, i+1])] == level_lots(b.av[k, i+1]) ||
                error("строка $i: объём разошёлся со снимком")
        end
        upto[i+1] = length(o.t)
    end
    st.trades_edge += length(pos) - j + 1
    d = RawData(o.t, o.typ, o.dir, o.price, o.vol, o.bb, o.ba, reshape(o.depth, 10, :))
    return d, st, upto
end

# ---- Проверки целостности, одинаковые для обоих дней ----

function check_events(d::RawData)
    n = length(d)
    n > 0 || error("лента пуста")
    issorted(d.t) || error("время убывает")
    for i in 1:n
        0 < d.bb[i] < d.ba[i] || error("строка $i: стакан перевёрнут или пуст")
        d.depth[1, i] > 0 && d.depth[2, i] > 0 || error("строка $i: пустой лучший уровень")
        all(>=(0), @view d.depth[:, i]) || error("строка $i: отрицательный объём")
        d.vol[i] > 0 && d.typ[i] in (0, 1, 2) && abs(d.dir[i]) == 1 && d.price[i] % TICK == 0 || error("строка $i: негодное событие")
        if d.typ[i] == 0
            (d.dir[i] == 1 ? d.price[i] < d.ba[i] : d.price[i] > d.bb[i]) || error("строка $i: лимитная заявка пересекает стакан")
        end
    end
    # Переход снимка: событие строки i переводит видимые уровни строки i в уровни строки i+1. Цена вне пяти видимых уровней
    # предыдущей строки не проверяется: она только что стала видимой.
    bad = 0
    for i in 1:(n-1)
        for s in (1, -1)
            best, next_best = s == 1 ? (d.bb[i], d.bb[i+1]) : (d.ba[i], d.ba[i+1])
            off = s == 1 ? 1 : 2
            rem = d.typ[i] == 1 && d.dir[i] == -s ? Int(d.vol[i]) : 0
            for k in 0:4
                p = best - s * k * TICK
                v = Int(d.depth[2k+off, i])
                x = min(rem, v)
                v -= x
                rem -= x
                d.typ[i] != 1 && d.dir[i] == s && d.price[i] == p && (v += d.typ[i] == 0 ? d.vol[i] : -d.vol[i])
                kk = s * (Int(next_best) - p) ÷ TICK
                kk > 4 && continue
                bad += v != (kk < 0 ? 0 : d.depth[2kk+off, i+1])
            end
        end
    end
    return bad
end

# ---- Хранение: столбцы, приращения к предыдущей строке, gzip ----

btc_path(day) = joinpath(BTC_DIR, "btc_$(day).bin.gz")

deltas(x) = [i == 1 ? x[1] : x[i] - x[i-1] for i in eachindex(x)]

function save_btc(d::RawData, path)
    us = round.(Int64, d.t .* 1e6)       # микросекунды от полуночи
    dus = deltas(us)
    dus[1] = 0
    open(pipeline(`gzip -nc`, path), "w") do io
        write(io, "BTC1", Int64(length(d)), Int64(BTC_LOT), us[1])
        write(io, UInt32.(dus))
        write(io, d.typ, d.dir, deltas(d.price), d.vol, deltas(d.bb), d.ba .- d.bb)
        for k in 1:10
            write(io, deltas(d.depth[k, :]))
        end
    end
    return
end

function load_btc(day::String; t_from = 0.0, t_to = Inf, path = btc_path(day))
    isfile(path) || error("нет $path: сначала julia btc_data.jl $day")
    open(`gzip -dc $path`) do io
        String(read(io, 4)) == "BTC1" || error("неизвестный формат $path")
        n = read(io, Int64)
        read(io, Int64) == BTC_LOT || error("файл собран с другим размером лота")
        us0 = read(io, Int64)
        col(T) = read!(io, Vector{T}(undef, n))
        t = (us0 .+ cumsum(Int64.(col(UInt32)))) ./ 1e6
        typ = col(Int8); dir = col(Int8)
        price = cumsum(col(Int32)); vol = col(Int32); bb = cumsum(col(Int32)); ba = bb .+ col(Int32)
        r = searchsortedfirst(t, t_from):(searchsortedfirst(t, t_to)-1)
        depth = Matrix{Int32}(undef, 10, length(r))
        for k in 1:10
            depth[k, :] = view(cumsum(col(Int32)), r)
        end
        return RawData(t[r], typ[r], dir[r], Int32.(price[r]), vol[r], Int32.(bb[r]), Int32.(ba[r]), depth)
    end
end

sha(path) = first(split(read(`sha256sum $path`, String)))

# Преобразование дня. Печатается только число строк, число отброшенных строк и итог проверок, для обоих дней одинаково.
function build_btc(day::String; archive = BTC_ARCHIVE, path = btc_path(day))
    raw = read_bybit(day; archive)
    issorted(raw.lt; lt = <=) || error("время сообщений стакана не растёт строго")
    issorted(raw.tt) || error("время сделок убывает")
    d, st, _ = to_events(raw)
    bad = check_events(d)
    mkpath(dirname(path))
    save_btc(d, path)
    e = load_btc(day; path)
    same = all(getfield(d, f) == getfield(e, f) for f in fieldnames(RawData))
    same || error("файл не совпал с памятью после записи")
    msg = """
    $day: строк CSV $(raw.nlines), событий $(length(d))
    отброшено: не разобрано строк $(raw.nbad), сделок меньше половины лота $(st.trades_small), сделок вне ряда снимков $(st.trades_edge), сделок с ценой по другую сторону стакана $(st.trades_cross)
    проверки: переход каждого снимка строки в следующий, строк с расхождением $bad; порядок времени, непересечение сторон, запись и чтение файла — $(bad == 0 ? "пройдены" : "НЕ ПРОЙДЕНЫ")
    sha256 кода $(sha(@__FILE__))
    sha256 данных $(sha(path))
    """
    print(msg)
    write(joinpath(dirname(path), "btc_$(day).meta.txt"), msg)
    return raw, d, st
end

if abspath(PROGRAM_FILE) == @__FILE__
    foreach(build_btc, ARGS)
end
