# Проверка линеаризации диплома на маленькой задаче, где истина известна из полного перебора.
#
# Постановка: собственные ЛО ставятся один раз в начальный момент, затем приходит случайный внешний
# поток, затем отмена остатка и закрытие позиции. Качество любой политики считается точным симулятором.
#
# Сравниваются:
#   brute    - полный перебор по сетке (истина)
#   thesis   - LP диплома: штрафы H за нарушение приоритетов, разные шаги штрафа
#   thesis+  - то же, но каты с вычтенным штрафным слагаемым (формулы (281)-(282) текста диплома)
#   rooms    - исправленная постановка: комнаты по внешнему потоку без штрафов

using JuMP, HiGHS, Random, Printf
include("engine.jl")
include("scenarios.jl")

const SIDES = (:bid, :ask)
sidx(s) = s == :bid ? 1 : 2

function make_instance()
    C = collect(96.0:105.0)
    bid0 = [300.0, 200.0, 150.0, 100.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
    ask0 = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 100.0, 150.0, 200.0, 300.0]
    return Instance(C, bid0, ask0, 0.05, 10.0, 400.0)
end

function make_branches(inst; n = 8, seed = 7)
    rng = MersenneTwister(seed)
    flow = (mo_sizes = [40, 120, 200, 320], lo_sizes = [20, 50, 100], p_lo = 0.15, p_cx = 0.10, keep = 0.7)
    return [sample_events(rng, inst, flow) for _ in 1:n]
end

allowed0(inst, s, l) = s == :bid ? inst.bid0[l] > 0 : inst.ask0[l] > 0

# Точная ценность: матожидание богатства при собственных объёмах v[s,l]
function exact_value(inst, branches, v)
    total = 0.0
    L = length(inst.C)
    for evs in branches
        b = Book(inst.C, inst.bid0, inst.ask0)
        w = Wallet(0.0, 0.0)
        for l in 1:L, s in SIDES
            own_lo!(b, s, l, v[sidx(s), l], 1)
        end
        apply_events!(b, w, evs, inst.c)
        close_position!(b, w, inst.c, inst.G)
        total += w.A
    end
    return total / length(branches)
end

# Полный перебор по сетке на трёх лучших ценах каждой стороны
function brute_force(inst, branches; grid = [0.0, 25.0, 50.0, 75.0, 100.0, 150.0, 200.0, 300.0, 400.0])
    L = length(inst.C)
    bids = [4, 3, 2]
    asks = [7, 8, 9]
    best = -Inf
    bestv = zeros(2, L)
    v = zeros(2, L)
    for a1 in grid, a2 in grid, a3 in grid, b1 in grid, b2 in grid, b3 in grid
        v .= 0.0
        v[1, bids[1]] = b1; v[1, bids[2]] = b2; v[1, bids[3]] = b3
        v[2, asks[1]] = a1; v[2, asks[2]] = a2; v[2, asks[3]] = a3
        val = exact_value(inst, branches, v)
        if val > best + 1e-9
            best = val
            bestv .= v
        end
    end
    return best, bestv
end

# Локальный поиск от лучшей точки сетки: "истина" остаётся нижней оценкой настоящего оптимума
function polish(inst, branches, v0; steps = (50.0, 25.0, 10.0, 5.0, 2.0, 1.0))
    v = copy(v0)
    best = exact_value(inst, branches, v)
    for st in steps
        improved = true
        while improved
            improved = false
            for s in 1:2, l in axes(v, 2)
                allowed0(inst, SIDES[s], l) || continue
                for d in (st, -st)
                    old = v[s, l]
                    v[s, l] = clamp(old + d, 0.0, inst.Vmax)
                    val = exact_value(inst, branches, v)
                    if val > best + 1e-9
                        best = val
                        improved = true
                    else
                        v[s, l] = old
                    end
                end
            end
        end
    end
    return best, v
end

