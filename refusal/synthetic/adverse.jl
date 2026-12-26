# Разведочно: когда право отказа портит решения. После рыночных ордеров цена закрытия сдвигается на γ·(чистый объём покупок)/100.
# Заявка исполняется как раз перед движением против неё; γ — сила неблагоприятного отбора. julia adverse.jl ЧАСТЬ ИЗ ПЕРВОЕ ПОСЛЕДНЕЕ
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
inst = make_instance()
open(joinpath(@__DIR__, "results", "adverse_$(S1)_$W0.csv"), "w") do io
    println(io, "seed,gamma,method,promise,volume,exact")
    for seed in S1:S2
        seed % K0 == W0 - 1 || continue
        br = make_branches(inst; n = 8, seed)
        for γ in (0.0, 0.25, 0.5, 1.0, 1.5, 2.0, 3.0), (name, mode, Δ) in (("один слой", :layers, 400.0), ("слои 50", :layers, 50.0), ("отказ", :option, 0), ("оболочка", :hull, 0))
            v, pr = solve_model(inst, br, γ, mode; Δ); ex, _ = exact_shift(inst, br, v, γ)
            println(io, join((seed, γ, name, round(pr; digits = 4), round(sum(v); digits = 1), round(ex; digits = 4)), ","))
        end
        flush(io)
    end
end
