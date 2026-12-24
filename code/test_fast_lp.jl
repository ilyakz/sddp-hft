# Проверка fast_lp.jl против эталона build_real_model + SDDP.deterministic_equivalent + HiGHS.
# Данные только калибровочные (load_calib, до 14:00): пул окон 10:00–12:00, состояния из окон 12:00–14:00.
#
#   ./jl.sh test_fast_lp.jl hand          ответы, посчитанные руками (входит и в unit)
#   ./jl.sh test_fast_lp.jl unit          частные случаи: слои Δ, H = 1, комиссии, c_close
#   ./jl.sh test_fast_lp.jl equiv 1 2     эквивалентность на состояниях RTS, часть 1 из 2
#   ./jl.sh test_fast_lp.jl action        те же действия стратегии, что у sddp_strategy
#   ./jl.sh test_fast_lp.jl timing 10 1   время старым и новым способом на 10 состояниях, настройка 1 из TIMING_CFGS
#   ./jl.sh test_fast_lp.jl timing_big    время новым способом при B = 20, 30, 50
using Test, Statistics
include("fast_lp.jl")
using Logging
global_logger(ConsoleLogger(stderr, Logging.Error))

const G_T = 50.0
const V_T = 5.0
const DT_T = 5.0
const WIN_T = 300.0

function quiet_optimize!(m)
    set_silent(m)
    set_attribute(m, "parallel", "off")
    optimize!(m)
    status = JuMP.termination_status(m)         # имя есть и в SDDP
    status == JuMP.MOI.OPTIMAL || error("эталон не решён: $status")
    return objective_value(m)
end

# Эталон. Старая модель знает одну комиссию, поэтому при c_close ≠ inst.c она строится с c_close, а разница комиссий
# пассивных исполнений F = ρ·v добавляется в целевую функцию эквивалента.
function reference(inst, nodes, data, Q, v0; Δ = inst.Vmax, c_close = inst.c, kw...)
    old = Instance(inst.C, inst.bid0, inst.ask0, c_close, inst.G, inst.Vmax)
    model, info = build_real_model(old, nodes, data, Q, v0; Δ, kw...)
    de = SDDP.deterministic_equivalent(model, HiGHS.Optimizer)
    if c_close != inst.c
        extra = AffExpr(0.0)
        prob = ones(length(nodes))
        for n in nodes
            n.id == 1 && continue
            prob[n.id] = prob[n.parent] * n.prob
            for q in eachindex(Q), j in 1:info.J, i in 1:info.I
                ρ = layer_rho(data[n.id], Q[q][1], Q[q][2], j, i, Δ)
                ρ > 0 && add_to_expression!(extra, prob[n.id] * ρ * (inst.c - c_close), variable_by_name(de, "v[$q,$j,$i]_in#$(2n.id - 1)"))
            end
        end
        @objective(de, Min, objective_function(de) + extra)
    end
    return de, info, quiet_optimize!(de)
end

# Подставить решение корня в эталон и решить его заново: цель должна остаться прежней.
# При persist = false отмены в модели ни на что не влияют и не фиксируются.
function objective_with_root(de, info, pL, pC, pR, persist)
    var(name) = variable_by_name(de, name * "_out#2")
    for q in eachindex(info.Q)
        @constraint(de, sum(var("pL[$q,$i]") for i in 1:info.I) == pL[q])
        persist && @constraint(de, sum(var("pC[$q,1,$i]") for i in 1:info.I) == pC[q])
    end
    for s in 1:2
        @constraint(de, var("pR[$s]") == pR[s])
    end
    return quiet_optimize!(de)
end

reldiff(a, b) = abs(a - b) / max(1.0, abs(b))

