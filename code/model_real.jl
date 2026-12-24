# Модель для реального потока. Математика та же, что в model.jl (принудительное исполнение F = ρ·v, внешняя очередь вне
# состояния, решение исполняется в конце следующего периода). Отличия только в постановке расчёта:
#  * заявки разрешены лишь на наборе котируемых цен Q, а сетка стакана шире: иначе LP слишком велика для реального времени;
#  * партия 1 — уже стоящие заявки на настоящем месте в очереди (маркеры расставляет tree_root_book);
#  * предел Vmax действует на суммарный объём заявок на цене, а не на каждую партию отдельно;
#  * малая плата ε за лот заявки: при равной ценности (заявка не исполнилась ни в одном сценарии) модель её не ставит.
using SDDP, JuMP, HiGHS, Printf
include("engine.jl")
include("scenarios.jl")
include("real_data.jl")
include("bootstrap.jl")

const MU_UNFILLED = 50.0    # цена за единицу собственного РО, которую не смог принять стакан
const POST_EPS = 0.01       # пункты за лот заявки на период

function layer_rho(d::NodeData, s, l, j, i, Δ)
    κ0 = layer_frac(get(d.cum_prev, (s, l, j), 0.0), i, Δ)
    κ1 = layer_frac(get(d.cum_now, (s, l, j), 0.0), i, Δ)
    return κ0 >= 1.0 ? 0.0 : (κ1 - κ0) / (1.0 - κ0)
end

# Q — вектор (сторона, уровень): где разрешены заявки. v0 — стоящие заявки [сторона, уровень сетки дерева].
function build_real_model(inst::Instance, nodes, data, Q, v0; S0 = 0.0, allow_mo = false, Rmax = inst.Vmax, persist = true, Δ = inst.Vmax, eps = POST_EPS)
    L = length(inst.C)
    H = maximum(n.depth for n in nodes)
    J = H
    I = ceil(Int, inst.Vmax / Δ)
    P0 = sum(inst.C) / L
    c = inst.c
    nQ = length(Q)
    width = (inst.C[end] - inst.C[1]) + inst.G + 2c
    lower = -2.0 * (nQ * inst.Vmax * J + 2 * Rmax * H + abs(S0)) * width - 1000.0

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

    model = SDDP.PolicyGraph(graph; sense = :Min, lower_bound = lower, optimizer = HiGHS.Optimizer) do sp, idx
        set_silent(sp)
        set_attribute(sp, "threads", 1)
        @variable(sp, S, SDDP.State, initial_value = S0)
        @variable(sp, v[q = 1:nQ, j = 1:J, i = 1:I] >= 0, SDDP.State,
            initial_value = j == 1 ? clamp(v0[Q[q][1], Q[q][2]] - (i - 1) * Δ, 0.0, Δ) : 0.0)
        @variable(sp, pL[q = 1:nQ, i = 1:I] >= 0, SDDP.State, initial_value = 0.0)
        @variable(sp, pC[q = 1:nQ, j = 1:J, i = 1:I] >= 0, SDDP.State, initial_value = 0.0)
        @variable(sp, pR[s = 1:2] >= 0, SDDP.State, initial_value = 0.0)

        if iseven(idx)
            @constraint(sp, S.out == S.in)
            @constraint(sp, [q = 1:nQ, j = 1:J, i = 1:I], v[q, j, i].out == v[q, j, i].in)
            @constraint(sp, [q = 1:nQ, i = 1:I], pL[q, i].out <= Δ)
            @constraint(sp, [q = 1:nQ, j = 1:J, i = 1:I], pC[q, j, i].out <= v[q, j, i].in)
            @constraint(sp, [s = 1:2], pR[s].out <= (allow_mo ? Rmax : 0.0))
            if persist
                @constraint(sp, [q = 1:nQ], sum(v[q, j, i].in - pC[q, j, i].out for j in 1:J, i in 1:I) + sum(pL[q, i].out for i in 1:I) <= inst.Vmax)
                @stageobjective(sp, eps * (sum(pL[q, i].out for q in 1:nQ, i in 1:I) + sum(v[q, j, i].in - pC[q, j, i].out for q in 1:nQ, j in 1:J, i in 1:I)))
            else
                @stageobjective(sp, eps * sum(pL[q, i].out for q in 1:nQ, i in 1:I))
            end
            return
        end

        nid = (idx + 1) ÷ 2
        t = nodes[nid].depth
        leaf = isempty(nodes[nid].children)
        d = data[nid]
        cash = AffExpr(0.0)
        dS = AffExpr(0.0)
        for q in 1:nQ, j in 1:J, i in 1:I
            s, l = Q[q]
            ρ = layer_rho(d, s, l, j, i, Δ)
            if ρ > 0
                if s == 2      # исполнился собственный аск: мы продали
                    add_to_expression!(cash, ρ * (inst.C[l] - P0 - c), v[q, j, i].in)
                    add_to_expression!(dS, -ρ, v[q, j, i].in)
                else           # исполнился собственный бид: мы купили
                    add_to_expression!(cash, -ρ * (inst.C[l] - P0 + c), v[q, j, i].in)
                    add_to_expression!(dS, ρ, v[q, j, i].in)
                end
            end
            added = (j == t + 1 && d.allowed[(s == 1 ? :bid : :ask, l)]) ? pL[q, i].in : AffExpr(0.0)
            if persist
                @constraint(sp, v[q, j, i].out == (1 - ρ) * (v[q, j, i].in - pC[q, j, i].in) + added)
            else
                @constraint(sp, v[q, j, i].out == added)
            end
        end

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
        @constraint(sp, [q = 1:nQ, i = 1:I], pL[q, i].out == 0)
        @constraint(sp, [q = 1:nQ, j = 1:J, i = 1:I], pC[q, j, i].out == 0)
        @constraint(sp, [s = 1:2], pR[s].out == 0)
        @stageobjective(sp, -cash + MU_UNFILLED * (Ub + Us))
        return
    end
    return model, (; J, I, Δ, Q)
