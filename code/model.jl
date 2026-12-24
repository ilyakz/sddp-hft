# Исправленная многопериодная модель на SDDP.jl.
#
# Узлы графа на каждом узле n дерева сценариев:
#   Y_n (нечётный индекс 2n-1): внешние события -> собственные ОМ, ЛО, РО (жёлтые, синий, красный узлы диплома)
#   D_n (чётный индекс 2n)    : решение на следующий период, ещё не знающее его внешних ордеров
# Решения D_n исполняются только в конце следующего периода, как и требует диплом.
#
# Два отличия от диплома:
#  1. Внешняя очередь не входит в состояние: она считается заранее для каждого узла дерева.
#  2. Исполнение собственной заявки принудительное. Партия разбита на слои размера Δ, и для слоя i
#     в узле известна доля исполнения ρ, поэтому F = ρ·v. В постановке F <= min(V, R) модель могла
#     отказаться от исполнения в невыгодном сценарии, а настоящая заявка этого не может.
# Штрафы H и поправка катов при такой постановке не нужны.

using SDDP, JuMP, HiGHS, Printf
include("engine.jl")
include("scenarios.jl")

const MU_UNFILLED = 50.0    # цена за единицу собственного РО, которую не смог принять стакан

function layer_rho(d::NodeData, s, l, j, i, Δ)
    κ0 = layer_frac(get(d.cum_prev, (s, l, j), 0.0), i, Δ)
    κ1 = layer_frac(get(d.cum_now, (s, l, j), 0.0), i, Δ)
    return κ0 >= 1.0 ? 0.0 : (κ1 - κ0) / (1.0 - κ0)
end

