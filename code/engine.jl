# Точный симулятор стакана (price-time priority) — "истина", по которой проверяется любая политика.
# Цены C[l] возрастают по l. Заявки на цене l лежат в очереди FIFO.
mutable struct Ord
    own::Bool
    vint::Int      # номер периода подачи (для собственных)
    vol::Float64
end

mutable struct Book
    C::Vector{Float64}
    bid::Vector{Vector{Ord}}
    ask::Vector{Vector{Ord}}
end

function Book(C, bid0, ask0)
    L = length(C)
    b = [bid0[l] > 0 ? [Ord(false, 0, Float64(bid0[l]))] : Ord[] for l in 1:L]
    a = [ask0[l] > 0 ? [Ord(false, 0, Float64(ask0[l]))] : Ord[] for l in 1:L]
    return Book(collect(Float64, C), b, a)
end

copybook(b::Book) = Book(b.C,
    [[Ord(o.own, o.vint, o.vol) for o in q] for q in b.bid],
    [[Ord(o.own, o.vint, o.vol) for o in q] for q in b.ask])

extvol(q::Vector{Ord}) = sum((o.vol for o in q if !o.own); init = 0.0)
ownvol(q::Vector{Ord}) = sum((o.vol for o in q if o.own); init = 0.0)
function best_bid(b::Book)
    for l in length(b.C):-1:1
        extvol(b.bid[l]) + ownvol(b.bid[l]) > 1e-9 && return l
    end
    return 0
end
function best_ask(b::Book)
    for l in 1:length(b.C)
        extvol(b.ask[l]) + ownvol(b.ask[l]) > 1e-9 && return l
    end
    return length(b.C) + 1
end
# Лучшие цены только по внешним заявкам: собственные заявки не считаются пересечением
function best_ext_bid(b::Book)
    for l in length(b.C):-1:1
        extvol(b.bid[l]) > 1e-9 && return l
    end
    return 0
end
function best_ext_ask(b::Book)
    for l in 1:length(b.C)
        extvol(b.ask[l]) > 1e-9 && return l
    end
    return length(b.C) + 1
end

# Внешний рыночный ордер. side=:buy идёт по аскам снизу вверх, :sell — по бидам сверху вниз, не дальше уровня lim
# (предельная цена ордера; 0 — предела нет). Без предела остаток ордера, который на бирже встал в стакан, прошёл бы вглубь
# и исполнил собственные заявки, которых на деле не касался.
# Возвращает вектор (l, vint, объём) исполнений собственных заявок и "комнаты" для нулевых маркеров.
function ext_mo!(b::Book, side::Symbol, R::Float64, lim::Int = 0)
    fills = Tuple{Int,Int,Float64}[]
    rooms = Dict{Tuple{Int,Int},Float64}()
    rem = R
    L = length(b.C)
    levels = side == :buy ? (1:(lim == 0 ? L : min(lim, L))) : (L:-1:max(lim, 1))
    book = side == :buy ? b.ask : b.bid
    for l in levels
        for o in book[l]
            if o.own
                rooms[(l, o.vint)] = rem
                x = min(o.vol, rem)
                if x > 0
                    push!(fills, (l, o.vint, x))
                    o.vol -= x
                    rem -= x
                end
            else
                x = min(o.vol, rem)
                o.vol -= x
                rem -= x
            end
        end
    end
    return fills, rooms, rem
end

# Подряд стоящие внешние заявки неотличимы (FIFO между ними и пропорциональная отмена одинаковы для их суммы),
# поэтому новая добавляется к последней внешней: очередь не растёт на длинных реальных окнах.
function push_ext!(q::Vector{Ord}, v::Float64)
    if !isempty(q) && !q[end].own
        q[end].vol += v
    else
        push!(q, Ord(false, 0, v))
    end
    return
end

# Внешний ЛО: встаёт в конец очереди; пересекающая заявка отбрасывается (упрощение: post-only).
function ext_lo!(b::Book, side::Symbol, l::Int, v::Float64)
    if side == :bid
        l < best_ext_ask(b) && push_ext!(b.bid[l], v)
    else
        l > best_ext_bid(b) && push_ext!(b.ask[l], v)
    end
    return
end