# --- LP диплома: полный стакан, штрафы H, очередь на цене l: k=1 внешняя, k=2 собственная, k=3 новые внешние ---
function add_branch_thesis!(m, inst, evs, vexpr, step, prefix)
    L = length(inst.C)
    c = inst.c
    cur = Dict{Tuple{Int,Int,Int},AffExpr}()
    for l in 1:L
        cur[(1, l, 1)] = AffExpr(inst.bid0[l])
        cur[(2, l, 1)] = AffExpr(inst.ask0[l])
        cur[(1, l, 3)] = AffExpr(0.0)
        cur[(2, l, 3)] = AffExpr(0.0)
        cur[(1, l, 2)] = AffExpr(0.0) + vexpr[1, l]
        cur[(2, l, 2)] = AffExpr(0.0) + vexpr[2, l]
    end
    shadow = Book(inst.C, inst.bid0, inst.ask0)
    shadow_w = Wallet(0.0, 0.0)
    cash = AffExpr(0.0)
    pos = AffExpr(0.0)
    penalty = AffExpr(0.0)
    Mu = 1000.0 + step * 3 * L * 2
    for ev in evs
        apply_events!(shadow, shadow_w, [ev], 0.0)
        if ev.kind == :mo_buy || ev.kind == :mo_sell
            s = ev.kind == :mo_buy ? 2 : 1
            F = @variable(m, [l = 1:L, k = 1:3], lower_bound = 0.0)
            U = @variable(m, lower_bound = 0.0)
            for l in 1:L, k in 1:3
                @constraint(m, F[l, k] <= cur[(s, l, k)])
                cur[(s, l, k)] = cur[(s, l, k)] - F[l, k]
                rank = s == 2 ? (l - 1) * 3 + k : (L - l) * 3 + k
                add_to_expression!(penalty, step * rank, F[l, k])
            end
            @constraint(m, sum(F) + U == ev.x)
            add_to_expression!(penalty, Mu, U)
            for l in 1:L
                if s == 2
                    add_to_expression!(cash, inst.C[l] - c, F[l, 2])
                    add_to_expression!(pos, -1.0, F[l, 2])
                else
                    add_to_expression!(cash, -(inst.C[l] + c), F[l, 2])
                    add_to_expression!(pos, 1.0, F[l, 2])
                end
            end
        elseif ev.kind == :lo_bid || ev.kind == :lo_ask
            s = ev.kind == :lo_bid ? 1 : 2
            # post-only по той же логике, что в симуляторе
            ok = s == 1 ? ev.l < best_ext_ask(shadow) : ev.l > best_ext_bid(shadow)
            ok && (cur[(s, ev.l, 3)] = cur[(s, ev.l, 3)] + ev.x)
        else
            s = ev.kind == :cx_bid ? 1 : 2
            for k in (1, 3)
                cur[(s, ev.l, k)] = ev.x * cur[(s, ev.l, k)]
            end
        end
    end
    # Закрытие позиции: собственные заявки сняты, сделки только с внешними (k = 1, 3)
    Fb = @variable(m, [l = 1:L, k = (1, 3)], lower_bound = 0.0)
    Fs = @variable(m, [l = 1:L, k = (1, 3)], lower_bound = 0.0)
    Ub = @variable(m, lower_bound = 0.0)
    Us = @variable(m, lower_bound = 0.0)
    for l in 1:L, k in (1, 3)
        @constraint(m, Fb[l, k] <= cur[(2, l, k)])
        @constraint(m, Fs[l, k] <= cur[(1, l, k)])
        add_to_expression!(cash, -(inst.C[l] + c), Fb[l, k])
        add_to_expression!(cash, inst.C[l] - c, Fs[l, k])
        add_to_expression!(pos, 1.0, Fb[l, k])
        add_to_expression!(pos, -1.0, Fs[l, k])
    end
    add_to_expression!(cash, -(inst.C[end] + inst.G), Ub)
    add_to_expression!(cash, inst.C[1] - inst.G, Us)
    add_to_expression!(pos, 1.0, Ub)
    add_to_expression!(pos, -1.0, Us)
    @constraint(m, pos == 0)
    return cash, penalty
end

function solve_thesis(inst, branches, step)
    L = length(inst.C)
    m = Model(HiGHS.Optimizer)
    set_silent(m)
    @variable(m, 0 <= v[s = 1:2, l = 1:L] <= (allowed0(inst, SIDES[s], l) ? inst.Vmax : 0.0))
    p = 1 / length(branches)
    obj = AffExpr(0.0)
    for evs in branches
        cash, pen = add_branch_thesis!(m, inst, evs, v, step, "")
        obj = obj + p * (pen - cash)
    end
    @objective(m, Min, obj)
    optimize!(m)
    @assert termination_status(m) == MOI.OPTIMAL termination_status(m)
    return value.(v), objective_value(m)