# Один случай: расхождение цели, расхождение цели после подстановки, наибольшее расхождение решений корня
function compare(inst, nodes, data, Q, v0; persist = true, kw...)
    de, info, zold = reference(inst, nodes, data, Q, v0; persist, kw...)
    old = root_action_de(de, info)
    new = fast_root_action(inst, nodes, data, Q, v0; persist, kw...)
    pL, pC, pR, promise = new
    zfix = objective_with_root(de, info, pL, pC, pR, persist)
    parts = persist ? (1, 2, 3) : (1, 3)
    root = maximum(maximum(abs, old[k] .- new[k]) for k in parts)
    active = any(>(1e-6), pL) || any(>(1e-6), pR)
    # «Снять и подать заново» на той же цене: в модели бывает равноценно тому, чтобы оставить, но на бирже теряет место в очереди
    requeue(r) = persist && any(min.(r[1], r[2]) .> 1e-6)
    return (; zold, znew = -promise, dz = reldiff(-promise, zold), dfix = reldiff(zfix, zold), root, active, requeue_old = requeue(old), requeue_new = requeue(new))
end

# ---- Состояния из калибровочных окон ----

calib_pool() = (d = load_calib(); (d, phantom_mask(d), FlowPool(d, T_OPEN, T_FIT_END, DT_T)))

snapshot(inp::StratInput) = StratInput(copybook(inp.b), Wallet(inp.w.A, inp.w.S, inp.w.vol), inp.rem, inp.seed)

# Прогон окна стратегией strat с записью всех состояний, в которых она принимала решение
function record_states(strat, d, ph, m; c = 0.0)
    seen = StratInput[]
    rec = inp -> (push!(seen, snapshot(inp)); strat(inp))
    run_window(rec, d, ph, T_FIT_END + (m - 1) * WIN_T, round(Int, WIN_T / DT_T), DT_T; c, G = G_T, Vmax = V_T, delay = 0, seed = 1000 + m)
    return seen
end

# Состояния из nwin окон: лесенка на трёх ценах (много заявок и заметная позиция) и сама стратегия на новой LP.
# Из каждого окна берутся per состояний: половина с позицией и заявками, остальные подряд по времени.
function sample_states(d, ph, pool, windows, per)
    out = Tuple{Int,StratInput}[]
    for (k, m) in enumerate(windows)
        strat = isodd(k) ? ladder_strategy(2.0, 3, 0, Inf, true) :
                fast_strategy(pool, SDDPCfg(H = 2, B = 6, persist = true, solver = :de); c = 0.0, G = G_T, Vmax = V_T)
        states = filter(s -> s.rem >= 4, record_states(strat, d, ph, m))
        loaded = filter(s -> abs(s.w.S) > 0.5 && any(l -> ownvol(s.b.bid[l]) + ownvol(s.b.ask[l]) > 0.5, eachindex(s.b.C)), states)
        a = min(per ÷ 2, length(loaded))
        pick(xs, n) = n == 0 ? StratInput[] : xs[round.(Int, range(1, length(xs); length = n))]
        append!(out, ((m, s) for s in [pick(loaded, a); pick(states, per - a)]))
    end
    return out
end

# Дерево и данные LP для состояния, как их строит стратегия
function tree_of(inp, pool, cfg; c)
    plan, _ = root_plan(inp, cfg)
    plan === nothing && return nothing
    nodes, data = build_boot_tree(plan.root, pool, plan.depth, cfg.B; seed = inp.seed, conditional = cfg.conditional, cx = cfg.cx)
    return plan, Instance(plan.root.C, Float64[], Float64[], c, G_T, V_T), nodes, data
end

# ---- Ответы, посчитанные руками ----

