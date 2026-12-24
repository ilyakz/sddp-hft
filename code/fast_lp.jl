# Прямая сборка LP стратегии на дереве сценариев, без SDDP.PolicyGraph и детерминированного эквивалента.
#
# Постановка та же, что в model_real.jl (принудительное исполнение F = ρ·v, решение вступает в силу в конце следующего
# периода). Оптимальное значение совпадает с эквивалентом SDDP.jl, проверка — test_fast_lp.jl. LP меньше, потому что
# в неё не попадают переменные, значение которых известно заранее:
#
#  1. Состояния заменены выражениями. Для узла n с родителем p:
#         v_n[j] = (1 - ρ_n)·y_p[j],  j ≤ t   (y — остаток заявки после отмены, y = v - pC)
#         v_n[t+1] = pL_p, если подача на эту цену в узле n разрешена, иначе 0
#     то есть v_n — одно слагаемое a·x, а позиция в листе — сумма исполнений ρ·v по пути от корня.
#  2. Нет партий, которых ещё нет на глубине t, исполнений с ρ = 0 и подач на запрещённые цены.
#  3. Нет подач и сохранённых остатков, которые ни в одном потомке уже не могут исполниться: они только стоят ε за лот,
#     поэтому при ε > 0 в любом оптимуме равны нулю (остаток 0 означает полную отмену: pC = v).
#  4. Нет рыночных ордеров последнего решения (глубина H-1). Они исполнились бы в листе по тем же ценам и из того же
#     объёма, что и закрытие позиции, поэтому закрытие их заменяет: значение LP то же.
#  5. Столбцы исполнения по ценам обрезаны там, где суммарный объём уже покрывает наибольшую возможную позицию (или Rmax):
#     более дорогие уровни понадобиться не могут.
#
# Пункты 1, 2 и 5 не меняют решения, 3 и 4 выбирают одно из оптимальных. Деревья — с листьями на одной глубине H, как их
# строят build_boot_tree и build_tree.
isdefined(@__MODULE__, :sddp_action) || include("sddp_strategy.jl")

# ---- Разреженная LP: min cost'x + offset, lb ≤ x ≤ ub, rlo ≤ Ax ≤ rhi. Строки хранятся подряд, как их принимает HiGHS ----

struct Term        # слагаемое a·x[col]; col = 0 — просто число a
    a::Float64
    col::Int
end
const ZERO = Term(0.0, 0)
Base.:*(k::Real, t::Term) = Term(k * t.a, t.col)
iszeroterm(t::Term) = t.a == 0.0

struct SparseLP
    cost::Vector{Float64}
    lb::Vector{Float64}
    ub::Vector{Float64}
    rlo::Vector{Float64}
    rhi::Vector{Float64}
    start::Vector{Cint}      # начало строки в idx и val, счёт с нуля
    idx::Vector{Cint}        # номер столбца, счёт с нуля
    val::Vector{Float64}
    offset::Base.RefValue{Float64}
end
SparseLP() = SparseLP(Float64[], Float64[], Float64[], Float64[], Float64[], Cint[], Cint[], Float64[], Ref(0.0))
ncols(lp::SparseLP) = length(lp.cost)
nrows(lp::SparseLP) = length(lp.rlo)

function addcol!(lp::SparseLP, cost, ub)       # все переменные неотрицательны
    push!(lp.cost, cost); push!(lp.lb, 0.0); push!(lp.ub, ub)
    return length(lp.cost)
end

# Прибавить k·t к целевой функции
function addcost!(lp::SparseLP, k, t::Term)
    t.col == 0 ? (lp.offset[] += k * t.a) : (lp.cost[t.col] += k * t.a)
    return
end

upper(lp::SparseLP, t::Term) = t.col == 0 ? t.a : t.a * lp.ub[t.col]

# Строка lo ≤ Σ terms ≤ hi; числа переносятся в границы. Столбец в строке встречается не больше одного раза.
function addrow!(lp::SparseLP, terms, lo, hi)
    push!(lp.start, length(lp.idx))
    shift = 0.0
    for t in terms
        if t.col == 0
            shift += t.a
        elseif t.a != 0.0
            push!(lp.idx, t.col - 1)
            push!(lp.val, t.a)
        end
    end
    push!(lp.rlo, lo - shift)
    push!(lp.rhi, hi - shift)
    return
