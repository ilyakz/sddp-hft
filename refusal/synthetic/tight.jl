# По замечанию рецензента: простая нижняя граница с тесным пределом (наибольшая комната заявки) и слои по 25; те же зёрна, что в breaks.jl. После рыночных ордеров цена закрытия сдвигается на γ·(чистый объём покупок)/100.
# Заявка исполняется как раз перед движением против неё; γ — сила неблагоприятного отбора. julia tight.jl ЧАСТЬ ИЗ ПЕРВОЕ ПОСЛЕДНЕЕ
const FC = joinpath(@__DIR__, "..", "..", "code")
const W0, K0, S1, S2 = parse.(Int, ARGS[1:4])
include(joinpath(FC, "oneshot.jl"))
let s = read(joinpath(FC, "exp_example.jl"), String)
    a = first(findfirst("mean(x) = sum(x)", s)); b = first(findfirst("function part_one()", s)) - 1
    include_string(@__MODULE__, s[a:b], "exp_example.jl")
end
shift(evs, γ) = γ * sum((e.kind == :mo_buy ? e.x : e.kind == :mo_sell ? -e.x : 0.0 for e in evs); init = 0.0) / 100
# Точная прибыль: симулятор стакана, затем позиция переоценивается на сдвиг
function exact_shift(inst, branches, v, γ)
    tot = 0.0; ex = 0.0
    for evs in branches
        b = Book(inst.C, inst.bid0, inst.ask0); w = Wallet(0.0, 0.0)
        for l in 1:length(inst.C), s in SIDES; own_lo!(b, s, l, v[sidx(s), l], 1); end
        apply_events!(b, w, evs, inst.c); tot += w.S * shift(evs, γ); ex += abs(w.S)
        close_position!(b, w, inst.c, inst.G); tot += w.A
    end
    return tot / length(branches), ex / length(branches)
end
# mode: :layers — F = ρ·v по слоям Δ; :option — F <= v, F <= x; :hull — то же с нижней гранью
function solve_model(inst, branches, γ, mode; Δ = 50.0)
    L = length(inst.C); c = inst.c; p = 1 / length(branches); I = mode == :layers ? round(Int, inst.Vmax / Δ) : 1; wd = inst.Vmax / I
    m = Model(HiGHS.Optimizer); set_silent(m)
    @variable(m, 0 <= u[s = 1:2, l = 1:L, i = 1:I] <= (allowed0(inst, SIDES[s], l) ? wd : 0.0))
    @constraint(m, [s = 1:2, l = 1:L, i = 1:(I-1)], u[s, l, i+1] <= u[s, l, i])
    cash = AffExpr(0.0)
    for evs in branches
        d = branch_data(inst, evs); sh = shift(evs, γ); pos = AffExpr(0.0)
        for l in 1:L, s in 1:2
            pr = s == 1 ? -(inst.C[l] + c) + sh : inst.C[l] - c - sh; sg = s == 1 ? 1.0 : -1.0
            if mode == :layers
                for i in 1:I; ρ = layer_frac(d.room[s, l], i, wd); add_to_expression!(cash, p * ρ * pr, u[s, l, i]); add_to_expression!(pos, sg * ρ, u[s, l, i]); end
            else
                f = @variable(m, lower_bound = 0.0, upper_bound = d.room[s, l]); @constraint(m, f <= u[s, l, 1])
                mode == :hull && @constraint(m, f >= min(wd, d.room[s, l]) / wd * u[s, l, 1])
                add_to_expression!(cash, p * pr, f); add_to_expression!(pos, sg, f)
            end
        end
        buy = @variable(m, [l = 1:L], lower_bound = 0.0, upper_bound = d.ask[l]); sell = @variable(m, [l = 1:L], lower_bound = 0.0, upper_bound = d.bid[l]); ex = @variable(m, [1:2], lower_bound = 0.0)
        @constraint(m, pos + sum(buy) + ex[1] == sum(sell) + ex[2])
        for l in 1:L; add_to_expression!(cash, -p * (inst.C[l] + c), buy[l]); add_to_expression!(cash, p * (inst.C[l] - c), sell[l]); end
        add_to_expression!(cash, -p * (inst.C[end] + inst.G), ex[1]); add_to_expression!(cash, p * (inst.C[1] - inst.G), ex[2])
    end
    V = sum(u); @objective(m, Min, -cash); z = solve!(m)      # среди оптимальных — наименьший объём, как в примере диссертации
    @constraint(m, -cash <= z + 1e-7 + 1e-9 * abs(z)); @objective(m, Min, V); solve!(m)
    return [max(sum(value(u[s, l, i]) for i in 1:I), 0.0) for s in 1:2, l in 1:L], -z
end