# Сетка из трёх цен, узлы задаются прямо: объёмы бидов и асков в листе, заявок и комнат нет
function hand_tests()
    price = [100.0, 105.0, 110.0]
    none = Dict{Tuple{Int,Int,Int},Float64}()
    node(bid, ask) = NodeData(Tuple{Symbol,Dict{Tuple{Int,Int},Float64}}[], Dict((s, l) => true for s in (:bid, :ask) for l in 1:3), bid, ask, none, none)
    nodes = [TreeNode(1, 0, 0, 1.0, Event[], [2]), TreeNode(2, 1, 1, 1.0, Event[], Int[])]
    inst = Instance(price, Float64[], Float64[], -1.0, 50.0, 5.0)
    function objective(bid, ask; kw...)
        data = Dict(1 => node(zeros(3), zeros(3)), 2 => node(bid, ask))
        z = -fast_root_action(inst, nodes, data, [(1, 1)], zeros(2, 3); kw...)[4]
        @test isapprox(z, reference(inst, nodes, data, [(1, 1)], zeros(2, 3); kw...)[3]; atol = 1e-9)
        return z
    end
    @testset "пустая сторона стакана при закрытии" begin
        # Бидов нет, есть 1 аск по 110, комиссия закрытия -61. Купить лот за 110 - 61 = 49 и сдать его сверх глубины за
        # 100 - 50 = 50: прибыль 1. При -60 она нулевая, при -59 пара убыточна.
        @test isapprox(objective(zeros(3), [0.0, 0, 1]; c_close = -61.0), -1.0; atol = 1e-9)
        @test isapprox(objective(zeros(3), [0.0, 0, 1]; c_close = -60.0), 0.0; atol = 1e-9)
        @test isapprox(objective(zeros(3), [0.0, 0, 1]; c_close = -59.0), 0.0; atol = 1e-9)
        # Зеркально: асков нет, 1 бид по 100. Продать за 100 + 61 = 161 и откупить сверх глубины за 110 + 50 = 160
        @test isapprox(objective([1.0, 0, 0], zeros(3); c_close = -61.0), -1.0; atol = 1e-9)
        # Позиция глубже стакана: 2 лота по 105, 1 по 100, 7 сверх глубины по 50; цены считаются от середины 105, комиссия 1
        @test isapprox(objective([1.0, 2, 0], [0.0, 0, 1]; S0 = 10.0, c_close = 1.0), 2 * 1 + 1 * 6 + 7 * 55; atol = 1e-9)
    end
end

# ---- Частные случаи ----

function unit_tests()
    d, ph, pool = calib_pool()
    states = sample_states(d, ph, pool, (5, 18), 6)
    cases = [
        ("слои Δ=1, H=2", (H = 2, B = 4), (c = 0.0,), (Δ = 1.0,)),
        ("слои Δ=2 (Vmax не кратен), H=3", (H = 3, B = 2), (c = 0.0,), (Δ = 2.0, allow_mo = true)),
        ("слои Δ=1, persist=false", (H = 3, B = 2), (c = -1.0,), (Δ = 1.0, persist = false)),
        ("H=1", (H = 1, B = 6), (c = 3.0,), (allow_mo = true,)),
        ("H=4", (H = 4, B = 2), (c = 0.0,), (allow_mo = true,)),
        ("Rmax=20 больше Vmax", (H = 2, B = 4), (c = 0.0,), (allow_mo = true, Rmax = 20.0)),
        ("c_close=c явно", (H = 2, B = 5), (c = 3.0,), (allow_mo = true, c_close = 3.0)),
        ("c=-1, c_close=3", (H = 2, B = 5), (c = -1.0,), (allow_mo = true, c_close = 3.0)),
        ("c=-1, c_close=3, persist=false", (H = 3, B = 3), (c = -1.0,), (allow_mo = true, persist = false, c_close = 3.0)),
        ("c=2, c_close=0", (H = 3, B = 3), (c = 2.0,), (c_close = 0.0,)),
        ("покупка с продажей прибыльна: c_close=-8", (H = 2, B = 4), (c = 0.0,), (allow_mo = true, c_close = -8.0)),
        ("закрытие дороже надбавки: c_close=60 > G", (H = 2, B = 4), (c = 0.0,), (allow_mo = true, c_close = 60.0)),
    ]
    @testset "частные случаи" begin
        for (name, tree, comm, kw) in cases
            worst = [0.0, 0.0]
            nact = 0
            for (_, inp) in states
                plan, inst, nodes, data = tree_of(inp, pool, SDDPCfg(; tree...); comm...)
                r = compare(inst, nodes, data, plan.Q, plan.v0; S0 = inp.w.S, kw...)
                @test r.dz <= 1e-6
                @test r.dfix <= 1e-6
                worst = max.(worst, [r.dz, r.dfix])
                nact += r.active
            end
            @printf("%-46s состояний %d, с заявками %d, расхождение цели %.1e, после подстановки %.1e\n", name, length(states), nact, worst...)
        end
        # Контроль самой проверки: испорченное решение корня обязано ухудшать цель эталона, иначе подстановка ничего не проверяет
        worse = 0
        for (_, inp) in states
            plan, inst, nodes, data = tree_of(inp, pool, SDDPCfg(H = 2, B = 5); c = -1.0)
            de, info, z = reference(inst, nodes, data, plan.Q, plan.v0; S0 = inp.w.S)
            pL, pC, pR, _ = fast_root_action(inst, nodes, data, plan.Q, plan.v0; S0 = inp.w.S)
            zbad = objective_with_root(de, info, [x > 1e-6 ? x / 2 : 0.0 for x in pL], pC, pR, true)
            @test zbad >= z - 1e-6
            worse += zbad > z + 1e-6
        end
        println("контроль: вдвое меньшие заявки корня ухудшают цель эталона в $worse из $(length(states)) состояний")
        @test worse > 0
        # Без c_close и с c_close = c получается одна и та же LP
        plan, inst, nodes, data = tree_of(states[1][2], pool, SDDPCfg(H = 2, B = 5); c = 3.0)
        a, _ = build_fast_lp(inst, nodes, data, plan.Q, plan.v0; S0 = states[1][2].w.S)
        b, _ = build_fast_lp(inst, nodes, data, plan.Q, plan.v0; S0 = states[1][2].w.S, c_close = 3.0)
        @test a.cost == b.cost && a.val == b.val && a.idx == b.idx && a.rhi == b.rhi && a.offset[] == b.offset[]
    end