end

# Решение HiGHS через C API. Возвращает (x, цель).
function solve_lp(lp::SparseLP)
    n, m = ncols(lp), nrows(lp)
    n == 0 && return Float64[], lp.offset[]
    h = Highs_create()
    try
        Highs_setBoolOptionValue(h, "output_flag", 0)
        Highs_setStringOptionValue(h, "parallel", "off")
        st = Highs_passLp(h, n, m, length(lp.idx), kHighsMatrixFormatRowwise, kHighsObjSenseMinimize, lp.offset[],
            lp.cost, lp.lb, lp.ub, lp.rlo, lp.rhi, lp.start, lp.idx, lp.val)
        st == kHighsStatusError && error("HiGHS не принял LP")
        Highs_run(h)
        status = Highs_getModelStatus(h)
        status == kHighsModelStatusOptimal || error("LP не решена, статус HiGHS $status")
        x = zeros(n)
        Highs_getSolution(h, x, zeros(n), zeros(m), zeros(m))
        obj = Ref(0.0)
        Highs_getDoubleInfoValue(h, "objective_function_value", obj)
        return x, obj[]
    finally
        Highs_destroy(h)
    end
end

# ---- Какие заявки вообще могут исполниться ----

# rho[n][q,j,i] — доля исполнения слоя i партии j на цене q в узле n (j ≤ глубины узла: партия j подана в узле глубины j-1).
# live[n][q,j,i] — может ли лот, стоящий в очереди в конце узла n, исполниться в потомках.
# hold[n][q,j,i] — есть ли смысл оставлять его после решения узла n; newq[n][q,i] — есть ли смысл подавать новую заявку.
function fill_structure(nodes, data, Q, I, Δ, persist)
    N, nQ = length(nodes), length(Q)
    rho = Vector{Array{Float64,3}}(undef, N)
    live = Vector{Array{Bool,3}}(undef, N)
    hold = Vector{Array{Bool,3}}(undef, N)
    newq = Vector{Matrix{Bool}}(undef, N)
    for n in nodes
        rho[n.id] = [layer_rho(data[n.id], Q[q][1], Q[q][2], j, i, Δ) for q in 1:nQ, j in 1:n.depth, i in 1:I]
    end
    for id in N:-1:1                    # дети имеют большие номера, чем родитель
        n = nodes[id]
        J = n.depth + 1
        live[id] = falses(nQ, J, I)
        hold[id] = falses(nQ, J, I)
        newq[id] = falses(nQ, I)
        for ch in n.children, i in 1:I, q in 1:nQ
            for j in 1:J
                ρ = rho[ch][q, j, i]
                later = persist && ρ < 1 && live[ch][q, j, i]
                hold[id][q, j, i] |= later
                live[id][q, j, i] |= later || ρ > 0
            end
            newq[id][q, i] |= can_post(data[ch], Q[q]) && live[ch][q, J+1, i]
        end
    end
    return rho, hold, newq
end

can_post(d::NodeData, (s, l)) = d.allowed[(s == 1 ? :bid : :ask, l)]

# ---- Исполнение по стакану ----

# Столбцы покупки (side = 1, по внешним аскам E снизу вверх) или продажи (side = 2, по бидам сверху вниз).
# need — больше этого объёма купить или продать не потребуется. Возвращает слагаемые и покрытый ими объём.
function take_levels!(lp::SparseLP, side, price, E, need, weight, fee)
    terms = Term[]
    covered = 0.0
    need <= 0 && return terms, covered
    for l in (side == 1 ? eachindex(E) : reverse(eachindex(E)))
        covered >= need && break
        E[l] > 0 || continue
        unit = side == 1 ? price[l] + fee : -price[l] + fee
        push!(terms, Term(1.0, addcol!(lp, weight * unit, E[l])))
        covered += E[l]
    end
    return terms, covered
end