function build_model(inst::Instance, nodes; Δ = 100.0, Rmax = 300.0, lower_bound = -1e5, allow_mo = true,
    S0 = 0.0, v0 = zeros(2, length(inst.C)), persist = true)
    L = length(inst.C)
    H = maximum(n.depth for n in nodes)
    J = H                        # партия j подана на глубине j-1; партия 1 — уже стоящие заявки v0
    I = ceil(Int, inst.Vmax / Δ)
    P0 = sum(inst.C) / L         # сдвиг цены улучшает обусловленность и не меняет прибыль при S_T = 0
    c = inst.c
    data = Dict(n.id => node_data(inst, nodes, n.id) for n in nodes)

    graph = SDDP.Graph(0)
    for n in nodes
        n.id > 1 && SDDP.add_node(graph, 2n.id - 1)
        isempty(n.children) || SDDP.add_node(graph, 2n.id)
    end
    SDDP.add_edge(graph, 0 => 2, 1.0)
    for n in nodes
        for ch in n.children
            SDDP.add_edge(graph, 2n.id => 2ch - 1, nodes[ch].prob)
        end
        if n.id > 1 && !isempty(n.children)
            SDDP.add_edge(graph, 2n.id - 1 => 2n.id, 1.0)
        end
    end

    model = SDDP.PolicyGraph(
        graph;
        sense = :Min,
        lower_bound = lower_bound,
        optimizer = HiGHS.Optimizer,
    ) do sp, idx
        @variable(sp, S, SDDP.State, initial_value = S0)
        @variable(sp, v[s = 1:2, l = 1:L, j = 1:J, i = 1:I] >= 0, SDDP.State,
            initial_value = j == 1 ? clamp(v0[s, l] - (i - 1) * Δ, 0.0, Δ) : 0.0)
        @variable(sp, pL[s = 1:2, l = 1:L, i = 1:I] >= 0, SDDP.State, initial_value = 0.0)
        @variable(sp, pC[s = 1:2, l = 1:L, j = 1:J, i = 1:I] >= 0, SDDP.State, initial_value = 0.0)
        @variable(sp, pR[s = 1:2] >= 0, SDDP.State, initial_value = 0.0)

        if iseven(idx)
            @constraint(sp, S.out == S.in)
            @constraint(sp, [s = 1:2, l = 1:L, j = 1:J, i = 1:I], v[s, l, j, i].out == v[s, l, j, i].in)
            @constraint(sp, [s = 1:2, l = 1:L, i = 1:I], pL[s, l, i].out <= Δ)
            @constraint(sp, [s = 1:2, l = 1:L, j = 1:J, i = 1:I], pC[s, l, j, i].out <= v[s, l, j, i].in)
            @constraint(sp, [s = 1:2], pR[s].out <= (allow_mo ? Rmax : 0.0))
            @stageobjective(sp, 0.0)
            return
        end

        nid = (idx + 1) ÷ 2
        t = nodes[nid].depth
        leaf = isempty(nodes[nid].children)
        d = data[nid]
        cash = AffExpr(0.0)
        dS = AffExpr(0.0)

        for s in 1:2, l in 1:L, j in 1:J, i in 1:I
            ρ = layer_rho(d, s, l, j, i, Δ)
            if ρ > 0
                if s == 2      # исполнился собственный аск: мы продали
                    add_to_expression!(cash, ρ * (inst.C[l] - P0 - c), v[s, l, j, i].in)
                    add_to_expression!(dS, -ρ, v[s, l, j, i].in)
                else           # исполнился собственный бид: мы купили
                    add_to_expression!(cash, -ρ * (inst.C[l] - P0 + c), v[s, l, j, i].in)
                    add_to_expression!(dS, ρ, v[s, l, j, i].in)
                end
            end
            added = (j == t + 1 && d.allowed[(s == 1 ? :bid : :ask, l)]) ? pL[s, l, i].in : AffExpr(0.0)
            if persist
                @constraint(sp, v[s, l, j, i].out == (1 - ρ) * (v[s, l, j, i].in - pC[s, l, j, i].in) + added)
            else        # заявки живут один период: остаток снимается перед подачей новых
                @constraint(sp, v[s, l, j, i].out == added)
            end
        end

        # Собственные РО и, в последнем узле, закрытие позиции бьют по внешним объёмам этого узла
        @variable(sp, Fb[1:L] >= 0)
        @variable(sp, Fs[1:L] >= 0)
        @variable(sp, Ub >= 0)
        @variable(sp, Us >= 0)
        @constraint(sp, sum(Fb) + Ub == pR[1].in)
        @constraint(sp, sum(Fs) + Us == pR[2].in)
        for l in 1:L
            add_to_expression!(cash, -(inst.C[l] - P0 + c), Fb[l])
            add_to_expression!(cash, inst.C[l] - P0 - c, Fs[l])
            add_to_expression!(dS, 1.0, Fb[l])
            add_to_expression!(dS, -1.0, Fs[l])
        end

        if leaf
            @variable(sp, Cb[1:L] >= 0)
            @variable(sp, Cs[1:L] >= 0)
            @variable(sp, Ucb >= 0)
            @variable(sp, Ucs >= 0)
            @constraint(sp, [l = 1:L], Fb[l] + Cb[l] <= d.E_ask[l])
            @constraint(sp, [l = 1:L], Fs[l] + Cs[l] <= d.E_bid[l])
            for l in 1:L
                add_to_expression!(cash, -(inst.C[l] - P0 + c), Cb[l])
                add_to_expression!(cash, inst.C[l] - P0 - c, Cs[l])
            end
            add_to_expression!(cash, -(inst.C[end] - P0 + inst.G), Ucb)
            add_to_expression!(cash, inst.C[1] - P0 - inst.G, Ucs)
            @constraint(sp, S.out == 0)
            @constraint(sp, S.in + dS + sum(Cb) + Ucb - sum(Cs) - Ucs == 0)
        else
            @constraint(sp, [l = 1:L], Fb[l] <= d.E_ask[l])
            @constraint(sp, [l = 1:L], Fs[l] <= d.E_bid[l])
            @constraint(sp, S.out == S.in + dS)
        end
        @constraint(sp, [s = 1:2, l = 1:L, i = 1:I], pL[s, l, i].out == 0)
        @constraint(sp, [s = 1:2, l = 1:L, j = 1:J, i = 1:I], pC[s, l, j, i].out == 0)
        @constraint(sp, [s = 1:2], pR[s].out == 0)
        @stageobjective(sp, -cash + MU_UNFILLED * (Ub + Us))
        return
    end
    return model, (J = J, I = I, Δ = Δ, data = data)
end

# Решение: заявки на следующий период
struct Pending
    pL::Matrix{Float64}                  # [сторона, цена]
    pC::Dict{Tuple{Int,Int,Int},Float64} # (сторона, цена, партия) => объём отмены
    pR::Vector{Float64}                  # [покупка, продажа]
end
no_pending(L) = Pending(zeros(2, L), Dict{Tuple{Int,Int,Int},Float64}(), zeros(2))