end

# ---- Эквивалентность на состояниях RTS ----

# 24 настройки: размеры дерева × persist × allow_mo. Комиссия чередуется: при c = 3 заявки часто невыгодны и решение нулевое.
const EQUIV_CFGS = [(; H, B, persist, allow_mo) for (H, B) in ((2, 3), (2, 6), (2, 12), (3, 2), (3, 3), (3, 5)) for persist in (true, false) for allow_mo in (true, false)]
const EQUIV_C = (3.0, 0.0, -1.0)

function equiv(part, nparts)
    d, ph, pool = calib_pool()
    states = sample_states(d, ph, pool, (2, 5, 8, 11, 14, 17, 20, 23), 12)
    rows = []
    @testset "эквивалентность, часть $part из $nparts" begin
        for (k, (m, inp)) in enumerate(states)
            (k - 1) % nparts == part - 1 || continue
            v = EQUIV_CFGS[(k-1)%length(EQUIV_CFGS)+1]
            c = EQUIV_C[(k-1)÷length(EQUIV_CFGS)%3+1]
            plan, inst, nodes, data = tree_of(inp, pool, SDDPCfg(H = v.H, B = v.B, persist = v.persist, allow_mo = v.allow_mo); c)
            r = compare(inst, nodes, data, plan.Q, plan.v0; S0 = inp.w.S, persist = v.persist, allow_mo = v.allow_mo)
            @test r.dz <= 1e-6
            @test r.dfix <= 1e-6
            push!(rows, (; m, v, S0 = inp.w.S, own = sum(plan.v0), r))
            @printf("окно %2d H=%d B=%-2d persist=%-5s mo=%-5s c=%4.1f S0=%5.1f заявок %4.1f | цель %12.6f новая %12.6f | цель %.1e подстановка %.1e корень %.1e\n",
                m, v.H, v.B, v.persist, v.allow_mo, c, inp.w.S, sum(plan.v0), r.zold, r.znew, r.dz, r.dfix, r.root)
        end
    end
    cnt(f) = count(f, rows)
    @printf("ИТОГ состояний %d из %d окон: S0≠0 %d, есть заявки %d, persist=true %d, allow_mo=true %d, H=3 %d, решение корня ненулевое %d\n",
        length(rows), length(unique(x.m for x in rows)), cnt(x -> abs(x.S0) > 0.5), cnt(x -> x.own > 0.5), cnt(x -> x.v.persist), cnt(x -> x.v.allow_mo), cnt(x -> x.v.H == 3), cnt(x -> x.r.active))
    @printf("ИТОГ наибольшее относительное расхождение цели %.2e, после подстановки корня %.2e\n", maximum(x.r.dz for x in rows), maximum(x.r.dfix for x in rows))
    @printf("ИТОГ решения корня отличаются больше чем на 1e-6 лота при равной цели: %d из %d; больше чем на 0.5 лота: %d\n",
        cnt(x -> x.r.root > 1e-6), length(rows), cnt(x -> x.r.root > 0.5))
    @printf("ИТОГ из них при persist=true %d, при persist=false %d; на одной цене и отмена, и новая заявка: старая %d, новая %d состояний\n",
        cnt(x -> x.r.root > 1e-6 && x.v.persist), cnt(x -> x.r.root > 1e-6 && !x.v.persist), cnt(x -> x.r.requeue_old), cnt(x -> x.r.requeue_new))
