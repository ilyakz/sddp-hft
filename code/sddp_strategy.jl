# Стратегия SDDP для бэктеста: на каждом шаге дерево строится заново от текущего стакана из окон калибровочного потока,
# модель обучается, применяется только решение корня (скользящий горизонт).
include("model_real.jl")
include("replay.jl")

Base.@kwdef struct SDDPCfg
    H::Int = 3            # глубина дерева
    B::Int = 3            # ветвление
    W::Int = 12           # сетка дерева: столько шагов цены за лучшие цены
    Dq::Int = 4           # заявки разрешены не глубже этого уровня от лучшей цены (5 видимых уровней)
    persist::Bool = true  # заявки живут, пока их не отменит решение
    allow_mo::Bool = false
    conditional::Bool = true
    cx::Symbol = :prop
    solver::Symbol = :sddp  # :sddp — SDDP.jl; :de — детерминированный эквивалент той же LP на том же дереве
end

function sddp_action(inp::StratInput, pool::FlowPool, cfg::SDDPCfg; c, G, Vmax)
    b = inp.b
    Lsim = length(b.C)
    cancel = Tuple{Int,Int,Float64}[]
    bb = best_ext_bid(b)
    ba = best_ext_ask(b)
    own_levels = [(s, l) for s in 1:2, l in 1:Lsim if ownvol(s == 1 ? b.bid[l] : b.ask[l]) > 1e-9]
    # Решение из корня вступает в силу через период; при rem < 2 новая заявка уже не успеет поработать
    if inp.rem < 2 || bb == 0 || ba == Lsim + 1
        for (s, l) in own_levels
            push!(cancel, (s, l, Inf))
        end
        return Action(Tuple{Int,Int,Float64}[], cancel, (0.0, 0.0), 0.0)
    end
    lmin = max(1, bb - cfg.W)
    lmax = min(Lsim, ba + cfg.W)
    root, v0 = tree_root_book(b, lmin, lmax)
    Ltree = lmax - lmin + 1
    bbk = bb - lmin + 1
    bak = ba - lmin + 1
    Q = Tuple{Int,Int}[]
    for l in max(1, bbk - cfg.Dq):(bak-1)
        push!(Q, (1, l))
    end
    for l in (bbk+1):min(Ltree, bak + cfg.Dq)
        push!(Q, (2, l))
    end
    # Стоящие заявки вне набора Q снимаются: модель ими не управляет
    for (s, l) in own_levels
        k = l - lmin + 1
        if !(1 <= k <= Ltree) || !((s, k) in Q)
            push!(cancel, (s, l, Inf))
            (1 <= k <= Ltree) && (v0[s, k] = 0.0)
        end
    end
    if !cfg.persist
        for (s, l) in own_levels
            push!(cancel, (s, l, Inf))
        end
    end
    depth = min(inp.rem, cfg.H)
    nodes, data = build_boot_tree(root, pool, depth, cfg.B; seed = inp.seed, conditional = cfg.conditional, cx = cfg.cx)
    inst = Instance(root.C, Float64[], Float64[], c, G, Vmax)
    model, info = build_real_model(inst, nodes, data, Q, v0; S0 = inp.w.S, allow_mo = cfg.allow_mo, persist = cfg.persist)
    if cfg.solver == :de
        de = SDDP.deterministic_equivalent(model, HiGHS.Optimizer)
        set_silent(de)
        set_attribute(de, "parallel", "off")    # симплекс последовательный; threads менять нельзя, если планировщик HiGHS уже запущен
        optimize!(de)
        promise = -objective_value(de)
        used = 0
        pL, pC, pR = root_action_de(de, info)
    else
        Random.seed!(inp.seed)
        # Прямой ход по кругу обходит все пути дерева. Случайная выборка могла за 10 итераций не зайти в ветку,
        # и граница застывала на несошедшемся значении. Остановка: за полный круг граница не сдвинулась.
        paths = tree_paths(nodes)
        SDDP.train(model; iteration_limit = 8 * length(paths) + 50, sampling_scheme = SDDP.Historical(paths),
            stopping_rules = [SDDP.BoundStalling(length(paths) + 1; atol = 0.01)], print_level = 0,
            log_file = "/dev/null", add_to_existing_cuts = false, run_numerical_stability_report = false)
        promise = -SDDP.calculate_bound(model)
        used = length(model.most_recent_training_results.log)
        pL, pC, pR = root_action(model, info, inp.w.S, v0)
    end
    post = Tuple{Int,Int,Float64}[]
    for (q, (s, k)) in enumerate(Q)
        lots = round(pL[q])
        lots >= 1 && push!(post, (s, k + lmin - 1, Float64(lots)))
        if cfg.persist && pC[q] > 1e-6
            push!(cancel, (s, k + lmin - 1, pC[q]))
        end
    end
    return Action(post, cancel, (round(pR[1]), round(pR[2])), promise, used)
end

# Все пути дерева от корня до листа как сценарии SDDP (номера узлов графа, шума в узлах нет)
function tree_paths(nodes)
    out = Vector{Tuple{Int,Nothing}}[]
    function rec(id, acc)
        n = nodes[id]
        if isempty(n.children)
            push!(out, acc)
            return
        end
        for ch in n.children
            next = vcat(acc, (2ch - 1, nothing))
            isempty(nodes[ch].children) || (next = vcat(next, (2ch, nothing)))
            rec(ch, next)
        end
    end
    rec(1, Tuple{Int,Nothing}[(2, nothing)])
    return out
end

sddp_strategy(pool, cfg; c, G, Vmax) = inp -> sddp_action(inp, pool, cfg; c, G, Vmax)
