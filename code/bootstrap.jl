# Дерево сценариев из окон реального потока (калибровочная часть) вместо синтетического sample_events.
#
# Узел получает окно: его события и его стартовый стакан из снимка, сдвинутые так, чтобы цена окна продолжала цену родителя.
# Внутри узла поток и очередь согласованы, как в истории: РО и отмены действуют на тот стакан, на котором они были на самом деле.
# Попытка применять чужие окна к текущему стакану этого не давала: спред за 15 с вырастал с 1,5 до 5 шагов.
# На границе окон объём цен заменяется снимком следующего окна. Сохраняется цена, место собственных заявок (маркеров)
# и то, что впереди них: объём впереди ограничен объёмом цены в новом снимке.
using Random

const KIND_NAME = (:mo_buy, :mo_sell, :lo_bid, :lo_ask, :cxv_bid, :cxv_ask)

# Лучшие цены и объёмы у них по внешним заявкам
function top_state(b::Book)
    L = length(b.C)
    bb = best_ext_bid(b)
    ba = best_ext_ask(b)
    b1 = bb > 0 ? extvol(b.bid[bb]) : 0.0
    a1 = ba <= L ? extvol(b.ask[ba]) : 0.0
    return bb, ba, b1, a1
end

# Очередь новой цены: маркеры прежней очереди со своим объёмом впереди, остальное за ними
function rebuilt_queue(old::Vector{Ord}, V::Float64)
    q = Ord[]
    placed = 0.0
    ahead = 0.0
    for o in old
        if o.own
            x = min(ahead, V) - placed
            x > 1e-12 && push!(q, Ord(false, 0, x))
            placed += max(x, 0.0)
            push!(q, Ord(true, o.vint, 0.0))
        else
            ahead += o.vol
        end
    end
    V - placed > 1e-12 && push!(q, Ord(false, 0, V - placed))
    return q
end

# Стартовый стакан узла: снимок окна win, привязанный к цене родителя
function window_start_book(parent::Book, pool::FlowPool, win::Int)
    L = length(parent.C)
    bb, ba, _, _ = top_state(parent)
    sp = ba - bb
    sw = Int(pool.spread[win])
    # При равном спреде лучшие цены совпадают с родительскими, при разном середина переходит без скачка
    anchor = bb + (sp - sw) ÷ 2
    anchor_ask = anchor + sw
    fill = pool.deep_fill
    bid = Vector{Vector{Ord}}(undef, L)
    ask = Vector{Vector{Ord}}(undef, L)
    for l in 1:L
        Vb = l > anchor ? 0.0 : (anchor - l <= 4 ? Float64(pool.bid0[anchor-l+1, win]) : fill)
        Va = l < anchor_ask ? 0.0 : (l - anchor_ask <= 4 ? Float64(pool.ask0[l-anchor_ask+1, win]) : fill)
        bid[l] = rebuilt_queue(parent.bid[l], Vb)
        ask[l] = rebuilt_queue(parent.ask[l], Va)
    end
    return Book(parent.C, bid, ask), anchor
end

# Событие окна с абсолютным уровнем сетки дерева
function window_events(pool::FlowPool, win::Int, anchor::Int, L::Int)
    out = Event[]
    sizehint!(out, length(pool.ranges[win]))
    for e in @view pool.ev[pool.ranges[win]]
        if e.kind <= 2
            push!(out, Event(KIND_NAME[e.kind], clamp(anchor + e.rel, 1, L), Float64(e.x)))
        else
            l = anchor + e.rel
            1 <= l <= L && push!(out, Event(KIND_NAME[e.kind], l, Float64(e.x)))
        end
    end
    return out
end