end

# ---- Действия стратегии целиком: sddp_action против fast_action ----

sorted_pairs(xs) = sort([(s, l, isinf(x) ? Inf : round(x; digits = 5)) for (s, l, x) in xs])

function action_test()
    d, ph, pool = calib_pool()
    states = sample_states(d, ph, pool, (3, 6, 9, 12, 15, 18, 21, 24), 4)
    nsame = 0
    @testset "действия" begin
        for (k, (m, inp)) in enumerate(states)
            cfg = SDDPCfg(H = 2, B = 8, persist = isodd(k), allow_mo = k % 4 < 2, solver = :de)
            a = sddp_action(inp, pool, cfg; c = 0.0, G = G_T, Vmax = V_T)
            b = fast_action(inp, pool, cfg; c = 0.0, G = G_T, Vmax = V_T)
            @test isapprox(a.note, b.note; atol = 1e-6 * max(1, abs(a.note)))
            same = sorted_pairs(a.post) == sorted_pairs(b.post) && sorted_pairs(a.cancel) == sorted_pairs(b.cancel) && a.mo == b.mo
            nsame += same
            same || println("разные действия: окно $m, persist=$(cfg.persist), mo=$(cfg.allow_mo)\n  старое $(a.post) $(a.cancel) $(a.mo)\n  новое  $(b.post) $(b.cancel) $(b.mo)")
        end
        # Конец окна. За два периода решение ещё принимается, дерево у обеих стратегий глубины 2 при H = 3
        cfg = SDDPCfg(H = 3, B = 5, persist = false, solver = :de)
        nlate = 0
        for (_, inp) in states[1:8]
            late = StratInput(inp.b, inp.w, 2, inp.seed)
            plan, _ = root_plan(late, cfg)
            a = sddp_action(late, pool, cfg; c = 0.0, G = G_T, Vmax = V_T)
            b = fast_action(late, pool, cfg; c = 0.0, G = G_T, Vmax = V_T)
            @test plan.depth == 2 && isapprox(a.note, b.note; atol = 1e-6 * max(1, abs(a.note)))
            nlate += !isempty(b.post)
        end
        @test nlate > 0
        # За один период новая заявка уже не успеет поработать: обе стратегии только снимают заявки
        for (_, inp) in states[1:8]
            last = StratInput(inp.b, inp.w, 1, inp.seed)
            a = sddp_action(last, pool, cfg; c = 0.0, G = G_T, Vmax = V_T)
            b = fast_action(last, pool, cfg; c = 0.0, G = G_T, Vmax = V_T)
            @test a.cancel == b.cancel && isempty(a.post) && isempty(b.post) && b.mo == (0.0, 0.0)
        end
    end
    println("ИТОГ действия совпали полностью (заявки, отмены, рыночные ордера после округления): $nsame из $(length(states))")
end

# ---- Время ----

function time_old(inp, pool, cfg; c)
    t0 = time_ns()
    plan, inst, nodes, data = tree_of(inp, pool, cfg; c)
    t1 = time_ns()
    model, info = build_real_model(inst, nodes, data, plan.Q, plan.v0; S0 = inp.w.S, persist = cfg.persist, allow_mo = cfg.allow_mo)
    de = SDDP.deterministic_equivalent(model, HiGHS.Optimizer)
    t2 = time_ns()
    z = quiet_optimize!(de)
    root_action_de(de, info)
    t3 = time_ns()
    return (t1 - t0, t2 - t1, t3 - t2, t3 - t0) ./ 1e6, z, (num_variables(de), num_constraints(de; count_variable_in_set_constraints = false))
end

