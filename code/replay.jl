# Бэктест: воспроизведение реальной ленты с собственными заявками в очереди.
#
# Допущения (они же перечислены в ОТЧЁТ.md):
#  * Состава очереди в файле нет. На момент подачи собственной заявки весь видимый внешний объём цены считается стоящим
#    впереди неё; всё, что приходит позже, встаёт за ней.
#  * Заявки подаются только на видимые уровни (не глубже 5-го от лучшей цены в момент подачи): глубже объём неизвестен.
#  * Внешний поток не реагирует на собственные заявки (малый трейдер). После каждой строки внешний объём пяти уровней
#    приводится к снимку следующей строки, поэтому собственное исполнение не съедает внешнюю очередь и лента не расходится.
#  * Отмена снимает объём по режиму cx (:prop или :back), сами отменяемые заявки неизвестны.
#  * Внешний ЛО, дошедший до собственной заявки, исполняется о неё по цене заявки.
#  * Сетевая и биржевая задержки не моделируются; время расчёта модели — учитывается (см. run_window).
using Printf, Random

# При пропорциональных отменах объёмы дробные. Допуск нужен, чтобы 0,9999999999999998 считалось единицей, а 0,4999999999999982
# половиной лота: иначе решение подать заявку зависело бы от ошибки округления.
const LOT_TOL = 1e-6
const HALF_LOT = 0.5 - LOT_TOL    # заявка меньше половины лота не подаётся и не держится

struct Action
    post::Vector{Tuple{Int,Int,Float64}}    # (сторона 1 бид / 2 аск, уровень сетки симулятора, лоты)
    cancel::Vector{Tuple{Int,Int,Float64}}  # (сторона, уровень, лоты); Inf — вся заявка
    mo::NTuple{2,Float64}                   # рыночные покупка, продажа
    note::Float64                           # обещание LP (для журнала)
    iters::Int                              # итераций SDDP (для журнала)
end
Action(post, cancel, mo, note) = Action(post, cancel, mo, note, 0)
empty_action() = Action(Tuple{Int,Int,Float64}[], Tuple{Int,Int,Float64}[], (0.0, 0.0), 0.0)

# Что видит стратегия в момент решения
struct StratInput
    b::Book
    w::Wallet
    rem::Int          # сколько периодов осталось до конца окна
    seed::Int
end

# Сетка стакана окна. Диапазон цен окна определяет только размер массива и на решения не влияет.
function window_grid(d::RawData, rows; margin = 30)
    lo = typemax(Int32)
    hi = typemin(Int32)
    @inbounds for i in rows
        if goodrow(d, i)
            lo = min(lo, d.bb[i])
            hi = max(hi, d.ba[i])
        end
    end
    base = Int(lo) - margin * TICK
    L = (Int(hi) - Int(lo)) ÷ TICK + 2margin + 1
    return base, L
end

level(base, p) = (Int(p) - base) ÷ TICK + 1

function book_from_snapshot(d::RawData, i::Int, base::Int, L::Int)
    C = [Float64(base + TICK * (k - 1)) for k in 1:L]
    bid0 = zeros(L)
    ask0 = zeros(L)
    for k in 0:4
        lb = level(base, d.bb[i] - k * TICK)
        la = level(base, d.ba[i] + k * TICK)
        1 <= lb <= L && (bid0[lb] = d.depth[2k+1, i])
        1 <= la <= L && (ask0[la] = d.depth[2k+2, i])
    end
    return Book(C, bid0, ask0)
end

# Привести внешний объём цены к снимку
function sync_level!(q::Vector{Ord}, target::Float64, b::Book, side::Symbol, l::Int, cx::Symbol)
    cur = extvol(q)
    if cur > target + 1e-9
        ext_cancel_abs!(b, side, l, cur - target; mode = cx)
        return cur - target
    elseif cur < target - 1e-9
        push_ext!(q, target - cur)
        return target - cur
    end
    return 0.0
end

mutable struct SyncState
    top_bid::Int      # выше этого уровня внешних бидов заведомо нет
    bot_ask::Int      # ниже этого уровня внешних асков заведомо нет
    drift::Float64    # суммарная правка объёма при сверке, лоты
end