# Внешний ЛО, цена которого дошла до собственной заявки на другой стороне. Внешних заявок там нет (иначе в ленте
# это была бы сделка), поэтому он исполняется только о собственные заявки, а остаток встаёт в очередь. Это самое
# невыгодное исполнение: цена прошла сквозь заявку. Возвращает то же, что ext_mo!, плюс принят ли остаток.
function ext_lo_cross!(b::Book, side::Symbol, l::Int, v::Float64)
    fills = Tuple{Int,Int,Float64}[]
    rooms = Dict{Tuple{Int,Int},Float64}()
    rem = v
    levels = side == :bid ? (1:l) : (length(b.C):-1:l)
    book = side == :bid ? b.ask : b.bid
    for lv in levels, o in book[lv]
        o.own || continue
        rooms[(lv, o.vint)] = rem
        x = min(o.vol, rem)
        if x > 0
            push!(fills, (lv, o.vint, x))
            o.vol -= x
            rem -= x
        end
    end
    rem > 0 && ext_lo!(b, side, l, rem)
    return fills, rooms, rem
end

# Внешний ОМ: пропорционально уменьшает внешние заявки на цене l (формулы (58),(64) диплома).
function ext_cancel!(b::Book, side::Symbol, l::Int, keep::Float64)
    q = side == :bid ? b.bid[l] : b.ask[l]
    for o in q
        o.own || (o.vol *= keep)
    end
    return
end

# Внешняя отмена, заданная абсолютным объёмом. Какая именно заявка снята, в ленте неизвестно, поэтому режим явный:
#   :prop  — пропорционально по всей внешней очереди цены (объём впереди собственной заявки тает в той же доле);
#   :back  — с конца очереди: впереди собственной заявки объём уходит последним (осторожная оценка исполнения);
#   :front — с начала очереди (оптимистичная оценка).
# Собственные заявки не затрагиваются. Отмена сверх внешнего объёма обнуляет его.
function ext_cancel_abs!(b::Book, side::Symbol, l::Int, v::Float64; mode::Symbol = :prop)
    q = side == :bid ? b.bid[l] : b.ask[l]
    ext = extvol(q)
    (ext <= 0.0 || v <= 0.0) && return min(v, ext)
    if mode == :prop
        k = max(1.0 - v / ext, 0.0)
        for o in q
            o.own || (o.vol *= k)
        end
    else
        rem = v
        for o in (mode == :back ? Iterators.reverse(q) : q)
            o.own && continue
            x = min(o.vol, rem)
            o.vol -= x
            rem -= x
            rem <= 0.0 && break
        end
    end
    return min(v, ext)
end

# Собственный ЛО: встаёт в конец очереди. Пересекающая заявка отклоняется (post-only).
function own_lo!(b::Book, side::Symbol, l::Int, v::Float64, vint::Int)
    v <= 0 && return 0.0
    if side == :bid
        l < best_ext_ask(b) || return 0.0
        push!(b.bid[l], Ord(true, vint, v))
    else
        l > best_ext_bid(b) || return 0.0
        push!(b.ask[l], Ord(true, vint, v))
    end
    return v
end

function own_cancel!(b::Book, side::Symbol, l::Int, vint::Int, amount::Float64)
    q = side == :bid ? b.bid[l] : b.ask[l]
    for o in q
        if o.own && o.vint == vint
            x = min(o.vol, amount)
            o.vol -= x
            amount -= x
        end
    end
    return
end

# Собственный РО: торгует только с внешними заявками (раздел 3.2 диплома).
# Возвращает вектор объёмов по ценам и неисполненный остаток.
function own_mo!(b::Book, side::Symbol, R::Float64)
    F = zeros(length(b.C))
    rem = R
    levels = side == :buy ? (1:length(b.C)) : (length(b.C):-1:1)
    book = side == :buy ? b.ask : b.bid
    for l in levels
        for o in book[l]
            o.own && continue
            x = min(o.vol, rem)
            o.vol -= x
            rem -= x
            F[l] += x
        end
    end
    return F, rem
end

# События внешнего потока за период
struct Event
    kind::Symbol     # :mo_buy :mo_sell :lo_bid :lo_ask :cx_bid :cx_ask :cxv_bid :cxv_ask
    l::Int           # уровень цены; для :mo_* предельный уровень, 0 — без предела
    x::Float64       # объём; для :cx_* оставшаяся доля; для :cxv_* снятый абсолютный объём
end

mutable struct Wallet
    A::Float64
    S::Float64
    vol::Float64     # суммарный объём сделок, лоты (нужен, чтобы показать комиссию отдельно)
