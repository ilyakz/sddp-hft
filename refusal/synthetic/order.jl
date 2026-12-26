# Порядок слоёв одной линейной строкой u[i+1] <= u[i]. julia order.jl ЧАСТЬ ИЗ ПЕРВОЕ ПОСЛЕДНЕЕ
const FC = joinpath(@__DIR__, "..", "..", "code")
const W0, K0, S1, S2 = parse.(Int, ARGS[1:4])
include(joinpath(FC, "oneshot.jl"))
# Функции примера берутся из exp_example.jl без изменений: от списка решений до запуска режимов
let s = read(joinpath(FC, "exp_example.jl"), String)
    a = first(findfirst("mean(x) = sum(x)", s)); b = first(findfirst("function part_one()", s)) - 1
    include_string(@__MODULE__, s[a:b], "exp_example.jl")
end
# Новая строка
function run_linear_order(inst, branches, Δ)
    m, u, V, W, cash = layers_model(inst, branches, Δ)
    @constraint(m, [s = 1:2, l = 1:length(inst.C), i = 1:(size(u, 3)-1)], u[s, l, i+1] <= u[s, l, i])
    r = choose(m, inst, branches, V, vec(u), W, cash; nvert = 0)
    return Outcome(r.pr, NaN, r.v, r.vraw, r.spread, is_ordered(reshape(r.lay, size(u)), Δ), r.width)
end
# Исполнение неравенствами по известным комнатам; low = true добавляет нижнюю грань выпуклой оболочки
function run_hull(inst, branches; low)
    L = length(inst.C); c = inst.c; p = 1 / length(branches)
    m = Model(HiGHS.Optimizer); set_silent(m)
    @variable(m, 0 <= v[s = 1:2, l = 1:L] <= (allowed0(inst, SIDES[s], l) ? inst.Vmax : 0.0))
    cash = AffExpr(0.0)
    for evs in branches
        d = branch_data(inst, evs)
        F = @variable(m, [1:2, 1:L], lower_bound = 0.0); buy = @variable(m, [1:L], lower_bound = 0.0); sell = @variable(m, [1:L], lower_bound = 0.0); ex = @variable(m, [1:2], lower_bound = 0.0)
        for l in 1:L
            set_upper_bound(buy[l], d.ask[l]); set_upper_bound(sell[l], d.bid[l])
            for s in 1:2
                @constraint(m, F[s, l] <= v[s, l]); set_upper_bound(F[s, l], d.room[s, l])
                low && @constraint(m, F[s, l] >= min(inst.Vmax, d.room[s, l]) / inst.Vmax * v[s, l])
                add_to_expression!(cash, p * (s == 1 ? -(inst.C[l] + c) : inst.C[l] - c), F[s, l])
            end
            add_to_expression!(cash, -p * (inst.C[l] + c), buy[l]); add_to_expression!(cash, p * (inst.C[l] - c), sell[l])
        end
        @constraint(m, sum(F[1, :]) - sum(F[2, :]) + sum(buy) + ex[1] == sum(sell) + ex[2])
        add_to_expression!(cash, -p * (inst.C[end] + inst.G), ex[1]); add_to_expression!(cash, p * (inst.C[1] - inst.G), ex[2])
    end
    @objective(m, Min, -cash)
    r = choose(m, inst, branches, 1.0 .* v, vec(v), sum(v), cash; nvert = 0)
    return Outcome(r.pr, NaN, r.v, r.vraw, r.spread, true, r.width)
end
inst = make_instance()
open(joinpath(@__DIR__, "results", "order_$(S1)_$W0.csv"), "w") do io
    println(io, "seed,method,param,promise,volume,exact,ordered")
    for seed in S1:S2
        seed % K0 == W0 - 1 || continue
        br = make_branches(inst; n = 8, seed)
        out(name, x, o) = println(io, join((seed, name, x, round(o.promise; digits = 4), round(sum(o.v); digits = 2), round(exact_value(inst, br, o.v); digits = 4), Int(o.ordered)), ","))
        out("старая", 1.0, run_thesis(inst, br, 1.0; nvert = 0))
        out("слои", 400.0, run_layers(inst, br, 400.0; nvert = 0))
        for Δ in (100.0, 50.0, 25.0)
            out("слои", Δ, run_layers(inst, br, Δ; nvert = 0)); out("порядок", Δ, run_linear_order(inst, br, Δ))
        end
        seed - S1 < 100 && out("двоичный", 100.0, run_layers(inst, br, 100.0; ordered = true))
        out("неравенства", 0, run_hull(inst, br; low = false)); out("оболочка", 0, run_hull(inst, br; low = true))
        flush(io)
    end
end