# Закрытие позиции в листе: позиция + куплено - продано = 0. Сверх объёма стакана — цена края сетки с надбавкой G.
# lo и hi — границы возможной позиции: по ним отбрасываются лишние уровни.
function close_leaf!(lp::SparseLP, position, lo, hi, d::NodeData, price, G, weight, fee)
    margin = 1e-6                                       # запас на округление в границах позиции
    buy = lo < 0 ? margin - lo : 0.0
    sell = hi > 0 ? margin + hi : 0.0
    la = findfirst(>(0), d.E_ask)
    lb = findlast(>(0), d.E_bid)
    # Обрезка верна, если уровни идут от выгодных к невыгодным и покупка с немедленной продажей не приносит прибыли.
    # При отрицательной или очень большой комиссии это может нарушаться, тогда остаются все уровни.
    # Если сторона стакана пуста, лучшая цена на ней — цена сверх глубины, без комиссии: при fee < -G выгодна и такая пара.
    cheapest = la === nothing ? price[end] + G : price[la] + fee
    dearest = lb === nothing ? price[1] - G : price[lb] - fee
    ordered = fee <= G && cheapest >= dearest
    ordered || (buy = sell = Inf)
    buy == 0 && sell == 0 && return
    row = copy(position)
    terms, covered = take_levels!(lp, 1, price, d.E_ask, buy, weight, fee)
    append!(row, terms)
    covered < buy && push!(row, Term(1.0, addcol!(lp, weight * (price[end] + G), Inf)))
    terms, covered = take_levels!(lp, 2, price, d.E_bid, sell, weight, fee)
    append!(row, (-1.0 * t for t in terms))
    covered < sell && push!(row, Term(-1.0, addcol!(lp, -weight * (price[1] - G), Inf)))
    addrow!(lp, row, 0.0, 0.0)
    return
end

# ---- Сборка LP ----

# Номера столбцов решения корня (0 — столбца нет, значение равно нулю)
struct RootColumns
    post::Matrix{Int}       # новые заявки [q, слой]
    keep::Matrix{Int}       # остаток стоящих заявок после отмены [q, слой]
    v0::Matrix{Float64}     # стоящие заявки [q, слой]
    mo::Vector{Int}         # рыночные покупка и продажа
end