# Сверка со снимком строки j (состояние после предыдущего события). Глубже 5 уровней остаётся реконструкция по событиям.
function sync_snapshot!(b::Book, d::RawData, j::Int, base::Int, sy::SyncState, cx::Symbol)
    goodrow(d, j) || return
    L = length(b.C)
    lb = level(base, d.bb[j])
    la = level(base, d.ba[j])
    for l in (lb+1):min(sy.top_bid, L)
        l >= 1 && (sy.drift += sync_level!(b.bid[l], 0.0, b, :bid, l, cx))
    end
    for l in max(sy.bot_ask, 1):(la-1)
        l <= L && (sy.drift += sync_level!(b.ask[l], 0.0, b, :ask, l, cx))
    end
    for k in 0:4
        l = lb - k
        1 <= l <= L && (sy.drift += sync_level!(b.bid[l], Float64(d.depth[2k+1, j]), b, :bid, l, cx))
        l = la + k
        1 <= l <= L && (sy.drift += sync_level!(b.ask[l], Float64(d.depth[2k+2, j]), b, :ask, l, cx))
    end
    sy.top_bid = lb
    sy.bot_ask = la
    return
end

mutable struct OwnBounds
    max_bid::Int   # самый верхний собственный бид (0 — нет)
    min_ask::Int   # самый нижний собственный аск
end

function own_bounds(b::Book)
    L = length(b.C)
    mb = 0
    ma = L + 1
    for l in L:-1:1
        if ownvol(b.bid[l]) > 1e-9
            mb = l
            break
        end
    end
    for l in 1:L
        if ownvol(b.ask[l]) > 1e-9
            ma = l
            break
        end
    end
    return OwnBounds(mb, ma)
end

# Журнал исполнений для разбора: сколько дал спред и сколько забрало движение цены после сделки
mutable struct FillLog
    vol::Float64
    edge0::Float64     # Σ объём × (выгода к середине в момент сделки)
    edge10::Float64    # Σ объём × (выгода к середине через 10 с)
    idx::Vector{Tuple{Int,Int,Float64,Float64}}  # (строка, сторона, цена, объём)
end
FillLog() = FillLog(0.0, 0.0, 0.0, Tuple{Int,Int,Float64,Float64}[])

# Одна строка ленты. Лимитные и отмены вне сетки игнорируются.
function replay_row!(b::Book, w::Wallet, d::RawData, i::Int, base::Int, c::Float64, sy::SyncState, ob::OwnBounds, log::FillLog, cx::Symbol)
    L = length(b.C)
    t = d.typ[i]
    s = d.dir[i]
    v = Float64(d.vol[i])
    if t == 1
        side = s == 1 ? :buy : :sell
        # Ордер не идёт дальше своей цены; остаток встаёт в стакан агрессора, его вносит сверка со следующим снимком
        lim = clamp(level(base, d.price[i]), 1, L)
        fills, _, _ = ext_mo!(b, side, v, lim)
        if !isempty(fills)
            own_side = s == 1 ? :ask : :bid
            book_fills!(b, w, fills, c, own_side)
            for (l, _, x) in fills
                push!(log.idx, (i, own_side == :ask ? 2 : 1, b.C[l], x))
            end
        end
        return
    end
    l = level(base, d.price[i])
    (1 <= l <= L) || return
    if t == 0
        if s == 1
            if ob.min_ask <= l
                fills, _, _ = ext_lo_cross!(b, :bid, l, v)
                book_fills!(b, w, fills, c, :ask)
                for (lv, _, x) in fills
                    push!(log.idx, (i, 2, b.C[lv], x))
                end
                ob.min_ask = own_bounds(b).min_ask
            else
                push_ext!(b.bid[l], v)
            end
            sy.top_bid = max(sy.top_bid, l)
        else
            if ob.max_bid >= l
                fills, _, _ = ext_lo_cross!(b, :ask, l, v)
                book_fills!(b, w, fills, c, :bid)
                for (lv, _, x) in fills
                    push!(log.idx, (i, 1, b.C[lv], x))
                end
                ob.max_bid = own_bounds(b).max_bid
            else
                push_ext!(b.ask[l], v)
            end
            sy.bot_ask = min(sy.bot_ask, l)
        end
    elseif t == 2
        ext_cancel_abs!(b, s == 1 ? :bid : :ask, l, v; mode = cx)
    end
    return