end

# Схема Бендерса с поправкой диплома: из ката вычитается штрафная часть при сохранении наклона
function solve_thesis_corrected(inst, branches, step; iters = 60)
    L = length(inst.C)
    master = Model(HiGHS.Optimizer)
    set_silent(master)
    @variable(master, 0 <= v[s = 1:2, l = 1:L] <= (allowed0(inst, SIDES[s], l) ? inst.Vmax : 0.0))
    @variable(master, θ >= -1e6)
    @objective(master, Min, θ)
    subs = []
    for evs in branches
        m = Model(HiGHS.Optimizer)
        set_silent(m)
        @variable(m, vv[1:2, 1:L])
        fix.(vv, 0.0)
        cash, pen = add_branch_thesis!(m, inst, evs, vv, step, "")
        @objective(m, Min, pen - cash)
        push!(subs, (m, vv, cash, pen))
    end
    vstar = zeros(2, L)
    cuts = Any[]
    for it in 1:iters
        optimize!(master)
        vstar = value.(v)
        trues = 0.0
        slope = zeros(2, L)
        for (m, vv, cash, pen) in subs
            fix.(vv, vstar)
            optimize!(m)
            @assert termination_status(m) == MOI.OPTIMAL
            trues += -value(cash) / length(subs)
            for s in 1:2, l in 1:L
                slope[s, l] += dual(FixRef(vv[s, l])) / length(subs)
            end
        end
        vs = copy(vstar)
        push!(cuts, (trues, copy(slope), vs))
        @constraint(master, θ >= trues + sum(slope[s, l] * (v[s, l] - vs[s, l]) for s in 1:2, l in 1:L))
    end
    return vstar, cuts
end

# --- Исправленная постановка: внешний поток считается отдельно, штрафов нет ---
# hull=true добавляет ограничение выпуклой оболочки: сумма f_i / x_i <= 1 по каждому внешнему РО.
function solve_rooms(inst, branches; hull = true)
    L = length(inst.C)
    m = Model(HiGHS.Optimizer)
    set_silent(m)
    @variable(m, 0 <= v[s = 1:2, l = 1:L] <= (allowed0(inst, SIDES[s], l) ? inst.Vmax : 0.0))
    p = 1 / length(branches)
    obj = AffExpr(0.0)
    c = inst.c
    for evs in branches
        b = Book(inst.C, inst.bid0, inst.ask0)
        w = Wallet(0.0, 0.0)
        for l in 1:L
            allowed0(inst, :bid, l) && push!(b.bid[l], Ord(true, 1, 0.0))
            allowed0(inst, :ask, l) && push!(b.ask[l], Ord(true, 1, 0.0))
        end
        rs = apply_events!(b, w, evs, 0.0)
        cash = AffExpr(0.0)
        pos = AffExpr(0.0)
        used = Dict((s, l) => AffExpr(0.0) for s in 1:2, l in 1:L)
        for (_, side, rooms) in rs
            s = sidx(side)
            terms = AffExpr(0.0)
            for ((l, _), x) in rooms
                x <= 1e-9 && continue
                f = @variable(m, lower_bound = 0.0)
                @constraint(m, f <= x)
                add_to_expression!(terms, 1 / x, f)
                add_to_expression!(used[(s, l)], 1.0, f)
                if s == 2
                    add_to_expression!(cash, inst.C[l] - c, f)
                    add_to_expression!(pos, -1.0, f)
                else
                    add_to_expression!(cash, -(inst.C[l] + c), f)
                    add_to_expression!(pos, 1.0, f)
                end
            end
            hull && @constraint(m, terms <= 1)
        end
        for s in 1:2, l in 1:L
            @constraint(m, used[(s, l)] <= v[s, l])
        end
        Fb = @variable(m, [1:L], lower_bound = 0.0)
        Fs = @variable(m, [1:L], lower_bound = 0.0)
        Ub = @variable(m, lower_bound = 0.0)
        Us = @variable(m, lower_bound = 0.0)
        for l in 1:L
            @constraint(m, Fb[l] <= extvol(b.ask[l]))
            @constraint(m, Fs[l] <= extvol(b.bid[l]))
            add_to_expression!(cash, -(inst.C[l] + c), Fb[l])
            add_to_expression!(cash, inst.C[l] - c, Fs[l])
            add_to_expression!(pos, 1.0, Fb[l])
            add_to_expression!(pos, -1.0, Fs[l])
        end
        add_to_expression!(cash, -(inst.C[end] + inst.G), Ub)
        add_to_expression!(cash, inst.C[1] - inst.G, Us)
        add_to_expression!(pos, 1.0, Ub)
        add_to_expression!(pos, -1.0, Us)
        @constraint(m, pos == 0)
        obj = obj - p * cash
    end
    @objective(m, Min, obj)
    optimize!(m)
    @assert termination_status(m) == MOI.OPTIMAL termination_status(m)
    return value.(v), -objective_value(m)