# Аргументы те же, что у build_real_model. c_close — комиссия закрытия позиции и собственных рыночных ордеров;
# комиссия пассивных исполнений — inst.c, она может быть отрицательной (бирже выгодна пассивная заявка).
function build_fast_lp(inst::Instance, nodes, data, Q, v0; S0 = 0.0, allow_mo = false, Rmax = inst.Vmax, persist = true, Δ = inst.Vmax,
    eps = POST_EPS, c_close = inst.c)
    H = maximum(n.depth for n in nodes)
    all(n -> isempty(n.children) == (n.depth == H), nodes) || error("листья дерева должны быть на одной глубине")
    eps >= 0 || error("плата за заявку eps должна быть неотрицательной")
    nQ, N = length(Q), length(nodes)
    I = ceil(Int, inst.Vmax / Δ)
    price = inst.C .- sum(inst.C) / length(inst.C)      # цены от середины сетки, как в build_real_model
    rho, hold, newq = fill_structure(nodes, data, Q, I, Δ, persist)

    lp = SparseLP()
    prob = ones(N)                                      # безусловная вероятность узла
    v = Vector{Array{Term,3}}(undef, N)                 # стоящие заявки в конце узла [q, партия, слой]
    keep = Vector{Array{Int,3}}(undef, N)               # решение узла: остаток y после отмены
    post = Vector{Matrix{Int}}(undef, N)                # решение узла: новые заявки pL
    mo = [[0, 0] for _ in 1:N]                          # решение узла: рыночные ордера pR
    position = Vector{Vector{Term}}(undef, N)           # позиция в конце узла
    lo = fill(Float64(S0), N)                           # и её границы
    hi = fill(Float64(S0), N)

    for n in nodes
        id, t, p = n.id, n.depth, n.parent
        d = data[id]

        # События периода
        if id == 1
            position[id] = [Term(S0, 0)]
            v[id] = [Term(clamp(v0[Q[q]...] - (i - 1) * Δ, 0.0, Δ), 0) for q in 1:nQ, _ in 1:1, i in 1:I]
        else
            prob[id] = prob[p] * n.prob
            position[id] = copy(position[p])
            lo[id], hi[id] = lo[p], hi[p]
            for i in 1:I, j in 1:t, q in 1:nQ           # принудительное исполнение собственных заявок
                f = rho[id][q, j, i] * v[p][q, j, i]
                iszeroterm(f) && continue
                s, l = Q[q]
                if s == 1       # купили
                    addcost!(lp, prob[id] * (price[l] + inst.c), f)
                    push!(position[id], f)
                    hi[id] += upper(lp, f)
                else            # продали
                    addcost!(lp, -prob[id] * (price[l] - inst.c), f)
                    push!(position[id], -1.0 * f)
                    lo[id] -= upper(lp, f)
                end
            end
            for s in 1:2                                # рыночные ордера, решённые в родителе
                r = mo[p][s]
                r == 0 && continue
                fills, _ = take_levels!(lp, s, price, s == 1 ? d.E_ask : d.E_bid, Rmax, prob[id], c_close)
                rest = addcol!(lp, prob[id] * MU_UNFILLED, Rmax)
                addrow!(lp, [fills; Term(1.0, rest); Term(-1.0, r)], 0.0, 0.0)
                sgn = s == 1 ? 1.0 : -1.0
                push!(position[id], Term(sgn, r), Term(-sgn, rest))
                s == 1 ? (hi[id] += Rmax) : (lo[id] -= Rmax)
            end
            if t == H
                close_leaf!(lp, position[id], lo[id], hi[id], d, price, inst.G, prob[id], c_close)
                continue
            end
            column(c, a) = c == 0 ? ZERO : Term(a, c)
            v[id] = fill(ZERO, nQ, t + 1, I)
            for i in 1:I, q in 1:nQ
                for j in 1:t
                    v[id][q, j, i] = column(keep[p][q, j, i], 1 - rho[id][q, j, i])
                end
                can_post(d, Q[q]) && (v[id][q, t+1, i] = column(post[p][q, i], 1.0))
            end
        end

        # Решение узла
        keep[id] = zeros(Int, nQ, t + 1, I)
        post[id] = zeros(Int, nQ, I)
        for q in 1:nQ
            total = Term[]
            for i in 1:I, j in 1:(t+1)
                x = v[id][q, j, i]
                (hold[id][q, j, i] && !iszeroterm(x)) || continue
                y = addcol!(lp, prob[id] * eps, upper(lp, x))
                x.col > 0 && addrow!(lp, (Term(1.0, y), -1.0 * x), -Inf, 0.0)      # y ≤ v
                keep[id][q, j, i] = y
                push!(total, Term(1.0, y))
            end
            for i in 1:I
                newq[id][q, i] || continue
                post[id][q, i] = addcol!(lp, prob[id] * eps, Δ)
                push!(total, Term(1.0, post[id][q, i]))
            end
            # Предел объёма на цене; строка не нужна, если его нельзя превысить
            persist && sum(upper(lp, x) for x in total; init = 0.0) > inst.Vmax && addrow!(lp, total, -Inf, inst.Vmax)
        end
        if allow_mo && t <= H - 2
            mo[id] = [addcol!(lp, 0.0, Rmax), addcol!(lp, 0.0, Rmax)]
        end
    end
    return lp, RootColumns(post[1], keep[1][:, 1, :], [x.a for x in v[1][:, 1, :]], mo[1])
end

# Решение корня в виде root_action_de: объёмы новых заявок и отмен по ценам Q, рыночные покупка и продажа.
# При persist = false модель отменами не управляет (стратегия снимает всё сама), pC = 0.
function root_decision(x, r::RootColumns, persist)
    val(c) = c == 0 ? 0.0 : max(x[c], 0.0)
    pL = vec(sum(val.(r.post); dims = 2))
    pC = persist ? vec(sum(max.(r.v0 .- val.(r.keep), 0.0); dims = 2)) : zeros(size(r.post, 1))
    return pL, pC, val.(r.mo)
end

# promise — ожидаемая прибыль плана от текущего момента, как в sddp_action (минус цель LP)
function fast_root_action(inst::Instance, nodes, data, Q, v0; S0 = 0.0, allow_mo = false, Rmax = inst.Vmax, persist = true, Δ = inst.Vmax,
    eps = POST_EPS, c_close = inst.c)
    lp, root = build_fast_lp(inst, nodes, data, Q, v0; S0, allow_mo, Rmax, persist, Δ, eps, c_close)
    x, obj = solve_lp(lp)
    pL, pC, pR = root_decision(x, root, persist)
    return pL, pC, pR, -obj