end

# Снять собственные заявки на цене: первыми уходят самые новые, их место в очереди хуже
function cancel_own!(q::Vector{Ord}, amount::Float64)
    rem = amount
    for o in Iterators.reverse(q)
        o.own || continue
        x = min(o.vol, rem)
        o.vol -= x
        rem -= x
        rem <= 0 && break
    end
    # Лот не делится: остаток меньше половины лота не держим
    r = ownvol(q)
    if 0 < r < HALF_LOT
        for o in q
            o.own && (o.vol = 0.0)
        end
    end
    filter!(o -> !(o.own && o.vol <= 1e-9) && !(!o.own && o.vol <= 0.0), q)
    return
end

# Применить действие. Отмены раньше подач; заявка глубже видимых 5 уровней, пересекающая внешнюю цену или собственную
# заявку другой стороны, отклоняется. Суммарный объём на цене не превышает Vmax.
function apply_action!(a::Action, b::Book, w::Wallet, c::Float64, G::Float64, vint::Int, Vmax::Float64, stats)
    for (s, l, x) in a.cancel
        cancel_own!(s == 1 ? b.bid[l] : b.ask[l], x)
    end
    bb = best_ext_bid(b)
    ba = best_ext_ask(b)
    L = length(b.C)
    for (s, l, x) in a.post
        x >= HALF_LOT || continue
        (1 <= l <= L) || continue
        ob = own_bounds(b)
        if s == 1
            if !(bb - 4 <= l < ba) || l >= ob.min_ask
                stats.rejected += 1
                continue
            end
        else
            if !(bb < l <= ba + 4) || l <= ob.max_bid
                stats.rejected += 1
                continue
            end
        end
        q = s == 1 ? b.bid[l] : b.ask[l]
        room = Vmax - ownvol(q)
        lots = min(x, room)
        lots >= HALF_LOT || continue
        own_lo!(b, s == 1 ? :bid : :ask, l, lots, vint)
        stats.posted += lots
    end
    for (s, side) in ((1, :buy), (2, :sell))
        r = a.mo[s]
        r >= HALF_LOT || continue
        F, rem = own_mo!(b, side, r)
        for l in eachindex(F)
            F[l] > 0 || continue
            w.vol += F[l]
            if side == :buy
                w.A -= (b.C[l] + c) * F[l]
                w.S += F[l]
            else
                w.A += (b.C[l] - c) * F[l]
                w.S -= F[l]
            end
        end
    end
    return
end

mutable struct RunStats
    posted::Float64
    rejected::Int
    decisions::Int
    late::Int          # решений, не успевших к следующей границе периода
    taus::Vector{Float64}
    notes::Vector{Float64}
    quoted_periods::Int
    iters::Vector{Int}
end
RunStats() = RunStats(0.0, 0, 0, 0, Float64[], Float64[], 0, Int[])

