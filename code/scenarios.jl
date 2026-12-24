# Дерево сценариев внешнего потока ордеров и расчёт "комнат" для собственных заявок.
# Каждому узлу дерева соответствует набор внешних событий за период (жёлтые узлы диплома).

using Random

struct Instance
    C::Vector{Float64}       # цены, по возрастанию
    bid0::Vector{Float64}    # стартовые внешние объёмы бидов
    ask0::Vector{Float64}    # стартовые внешние объёмы асков
    c::Float64               # комиссия за единицу
    G::Float64               # надбавка к цене за объём глубже стакана
    Vmax::Float64            # предел объёма собственной заявки
end

struct TreeNode
    id::Int
    parent::Int
    depth::Int
    prob::Float64            # условная вероятность перехода из родителя
    events::Vector{Event}
    children::Vector{Int}
end

# Генератор потока: один период = пара РО со случайными объёмами + новые ЛО + частичные отмены.
function sample_events(rng, inst::Instance, flow)
    L = length(inst.C)
    evs = Event[]
    r_buy = rand(rng, flow.mo_sizes)
    r_sell = rand(rng, flow.mo_sizes)
    order = rand(rng, Bool) ? ((:mo_buy, r_buy), (:mo_sell, r_sell)) : ((:mo_sell, r_sell), (:mo_buy, r_buy))
    for (kind, r) in order
        r > 0 && push!(evs, Event(kind, 0, Float64(r)))
    end
    for l in 1:L
        rand(rng) < flow.p_lo && push!(evs, Event(:lo_bid, l, Float64(rand(rng, flow.lo_sizes))))
        rand(rng) < flow.p_lo && push!(evs, Event(:lo_ask, l, Float64(rand(rng, flow.lo_sizes))))
        rand(rng) < flow.p_cx && push!(evs, Event(:cx_bid, l, flow.keep))
        rand(rng) < flow.p_cx && push!(evs, Event(:cx_ask, l, flow.keep))
    end
    return evs
end

function build_tree(inst::Instance, depth::Int, branching::Int; seed = 1, flow)
    rng = MersenneTwister(seed)
    nodes = [TreeNode(1, 0, 0, 1.0, Event[], Int[])]
    frontier = [1]
    for d in 1:depth
        next = Int[]
        for p in frontier
            for _ in 1:branching
                id = length(nodes) + 1
                push!(nodes, TreeNode(id, p, d, 1 / branching, sample_events(rng, inst, flow), Int[]))
                push!(nodes[p].children, id)
                push!(next, id)
            end
        end
        frontier = next
    end
    return nodes
end

# Доля исполнения слоя i (позиции [(i-1)Δ, iΔ) в собственной партии) при накопленной комнате cum
layer_frac(cum, i, Δ) = clamp((cum - (i - 1) * Δ) / Δ, 0.0, 1.0)

path_to(nodes, id) = id == 1 ? [1] : vcat(path_to(nodes, nodes[id].parent), id)

# Данные узла для LP: считаются по книге БЕЗ собственного объёма (нулевые маркеры в очередях).
struct NodeData
    rooms::Vector{Tuple{Symbol,Dict{Tuple{Int,Int},Float64}}}  # по каждому внешнему РО: сторона и комнаты
    allowed::Dict{Tuple{Symbol,Int},Bool}                      # можно ли поставить ЛО (post-only)
    E_bid::Vector{Float64}                                     # внешние объёмы для собственного РО
    E_ask::Vector{Float64}
    cum_prev::Dict{Tuple{Int,Int,Int},Float64}                 # накопленная комната партии до событий узла
    cum_now::Dict{Tuple{Int,Int,Int},Float64}                  # и после них; ключ (сторона, цена, партия)
end

# Маркеры периода t ставятся после внешних событий периода (синий узел диплома),
# поэтому комнаты вычисляются проходом по пути от корня.
function node_data(inst::Instance, nodes, id::Int)
    L = length(inst.C)
    b = Book(inst.C, inst.bid0, inst.ask0)
    w = Wallet(0.0, 0.0)
    rooms = Tuple{Symbol,Dict{Tuple{Int,Int},Float64}}[]
    allowed = Dict{Tuple{Symbol,Int},Bool}()
    cum = Dict{Tuple{Int,Int,Int},Float64}()
    cum_prev = cum
    for nid in path_to(nodes, id)
        nid == id && (cum_prev = copy(cum))
        rs = apply_events!(b, w, nodes[nid].events, 0.0)
        if nid == id
            rooms = [(side, r) for (_, side, r) in rs]
        end
        for (_, side, r) in rs, ((l, j), x) in r
            key = (side == :bid ? 1 : 2, l, j)
            cum[key] = get(cum, key, 0.0) + x
        end
        # Заявка, решённая в родителе, ставится в конце узла глубины d и получает номер d+1.
        # Партия 1 стоит в очереди уже в момент начала плана.
        vint = nodes[nid].depth + 1
        for l in 1:L, side in (:bid, :ask)
            ok = side == :bid ? l < best_ext_ask(b) : l > best_ext_bid(b)
            if nid == id
                allowed[(side, l)] = ok
            end
            ok && push!(side == :bid ? b.bid[l] : b.ask[l], Ord(true, vint, 0.0))
        end
    end
    E_bid = [extvol(b.bid[l]) for l in 1:L]
    E_ask = [extvol(b.ask[l]) for l in 1:L]
    return NodeData(rooms, allowed, E_bid, E_ask, cum_prev, cum)
end