end
Wallet(A, S) = Wallet(A, S, 0.0)

# Начислить исполнения собственных заявок: side — сторона собственных заявок
function book_fills!(b::Book, w::Wallet, fills, c::Float64, side::Symbol)
    for (l, _, v) in fills
        w.vol += v
        if side == :ask      # продали
            w.A += (b.C[l] - c) * v
            w.S -= v
        else                 # купили
            w.A -= (b.C[l] + c) * v
            w.S += v
        end
    end
    return
end

# Применить одно событие. Возвращает (сторона собственных заявок, комнаты) или nothing, если прохода не было.
# cx — режим отмены по объёму; cross_own=true включает исполнение о собственные заявки внешним ЛО, цена которого до них дошла.
function apply_event!(b::Book, w::Wallet, ev::Event, c::Float64; cx::Symbol = :prop, cross_own::Bool = false)
    k = ev.kind
    if k == :mo_buy
        fills, rooms, rem = ext_mo!(b, :buy, ev.x, ev.l)
        book_fills!(b, w, fills, c, :ask)
        ev.l > 0 && rem > 1e-9 && ext_lo!(b, :bid, ev.l, rem)      # остаток встаёт в стакан по предельной цене
        return (:ask, rooms)
    elseif k == :mo_sell
        fills, rooms, rem = ext_mo!(b, :sell, ev.x, ev.l)
        book_fills!(b, w, fills, c, :bid)
        ev.l > 0 && rem > 1e-9 && ext_lo!(b, :ask, ev.l, rem)
        return (:bid, rooms)
    elseif k == :lo_bid
        if cross_own && any(o -> o.own, Iterators.flatten(view(b.ask, 1:ev.l)))
            fills, rooms, _ = ext_lo_cross!(b, :bid, ev.l, ev.x)
            book_fills!(b, w, fills, c, :ask)
            return (:ask, rooms)
        end
        ext_lo!(b, :bid, ev.l, ev.x)
    elseif k == :lo_ask
        if cross_own && any(o -> o.own, Iterators.flatten(view(b.bid, ev.l:length(b.C))))
            fills, rooms, _ = ext_lo_cross!(b, :ask, ev.l, ev.x)
            book_fills!(b, w, fills, c, :bid)
            return (:bid, rooms)
        end
        ext_lo!(b, :ask, ev.l, ev.x)
    elseif k == :cx_bid
        ext_cancel!(b, :bid, ev.l, ev.x)
    elseif k == :cx_ask
        ext_cancel!(b, :ask, ev.l, ev.x)
    elseif k == :cxv_bid
        ext_cancel_abs!(b, :bid, ev.l, ev.x; mode = cx)
    elseif k == :cxv_ask
        ext_cancel_abs!(b, :ask, ev.l, ev.x; mode = cx)
    end
    return nothing
end

# Применить события к стакану, начислить исполнения собственных заявок. Возвращает комнаты по каждому РО.
function apply_events!(b::Book, w::Wallet, evs::Vector{Event}, c::Float64; cx::Symbol = :prop, cross_own::Bool = false)
    allrooms = Tuple{Int,Symbol,Dict{Tuple{Int,Int},Float64}}[]
    for (e, ev) in enumerate(evs)
        r = apply_event!(b, w, ev, c; cx, cross_own)
        r === nothing || push!(allrooms, (e, r[1], r[2]))
    end
    return allrooms
end

# Закрытие позиции в конце горизонта (T-период диплома); глубже стакана — штрафная надбавка G, комиссия в неё включена.
function close_position!(b::Book, w::Wallet, c::Float64, G::Float64)
    for q in b.bid, o in q
        o.own && (o.vol = 0.0)
    end
    for q in b.ask, o in q
        o.own && (o.vol = 0.0)
    end
    w.vol += abs(w.S)
    if w.S > 1e-9
        F, rem = own_mo!(b, :sell, w.S)
        w.A += sum((b.C[l] - c) * F[l] for l in eachindex(F)) + (b.C[1] - G) * rem
        w.S = 0.0
    elseif w.S < -1e-9
        F, rem = own_mo!(b, :buy, -w.S)
        w.A -= sum((b.C[l] + c) * F[l] for l in eachindex(F)) + (b.C[end] + G) * rem
        w.S = 0.0
    end
    return
end