# Слои по точкам излома: граница слоя — комната одного из сценариев; порядок задан строкой u[i+1]/w[i+1] <= u[i]/w[i]
function solve_breaks(inst, branches, γ)
    L = length(inst.C); c = inst.c; p = 1 / length(branches); D = [branch_data(inst, e) for e in branches]
    m = Model(HiGHS.Optimizer); set_silent(m)
    cash = AffExpr(0.0); pos = [AffExpr(0.0) for _ in branches]; V = [AffExpr(0.0) for s in 1:2, l in 1:L]
    for s in 1:2, l in 1:L
        allowed0(inst, SIDES[s], l) || continue
        bp = sort(unique([[min(d.room[s, l], inst.Vmax) for d in D if d.room[s, l] > 1e-9]; inst.Vmax])); w = diff([0.0; bp])
        u = @variable(m, [i = 1:length(w)], lower_bound = 0.0); set_upper_bound.(u, w)
        for i in 1:length(w)-1; @constraint(m, u[i+1] / w[i+1] <= u[i] / w[i]); end
        for x in u; add_to_expression!(V[s, l], x); end
        for (k, d) in enumerate(D), i in eachindex(w)
            bp[i] <= d.room[s, l] + 1e-9 || continue
            sh = shift(branches[k], γ); add_to_expression!(cash, p * (s == 1 ? -(inst.C[l] + c) + sh : inst.C[l] - c - sh), u[i]); add_to_expression!(pos[k], s == 1 ? 1.0 : -1.0, u[i])
        end
    end
    for (k, d) in enumerate(D)
        buy = @variable(m, [l = 1:L], lower_bound = 0.0, upper_bound = d.ask[l]); sell = @variable(m, [l = 1:L], lower_bound = 0.0, upper_bound = d.bid[l]); ex = @variable(m, [1:2], lower_bound = 0.0)
        @constraint(m, pos[k] + sum(buy) + ex[1] == sum(sell) + ex[2])
        for l in 1:L; add_to_expression!(cash, -p * (inst.C[l] + c), buy[l]); add_to_expression!(cash, p * (inst.C[l] - c), sell[l]); end
        add_to_expression!(cash, -p * (inst.C[end] + inst.G), ex[1]); add_to_expression!(cash, p * (inst.C[1] - inst.G), ex[2])
    end
    @objective(m, Min, -cash); z = solve!(m); @constraint(m, -cash <= z + 1e-7 + 1e-9 * abs(z)); @objective(m, Min, sum(V)); solve!(m)
    return max.(value.(V), 0.0), -z
end
function polish_shift(inst, br, v0, γ)
    v = copy(v0); best = exact_shift(inst, br, v, γ)[1]
    for st in (100.0, 50.0, 25.0, 10.0, 5.0)
        go = true
        while go
            go = false
            for s in 1:2, l in axes(v, 2), d in (st, -st)
                allowed0(inst, SIDES[s], l) || continue
                old = v[s, l]; v[s, l] = clamp(old + d, 0.0, inst.Vmax); x = exact_shift(inst, br, v, γ)[1]
                x > best + 1e-9 ? (best = x; go = true) : (v[s, l] = old)
            end
        end
    end
    return best
end
# F <= v, F <= x, F >= v*x/Vt, где Vt — наибольшая комната этой заявки по сценариям; tie = true заменяет неравенства равенством F = v*x/Vt (один слой)
function solve_tight(inst, branches, γ; tie = false)
    L = length(inst.C); c = inst.c; p = 1 / length(branches); D = [branch_data(inst, e) for e in branches]
    Vt = [min(inst.Vmax, maximum(d.room[s, l] for d in D)) for s in 1:2, l in 1:L]
    m = Model(HiGHS.Optimizer); set_silent(m)
    @variable(m, 0 <= v[s = 1:2, l = 1:L] <= (allowed0(inst, SIDES[s], l) ? Vt[s, l] : 0.0)); cash = AffExpr(0.0)
    for (k, d) in enumerate(D)
        sh = shift(branches[k], γ); F = @variable(m, [1:2, 1:L], lower_bound = 0.0)
        buy = @variable(m, [l = 1:L], lower_bound = 0.0, upper_bound = d.ask[l]); sell = @variable(m, [l = 1:L], lower_bound = 0.0, upper_bound = d.bid[l]); ex = @variable(m, [1:2], lower_bound = 0.0)
        for s in 1:2, l in 1:L
            x = min(d.room[s, l], inst.Vmax); r = Vt[s, l] > 0 ? x / Vt[s, l] : 0.0
            if tie; @constraint(m, F[s, l] == r * v[s, l]) else @constraint(m, F[s, l] <= v[s, l]); set_upper_bound(F[s, l], x); @constraint(m, F[s, l] >= r * v[s, l]); end
            add_to_expression!(cash, p * (s == 1 ? -(inst.C[l] + c) + sh : inst.C[l] - c - sh), F[s, l])
        end
        @constraint(m, sum(F[1, :]) - sum(F[2, :]) + sum(buy) + ex[1] == sum(sell) + ex[2])
        for l in 1:L; add_to_expression!(cash, -p * (inst.C[l] + c), buy[l]); add_to_expression!(cash, p * (inst.C[l] - c), sell[l]); end
        add_to_expression!(cash, -p * (inst.C[end] + inst.G), ex[1]); add_to_expression!(cash, p * (inst.C[1] - inst.G), ex[2])
    end
    @objective(m, Min, -cash); z = solve!(m); @constraint(m, -cash <= z + 1e-7 + 1e-9 * abs(z)); @objective(m, Min, sum(v)); solve!(m)
    return max.(value.(v), 0.0), -z
end
inst = make_instance()
open(joinpath(@__DIR__, "results", "tight_$(S1)_$W0.csv"), "w") do io
    println(io, "seed,gamma,method,promise,volume,exact,maxroom")
    for seed in S1:S2
        seed % K0 == W0 - 1 || continue
        br = make_branches(inst; n = 8, seed); mr = maximum(maximum(branch_data(inst, e).room) for e in br)
        for γ in (0.0, 0.5, 1.0, 2.0), (n, (v, pr)) in (("оболочка тесная", solve_tight(inst, br, γ)), ("один слой тесный", solve_tight(inst, br, γ; tie = true)), ("слои 25", solve_model(inst, br, γ, :layers; Δ = 25.0)), ("изломы", solve_breaks(inst, br, γ)))
            println(io, join((seed, γ, n, round(pr; digits = 4), round(sum(v); digits = 1), round(exact_shift(inst, br, v, γ)[1]; digits = 4), mr), ","))
        end
        flush(io)
    end
end