end

# ---- Стратегия: логика sddp_action из sddp_strategy.jl, разделённая на части ----

# Что нужно знать до построения дерева. nothing вместо плана — торговать поздно или стакан пуст.
struct RootPlan
    root::Book                              # корень дерева
    v0::Matrix{Float64}                     # стоящие заявки на сетке дерева
    Q::Vector{Tuple{Int,Int}}               # цены, на которых разрешены заявки
    lmin::Int                               # первый уровень сетки дерева на сетке симулятора
    depth::Int
end

function root_plan(inp::StratInput, cfg::SDDPCfg)
    b = inp.b
    Lsim = length(b.C)
    cancel = Tuple{Int,Int,Float64}[]
    bb = best_ext_bid(b)
    ba = best_ext_ask(b)
    own_levels = [(s, l) for s in 1:2, l in 1:Lsim if ownvol(s == 1 ? b.bid[l] : b.ask[l]) > 1e-9]
    # Решение из корня вступает в силу через период; при rem < 2 новая заявка уже не успеет поработать
    if inp.rem < 2 || bb == 0 || ba == Lsim + 1
        append!(cancel, (s, l, Inf) for (s, l) in own_levels)
        return nothing, cancel
    end
    lmin = max(1, bb - cfg.W)
    lmax = min(Lsim, ba + cfg.W)
    root, v0 = tree_root_book(b, lmin, lmax)
    Ltree = lmax - lmin + 1
    bbk = bb - lmin + 1
    bak = ba - lmin + 1
    Q = [[(1, l) for l in max(1, bbk - cfg.Dq):(bak-1)]; [(2, l) for l in (bbk+1):min(Ltree, bak + cfg.Dq)]]
    # Стоящие заявки вне набора Q снимаются: модель ими не управляет
    for (s, l) in own_levels
        k = l - lmin + 1
        if !(1 <= k <= Ltree) || !((s, k) in Q)
            push!(cancel, (s, l, Inf))
            (1 <= k <= Ltree) && (v0[s, k] = 0.0)
        end
    end
    cfg.persist || append!(cancel, (s, l, Inf) for (s, l) in own_levels)
    return RootPlan(root, v0, Q, lmin, min(inp.rem, cfg.H)), cancel
end

# Округление решения LP до лотов и перевод на сетку симулятора
function plan_action(plan::RootPlan, cancel, cfg::SDDPCfg, pL, pC, pR, promise)
    post = Tuple{Int,Int,Float64}[]
    for (q, (s, k)) in enumerate(plan.Q)
        l = k + plan.lmin - 1
        lots = round(pL[q])
        lots >= 1 && push!(post, (s, l, lots))
        cfg.persist && pC[q] > 1e-6 && push!(cancel, (s, l, pC[q]))
    end
    return Action(post, cancel, (round(pR[1]), round(pR[2])), promise)
end

function fast_action(inp::StratInput, pool::FlowPool, cfg::SDDPCfg; c, G, Vmax, c_close = c)
    plan, cancel = root_plan(inp, cfg)
    plan === nothing && return Action(Tuple{Int,Int,Float64}[], cancel, (0.0, 0.0), 0.0)
    nodes, data = build_boot_tree(plan.root, pool, plan.depth, cfg.B; seed = inp.seed, conditional = cfg.conditional, cx = cfg.cx)
    inst = Instance(plan.root.C, Float64[], Float64[], c, G, Vmax)
    pL, pC, pR, promise = fast_root_action(inst, nodes, data, plan.Q, plan.v0; S0 = inp.w.S, allow_mo = cfg.allow_mo, persist = cfg.persist, c_close)
    return plan_action(plan, cancel, cfg, pL, pC, pR, promise)
end

# Аналог sddp_strategy; поле cfg.solver не используется: LP всегда решается целиком.
fast_strategy(pool, cfg; c, G, Vmax, c_close = c) = inp -> fast_action(inp, pool, cfg; c, G, Vmax, c_close)