function time_new(inp, pool, cfg; c)
    t0 = time_ns()
    plan, inst, nodes, data = tree_of(inp, pool, cfg; c)
    t1 = time_ns()
    lp, root = build_fast_lp(inst, nodes, data, plan.Q, plan.v0; S0 = inp.w.S, persist = cfg.persist, allow_mo = cfg.allow_mo)
    t2 = time_ns()
    x, z = solve_lp(lp)
    root_decision(x, root, cfg.persist)
    t3 = time_ns()
    return (t1 - t0, t2 - t1, t3 - t2, t3 - t0) ./ 1e6, z, (ncols(lp), nrows(lp))
end

function show_times(label, ts, sizes)
    part(f, k) = f(t[k] for t in ts)
    med(k) = median([t[k] for t in ts])
    @printf("%-44s дерево %8.2f  сборка %8.2f  решение %8.2f  всего %8.2f мс | медиана всего %8.2f, макс %8.2f | столбцов %6.0f строк %6.0f\n",
        label, part(mean, 1), part(mean, 2), part(mean, 3), part(mean, 4), med(4), part(maximum, 4), mean(first.(sizes)), mean(last.(sizes)))
end

const TIMING_CFGS = ((false, false), (true, false), (true, true))       # (persist, allow_mo); первая — замороженная main

function timing(nstates, which)
    d, ph, pool = calib_pool()
    states = [s for (_, s) in sample_states(d, ph, pool, (3, 6, 9, 12, 15, 18, 21, 24), 4)][1:nstates]
    for (persist, allow_mo) in TIMING_CFGS[which]
        cfg = SDDPCfg(H = 2, B = 12, persist = persist, allow_mo = allow_mo, solver = :de)
        foreach(f -> f(states[1], pool, cfg; c = 3.0), (time_old, time_new, time_old, time_new))     # компиляция не измеряется
        old = []
        new = []
        for (k, s) in enumerate(states)      # поочерёдно, порядок меняется
            if isodd(k)
                push!(old, time_old(s, pool, cfg; c = 3.0)); push!(new, time_new(s, pool, cfg; c = 3.0))
            else
                push!(new, time_new(s, pool, cfg; c = 3.0)); push!(old, time_old(s, pool, cfg; c = 3.0))
            end
        end
        name = "H=2 B=12 persist=$persist mo=$allow_mo"
        show_times(name * " старая", first.(old), last.(old))
        show_times(name * " новая", first.(new), last.(new))
        ratio = [a[1][4] / b[1][4] for (a, b) in zip(old, new)]
        @printf("  состояний %d; ускорение всего решения: медиана %.0f, от %.0f до %.0f раз; сборки и решения LP вместе (по средним): %.0f раз; цель совпала до %.1e\n", length(states),
            median(ratio), extrema(ratio)..., sum(a[1][2] + a[1][3] for a in old) / sum(b[1][2] + b[1][3] for b in new), maximum(reldiff(b[2], a[2]) for (a, b) in zip(old, new)))
    end
end

function timing_big(nstates)
    d, ph, pool = calib_pool()
    states = [s for (_, s) in sample_states(d, ph, pool, (3, 6, 9, 12, 15, 18, 21, 24), 4)][1:nstates]
    for (H, B) in ((2, 12), (2, 20), (2, 30), (2, 50), (3, 5), (3, 10)), (persist, allow_mo) in ((false, false), (true, true))
        cfg = SDDPCfg(; H, B, persist, allow_mo)
        time_new(states[1], pool, cfg; c = 3.0)
        r = [time_new(s, pool, cfg; c = 3.0) for s in states]
        show_times("H=$H B=$B persist=$persist mo=$allow_mo новая", first.(r), last.(r))
    end
    println("состояний на строку: $nstates")
end

mode = isempty(ARGS) ? "all" : ARGS[1]
arg(k, default) = length(ARGS) >= k ? parse(Int, ARGS[k]) : default
mode in ("all", "hand", "unit") && hand_tests()
mode in ("all", "unit") && unit_tests()
mode in ("all", "equiv") && equiv(arg(2, 1), arg(3, 1))
mode in ("all", "action") && action_test()
mode in ("all", "timing") && timing(arg(2, 10), length(ARGS) >= 3 ? (arg(3, 1):arg(3, 1)) : (1:3))
mode in ("all", "timing_big") && timing_big(arg(2, 8))