end

# Решение в корне дерева: новые заявки, отмены стоящих (партия 1), рыночные ордера.
function root_action(model, info, S0, v0)
    (; J, I, Δ, Q) = info
    nQ = length(Q)
    st = Dict{Symbol,Float64}(:S => S0, Symbol("pR[1]") => 0.0, Symbol("pR[2]") => 0.0)
    for q in 1:nQ, i in 1:I
        st[Symbol("pL[$q,$i]")] = 0.0
        for j in 1:J
            st[Symbol("v[$q,$j,$i]")] = j == 1 ? clamp(v0[Q[q][1], Q[q][2]] - (i - 1) * Δ, 0.0, Δ) : 0.0
            st[Symbol("pC[$q,$j,$i]")] = 0.0
        end
    end
    out = SDDP.evaluate(SDDP.DecisionRule(model; node = 2); incoming_state = st, controls_to_record = Symbol[]).outgoing_state
    pL = [sum(max(out[Symbol("pL[$q,$i]")], 0.0) for i in 1:I) for q in 1:nQ]
    pC = [sum(max(out[Symbol("pC[$q,1,$i]")], 0.0) for i in 1:I) for q in 1:nQ]
    pR = [max(out[Symbol("pR[1]")], 0.0), max(out[Symbol("pR[2]")], 0.0)]
    return pL, pC, pR
end

# То же решение корня из детерминированного эквивалента: имена переменных в нём имеют вид «имя#номер узла», корень — узел 2.
function root_action_de(de, info)
    (; I, Q) = info
    nQ = length(Q)
    val(name) = max(value(variable_by_name(de, name)), 0.0)
    pL = [sum(val("pL[$q,$i]_out#2") for i in 1:I) for q in 1:nQ]
    pC = [sum(val("pC[$q,1,$i]_out#2") for i in 1:I) for q in 1:nQ]
    pR = [val("pR[1]_out#2"), val("pR[2]_out#2")]
    return pL, pC, pR
end