# Прогон одного окна [T0, T0 + N·dt).
#
# Учёт времени расчёта. delay=1: решение считается по состоянию на T_k и занимает τ_k секунд настоящего счёта; применяется на
# первой границе периода не раньше T_k + τ_k (при τ_k ≤ dt это T_{k+1}, ровно как в дереве модели). Новый счёт начинается
# только после применения предыдущего решения. delay=0: решение применяется сразу на T_k, это допустимо лишь для стратегий
# с пренебрежимым счётом (лесенка, без торговли) или как заведомо нереальная верхняя оценка.
function run_window(strategy, d::RawData, ph::BitVector, T0::Float64, N::Int, dt::Float64; c, G, cx = :prop, delay = 1, Vmax, seed = 1)
    T_end = T0 + N * dt
    rows = rows_between(d, T0, T_end)
    isempty(rows) && return nothing
    i0 = first(rows)
    while !goodrow(d, i0)
        i0 += 1
    end
    base, L = window_grid(d, rows)
    b = book_from_snapshot(d, i0, base, L)
    w = Wallet(0.0, 0.0)
    sy = SyncState(level(base, d.bb[i0]), level(base, d.ba[i0]), 0.0)
    ob = own_bounds(b)
    log = FillLog()
    stats = RunStats()
    pending = nothing
    ready = Inf
    i = first(rows)
    nrow = length(d)
    for k in 0:(N-1)
        Tk = T0 + k * dt
        # Решение, посчитанное к этому моменту, вступает в силу
        if pending !== nothing && ready <= Tk + 1e-9
            apply_action!(pending, b, w, c, G, k + 1, Vmax, stats)
            ob = own_bounds(b)
            pending = nothing
        end
        if pending === nothing && k < N - 1
            inp = StratInput(b, w, N - k, seed * 100_000 + k)
            t0 = time()
            a = strategy(inp)
            τ = time() - t0
            stats.decisions += 1
            push!(stats.taus, τ)
            push!(stats.notes, a.note)
            push!(stats.iters, a.iters)
            τ > dt && (stats.late += 1)
            if delay == 0
                apply_action!(a, b, w, c, G, k + 1, Vmax, stats)
                ob = own_bounds(b)
            else
                pending = a
                ready = Tk + τ
            end
        end
        (ob.max_bid > 0 || ob.min_ask <= L) && (stats.quoted_periods += 1)
        # Лента периода
        t1 = Tk + dt
        while i <= last(rows) && d.t[i] < t1
            if !ph[i] && goodrow(d, i)
                replay_row!(b, w, d, i, base, c, sy, ob, log, cx)
            end
            # Снимок строки-отмены фантомной пары содержит выброшенную заявку, сверять с ним нельзя
            i < nrow && !(ph[i+1] && d.typ[i+1] == 2) && sync_snapshot!(b, d, i + 1, base, sy, cx)
            i += 1
        end
        ob = own_bounds(b)
    end
    gross_before_close = w.A
    S_close = w.S
    close_position!(b, w, c, G)
    # Разбор исполнений: выгода к середине в момент сделки и через 10 секунд
    midnow(j) = (d.bb[j] + d.ba[j]) / 2
    for (j, s, p, x) in log.idx
        j10 = min(searchsortedfirst(d.t, d.t[j] + 10.0), nrow)
        sgn = s == 2 ? 1.0 : -1.0   # аск исполнен: мы продали; выгодно, если цена сделки выше середины
        log.vol += x
        log.edge0 += x * sgn * (p - midnow(j))
        log.edge10 += x * sgn * (p - midnow(j10))
    end
    return (; pnl = w.A, vol = w.vol, S_close = abs(S_close), drift = sy.drift, nrows = length(rows),
        fills = log.vol, edge0 = log.edge0, edge10 = log.edge10, stats)
end

# ---- Стратегии ----

no_trade(inp::StratInput) = empty_action()

# Лесенка: q лотов на k ценах каждой стороны, начиная с отступа off от лучшей цены.
# persist=true: заявка на целевой цене остаётся и бережёт место в очереди; иначе заявки переставляются каждый период.
# Smax: при позиции не меньше Smax сторона, увеличивающая её, снимается.
function ladder_strategy(q, k, off, Smax, persist)
    return function (inp::StratInput)
        b = inp.b
        L = length(b.C)
        bb = best_ext_bid(b)
        ba = best_ext_ask(b)
        post = Tuple{Int,Int,Float64}[]
        cancel = Tuple{Int,Int,Float64}[]
        S = inp.w.S
        tb = (S < Smax - LOT_TOL && inp.rem > 1) ? [bb - off - d for d in 0:(k-1)] : Int[]
        ta = (S > -Smax + LOT_TOL && inp.rem > 1) ? [ba + off + d for d in 0:(k-1)] : Int[]
        for l in 1:L
            ob = ownvol(b.bid[l])
            oa = ownvol(b.ask[l])
            if ob > 1e-9
                (!persist || !(l in tb)) && push!(cancel, (1, l, Inf))
            end
            if oa > 1e-9
                (!persist || !(l in ta)) && push!(cancel, (2, l, Inf))
            end
        end
        for l in tb
            have = persist ? ownvol(b.bid[l]) : 0.0
            q - have >= HALF_LOT && push!(post, (1, l, q - have))
        end
        for l in ta
            have = persist ? ownvol(b.ask[l]) : 0.0
            q - have >= HALF_LOT && push!(post, (2, l, q - have))
        end
        return Action(post, cancel, (0.0, 0.0), 0.0)
    end
end