end

# --- Принудительное исполнение: объём разбит на слои размера Δ, у каждого слоя в каждом сценарии
# заранее известна доля исполнения. Исполнение нельзя "не взять": F = ρ·u·Δ — это равенство.
# Функция min(v, x) точна на границах слоёв, а для невыгодных исполнений хорда и есть выпуклая оболочка.
function solve_layers(inst, branches; Δ = 50.0)
    L = length(inst.C)
    I = ceil(Int, inst.Vmax / Δ)
    m = Model(HiGHS.Optimizer)
    set_silent(m)
    @variable(m, 0 <= u[s = 1:2, l = 1:L, i = 1:I] <= (allowed0(inst, SIDES[s], l) ? 1.0 : 0.0))
    p = 1 / length(branches)
    obj = AffExpr(0.0)
    c = inst.c
    for evs in branches
        b = Book(inst.C, inst.bid0, inst.ask0)
        w = Wallet(0.0, 0.0)
        for l in 1:L
            allowed0(inst, :bid, l) && push!(b.bid[l], Ord(true, 1, 0.0))
            allowed0(inst, :ask, l) && push!(b.ask[l], Ord(true, 1, 0.0))
        end
        rs = apply_events!(b, w, evs, 0.0)
        cum = Dict((s, l) => 0.0 for s in 1:2, l in 1:L)
        for (_, side, rooms) in rs, ((l, _), x) in rooms
            cum[(sidx(side), l)] += x
        end
        cash = AffExpr(0.0)
        pos = AffExpr(0.0)
        for s in 1:2, l in 1:L, i in 1:I
            ρ = layer_frac(cum[(s, l)], i, Δ)
            ρ <= 0 && continue
            if s == 2
                add_to_expression!(cash, Δ * ρ * (inst.C[l] - c), u[s, l, i])
                add_to_expression!(pos, -Δ * ρ, u[s, l, i])
            else
                add_to_expression!(cash, -Δ * ρ * (inst.C[l] + c), u[s, l, i])
                add_to_expression!(pos, Δ * ρ, u[s, l, i])
            end
        end
        Fb = @variable(m, [1:L], lower_bound = 0.0)
        Fs = @variable(m, [1:L], lower_bound = 0.0)
        Ub = @variable(m, lower_bound = 0.0)
        Us = @variable(m, lower_bound = 0.0)
        for l in 1:L
            @constraint(m, Fb[l] <= extvol(b.ask[l]))
            @constraint(m, Fs[l] <= extvol(b.bid[l]))
            add_to_expression!(cash, -(inst.C[l] + c), Fb[l])
            add_to_expression!(cash, inst.C[l] - c, Fs[l])
            add_to_expression!(pos, 1.0, Fb[l])
            add_to_expression!(pos, -1.0, Fs[l])
        end
        add_to_expression!(cash, -(inst.C[end] + inst.G), Ub)
        add_to_expression!(cash, inst.C[1] - inst.G, Us)
        add_to_expression!(pos, 1.0, Ub)
        add_to_expression!(pos, -1.0, Us)
        @constraint(m, pos == 0)
        obj = obj - p * cash
    end
    @objective(m, Min, obj)
    optimize!(m)
    @assert termination_status(m) == MOI.OPTIMAL termination_status(m)
    uv = value.(u)
    v = [Δ * sum(uv[s, l, i] for i in 1:I) for s in 1:2, l in 1:L]
    return v, -objective_value(m)