# Стартовый стакан дерева из стакана симулятора: собственные заявки заменяются нулевыми маркерами партии 1 на настоящем месте
# в очереди. Несколько заявок на цене сливаются в маркер самой дальней (для плана это осторожно; симулятор считает каждую точно).
function tree_root_book(sim::Book, lmin::Int, lmax::Int)
    C = sim.C[lmin:lmax]
    L = length(C)
    bid = [Ord[] for _ in 1:L]
    ask = [Ord[] for _ in 1:L]
    v0 = zeros(2, L)
    for k in 1:L
        l = lmin + k - 1
        for (s, src, dst) in ((1, sim.bid[l], bid[k]), (2, sim.ask[l], ask[k]))
            lastown = 0
            for (n, o) in enumerate(src)
                o.own && o.vol > 1e-9 && (lastown = n)
            end
            ahead = 0.0
            for (n, o) in enumerate(src)
                if o.own
                    v0[s, k] += o.vol
                else
                    ahead += o.vol
                end
                if n == lastown
                    ahead > 0 && push!(dst, Ord(false, 0, ahead))
                    ahead = 0.0
                    push!(dst, Ord(true, 1, 0.0))
                end
            end
            ahead > 0 && push!(dst, Ord(false, 0, ahead))
        end
    end
    return Book(C, bid, ask), v0
end

# Обход дерева: nodes как в scenarios.jl, data[id] — NodeData узла (комнаты, разрешённые цены, объёмы в конце узла).
function build_boot_tree(root::Book, pool::FlowPool, depth::Int, branching::Int; seed, conditional = true, cx = :prop, cross_own = true)
    rng = MersenneTwister(seed)
    L = length(root.C)
    nodes = [TreeNode(1, 0, 0, 1.0, Event[], Int[])]
    data = Dict{Int,NodeData}()
    Rooms = Tuple{Symbol,Dict{Tuple{Int,Int},Float64}}

    # Как в node_data: заявка, решённая в родителе, ставится в конце узла и получает номер d+1
    function finish_node!(b, nid, d, cum_prev, cum)
        allowed = Dict{Tuple{Symbol,Int},Bool}()
        bb, ba, _, _ = top_state(b)
        vint = d + 1
        for l in 1:L
            okb = l < ba
            oka = l > bb
            allowed[(:bid, l)] = okb
            allowed[(:ask, l)] = oka
            if d > 0   # в корне партия 1 — только уже стоящие заявки, их маркеры на месте
                okb && push!(b.bid[l], Ord(true, vint, 0.0))
                oka && push!(b.ask[l], Ord(true, vint, 0.0))
            end
        end
        data[nid] = NodeData(Rooms[], allowed, [extvol(b.bid[l]) for l in 1:L], [extvol(b.ask[l]) for l in 1:L], cum_prev, cum)
    end

    b0 = copybook(root)
    empty_cum = Dict{Tuple{Int,Int,Int},Float64}()
    finish_node!(b0, 1, 0, empty_cum, empty_cum)
    frontier = [(1, b0, empty_cum)]
    w = Wallet(0.0, 0.0)
    for dpt in 1:depth
        next = Tuple{Int,Book,Dict{Tuple{Int,Int,Int},Float64}}[]
        for (pid, pbook, pcum) in frontier
            bb, ba, b1, a1 = top_state(pbook)
            for _ in 1:branching
                id = length(nodes) + 1
                win = draw_window(rng, pool, ba - bb, b1, a1; conditional)
                b, anchor = window_start_book(pbook, pool, win)
                evs = window_events(pool, win, anchor, L)
                cum = copy(pcum)
                for ev in evs
                    r = apply_event!(b, w, ev, 0.0; cx, cross_own)
                    r === nothing && continue
                    side, rooms = r
                    for ((l, j), x) in rooms
                        x > 0 || continue
                        key = (side == :bid ? 1 : 2, l, j)
                        cum[key] = get(cum, key, 0.0) + x
                    end
                end
                push!(nodes, TreeNode(id, pid, dpt, 1 / branching, evs, Int[]))
                push!(nodes[pid].children, id)
                finish_node!(b, id, dpt, pcum, cum)
                push!(next, (id, b, cum))
            end
        end
        frontier = next
    end
    return nodes, data
end