# Точная оценка политики полным обходом дерева: все исполнения считает симулятор, а не LP.
# decide(nid, book, wallet) возвращает Pending. Результат: (матожидание богатства, [(вероятность, богатство)]).
function exact_eval(decide, inst::Instance, nodes)
    L = length(inst.C)
    leaves = Tuple{Float64,Float64}[]
    function rec(nid, book, w, pend, prob)
        n = nodes[nid]
        b = copybook(book)
        w2 = Wallet(w.A, w.S)
        apply_events!(b, w2, n.events, inst.c)
        for ((s, l, j), amount) in pend.pC
            amount > 1e-9 && own_cancel!(b, s == 1 ? :bid : :ask, l, j, amount)
        end
        leaf = isempty(n.children)
        if !leaf
            for s in 1:2, l in 1:L
                own_lo!(b, s == 1 ? :bid : :ask, l, pend.pL[s, l], n.depth + 1)
            end
        end
        for (s, side) in ((1, :buy), (2, :sell))
            pend.pR[s] > 1e-9 || continue
            F, _ = own_mo!(b, side, pend.pR[s])
            for l in 1:L
                if side == :buy
                    w2.A -= (inst.C[l] + inst.c) * F[l]
                    w2.S += F[l]
                else
                    w2.A += (inst.C[l] - inst.c) * F[l]
                    w2.S -= F[l]
                end
            end
        end
        if leaf
            close_position!(b, w2, inst.c, inst.G)
            push!(leaves, (prob, w2.A))
            return
        end
        next = decide(nid, b, w2)
        for ch in n.children
            rec(ch, b, w2, next, prob * nodes[ch].prob)
        end
        return
    end
    b0 = Book(inst.C, inst.bid0, inst.ask0)
    w0 = Wallet(0.0, 0.0)
    first = decide(1, b0, w0)
    for ch in nodes[1].children
        rec(ch, b0, w0, first, nodes[ch].prob)
    end
    return sum(p * x for (p, x) in leaves), leaves
end

# Политика SDDP: узел D_n получает точное состояние из симулятора.
# Остаток партии раскладывается по слоям, начиная с уже исполненной позиции очереди.
function sddp_decider(model, inst::Instance, info)
    L = length(inst.C)
    (; J, I, Δ, data) = info
    rules = Dict{Int,Any}()
    return function (nid, b, w)
        rule = get!(() -> SDDP.DecisionRule(model; node = 2nid), rules, nid)
        st = Dict{Symbol,Float64}(:S => w.S)
        st[Symbol("pR[1]")] = 0.0
        st[Symbol("pR[2]")] = 0.0
        for s in 1:2, l in 1:L, i in 1:I
            st[Symbol("pL[$s,$l,$i]")] = 0.0
        end
        d = data[nid]
        for s in 1:2, l in 1:L, j in 1:J
            q = s == 1 ? b.bid[l] : b.ask[l]
            r = sum((o.vol for o in q if o.own && o.vint == j); init = 0.0)
            Φ = min(get(d.cum_now, (s, l, j), 0.0), max(I * Δ - r, 0.0))
            for i in 1:I
                lo = (i - 1) * Δ
                hi = i * Δ
                st[Symbol("v[$s,$l,$j,$i]")] = max(0.0, min(hi, Φ + r) - max(lo, Φ))
                st[Symbol("pC[$s,$l,$j,$i]")] = 0.0
            end
        end
        sol = SDDP.evaluate(rule; incoming_state = st, controls_to_record = Symbol[])
        out = sol.outgoing_state
        pL = [sum(max(out[Symbol("pL[$s,$l,$i]")], 0.0) for i in 1:I) for s in 1:2, l in 1:L]
        pC = Dict((s, l, j) => sum(max(out[Symbol("pC[$s,$l,$j,$i]")], 0.0) for i in 1:I) for s in 1:2, l in 1:L, j in 1:J)
        pR = [max(out[Symbol("pR[1]")], 0.0), max(out[Symbol("pR[2]")], 0.0)]
        return Pending(pL, pC, pR)
    end
end

# Простая стратегия для сравнения: q лотов на лучшие цены каждый период, без РО
function fixed_quote_decider(inst::Instance, q::Float64)
    L = length(inst.C)
    return function (nid, b, w)
        p = no_pending(L)
        bb = best_ext_bid(b)
        ba = best_ext_ask(b)
        1 <= bb <= L && (p.pL[1, bb] = q)
        1 <= ba <= L && (p.pL[2, ba] = q)
        return p
    end
end

# Решение в корне дерева при заданных позиции и стоящих заявках
function root_decision(model, inst::Instance, info, S0, v0)
    L = length(inst.C)
    (; J, I, Δ) = info
    st = Dict{Symbol,Float64}(:S => S0, Symbol("pR[1]") => 0.0, Symbol("pR[2]") => 0.0)
    for s in 1:2, l in 1:L, i in 1:I
        st[Symbol("pL[$s,$l,$i]")] = 0.0
        for j in 1:J
            st[Symbol("v[$s,$l,$j,$i]")] = j == 1 ? clamp(v0[s, l] - (i - 1) * Δ, 0.0, Δ) : 0.0
            st[Symbol("pC[$s,$l,$j,$i]")] = 0.0
        end
    end
    out = SDDP.evaluate(SDDP.DecisionRule(model; node = 2); incoming_state = st, controls_to_record = Symbol[]).outgoing_state
    return [sum(max(out[Symbol("pL[$s,$l,$i]")], 0.0) for i in 1:I) for s in 1:2, l in 1:L]
end