end

function show_v(v, inst)
    parts = String[]
    for l in axes(v, 2)
        v[1, l] > 1e-6 && push!(parts, @sprintf("B@%g:%.0f", inst.C[l], v[1, l]))
        v[2, l] > 1e-6 && push!(parts, @sprintf("A@%g:%.0f", inst.C[l], v[2, l]))
    end
    return isempty(parts) ? "нет заявок" : join(parts, " ")
end

function run_oneshot(; seeds = 1:10, n = 8, grid = [0.0, 25.0, 50.0, 75.0, 100.0, 150.0, 200.0, 300.0, 400.0])
    inst = make_instance()
    steps = (0.0, 0.01, 0.1, 1.0, 5.0, 20.0)
    csteps = (1.0, 5.0, 20.0)
    layers = (100.0, 50.0, 25.0, 10.0)
    names = vcat(["H=$(s)" for s in steps], ["(282) H=$(s)" for s in csteps], ["комнаты", "комн.+обол."], ["слои Δ=$(d)" for d in layers])
    rows = Vector{Float64}[]
    truths = Float64[]
    promises = Float64[]
    layer_promises = Float64[]
    detail = nothing
    for seed in seeds
        branches = make_branches(inst; n = n, seed = seed)
        best, bestv = brute_force(inst, branches; grid = grid)
        best, bestv = polish(inst, branches, bestv)
        row = Float64[]
        info = Tuple{String,Float64,String}[]
        for st in steps
            v, _ = solve_thesis(inst, branches, st)
            ev = exact_value(inst, branches, v)
            push!(row, ev)
            push!(info, ("диплом, шаг H=$st", ev, show_v(v, inst)))
        end
        for st in csteps
            v, cuts = solve_thesis_corrected(inst, branches, st)
            ev = exact_value(inst, branches, v)
            push!(row, ev)
            viol = count(cuts) do (a, sl, x)
                a + sum(sl .* (bestv .- x)) > -best + 1e-6
            end
            push!(info, ("диплом+(282), H=$st [катов выше истины: $viol/$(length(cuts))]", ev, show_v(v, inst)))
        end
        for hull in (false, true)
            v, val = solve_rooms(inst, branches; hull = hull)
            ev = exact_value(inst, branches, v)
            push!(row, ev)
            hull && push!(promises, val)
            push!(info, (hull ? "комнаты + оболочка (LP обещал $(round(val, digits = 1)))" : "комнаты без оболочки (LP обещал $(round(val, digits = 1)))", ev, show_v(v, inst)))
        end
        for d in layers
            v, val = solve_layers(inst, branches; Δ = d)
            ev = exact_value(inst, branches, v)
            push!(row, ev)
            d == 25.0 && push!(layer_promises, val)
            push!(info, ("слои Δ=$d (LP обещал $(round(val, digits = 1)))", ev, show_v(v, inst)))
        end
        # Истина не хуже любой найденной политики
        for (_, ev, _) in info
            ev > best && (best = ev)
        end
        push!(rows, row)
        push!(truths, best)
        if detail === nothing && best > 1
            detail = (seed, best, show_v(bestv, inst), info)
        end
        @printf("seed %2d: истина %8.2f |", seed, best)
        for x in row
            @printf(" %9.1f", x)
        end
        println()
    end
    println()
    println("Столбцы: ", join(names, " | "))
    means = [sum(r[i] for r in rows) / length(rows) for i in eachindex(names)]
    @printf("\nСредняя истинная прибыль: %.2f; обещание LP: комнаты+оболочка %.2f, слои Δ=25 %.2f\n", sum(truths) / length(truths), sum(promises) / length(promises), sum(layer_promises) / length(layer_promises))
    for (nm, x) in zip(names, means)
        @printf("  %-16s средняя точная прибыль %9.2f   (потеря к истине %9.2f)\n", nm, x, sum(truths) / length(truths) - x)
    end
    if detail !== nothing
        println("\nПодробно, seed $(detail[1]): истина $(round(detail[2], digits = 2)) | $(detail[3])")
        for (a, b, c) in detail[4]
            @printf("  %-58s %9.2f  %s\n", a, b, c)
        end
    end
    return
end

if abspath(PROGRAM_FILE) == @__FILE__
    run_oneshot()
end
