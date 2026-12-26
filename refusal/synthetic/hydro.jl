# Резерв гидростанции: свой SDDP на HiGHS, точное динамическое программирование, оценка с принудительным исполнением. julia hydro.jl ЧАСТЬ ИЗ ПЕРВОЕ ПОСЛЕДНЕЕ
using JuMP, HiGHS, Random, Printf
const TT, RM, R0, GM, VM, SHORT, WT = 8, 100.0, 50.0, 20.0, 10.0, 200.0, 30.0
const XS, PX = (0.0, 3.0, 10.0), (0.5, 0.3, 0.2)
struct Inst; π::Float64; p::NTuple{3,Float64}; k::Float64; w::NTuple{2,Float64}; c::Float64; end
function make(seed, c)
    r = MersenneTwister(seed); u(a, b) = a + (b - a) * rand(r)
    s = u(30, 60); p = (u(10, 30), u(30, 50), u(60, 120)); k = u(0.5, 6); d = rand(r, -3:3)
    return Inst(s, p, k, (4.0 + d, 12.0 + d), c)
end
# (вероятность, цена, вызов, приток)
noises(I) = [(0.5 * ((1 - I.c) * PX[a] * PX[b] + (a == b ? I.c * PX[a] : 0.0)), I.p[a], XS[b], w) for a in 1:3 for b in 1:3 for w in I.w if (1 - I.c) * PX[a] * PX[b] + (a == b ? I.c * PX[a] : 0.0) > 0]
const WID = Dict(:отказ => [10.0], :оболочка => [10.0], :слой => [10.0], :изломы => [3.0, 7.0])
κ(mode, x) = mode == :изломы ? [x >= 3 ? 1.0 : 0.0, x >= 10 ? 1.0 : 0.0] : [x / 10]
struct Stage; m::Model; g; F; vn; Rn; θ; bal; lo; up; end
function stage(I, mode, t; forced = false)
    w = WID[mode]; J = length(w); m = Model(HiGHS.Optimizer); set_silent(m); set_string_names_on_creation(m, false)
    @variable(m, g >= 0); @variable(m, short >= 0); @variable(m, spill >= 0); @variable(m, 0 <= Rn <= RM); @variable(m, F[1:J] >= 0); @variable(m, vn[j = 1:J] >= 0); @variable(m, θ >= -1e6)
    for j in 1:J; set_upper_bound(vn[j], t == TT ? 0.0 : w[j]); end
    J == 2 && @constraint(m, vn[2] / w[2] <= vn[1] / w[1])
    t == TT && @constraint(m, θ >= -WT * Rn)
    bal = @constraint(m, Rn + g + sum(F) + spill - short == 0); @constraint(m, g + sum(F) <= GM)
    lo = [@constraint(m, F[j] >= 0) for j in 1:J]; up = [@constraint(m, F[j] <= 0) for j in 1:J]
    @objective(m, Min, -I.π * sum(F) + SHORT * short - I.k * sum(vn) + θ)
    return Stage(m, g, F, vn, Rn, θ, bal, lo, up)
end
function solve_stage!(S, mode, R, v, ω, total = nothing)       # total: принудительное исполнение всего объёма, для оценки
    _, p, x, w = ω; set_objective_coefficient(S.m, S.g, -p); set_normalized_rhs(S.bal, R + w); k = κ(mode, x); by = Symbol[]
    for j in eachindex(S.F)
        if total !== nothing; set_normalized_rhs(S.lo[j], j == 1 ? total : 0.0); set_normalized_rhs(S.up[j], j == 1 ? total : 0.0)
        elseif mode in (:отказ, :оболочка); set_normalized_rhs(S.lo[j], mode == :оболочка ? k[j] * v[j] : 0.0); set_normalized_rhs(S.up[j], min(v[j], x))
        else; set_normalized_rhs(S.lo[j], k[j] * v[j]); set_normalized_rhs(S.up[j], k[j] * v[j]); end
    end
    optimize!(S.m); termination_status(S.m) == MOI.OPTIMAL || error("ЛП: $(termination_status(S.m))")
    return objective_value(S.m)
end
function slopes(S, mode, v, ω)     # производные по R и v
    x = ω[3]; k = κ(mode, x); dv = zeros(length(v))
    for j in eachindex(v); a, b = dual(S.lo[j]), dual(S.up[j]); dv[j] = mode == :отказ ? (v[j] < x ? b : 0.0) : mode == :оболочка ? k[j] * a + (v[j] < x ? b : 0.0) : k[j] * (a + b); end
    return dual(S.bal), dv
end
function train(I, mode, seed; iters = 100)
    Ω = noises(I); cum = cumsum(first.(Ω)); r = MersenneTwister(seed); S = [stage(I, mode, t) for t in 1:TT]; J = length(WID[mode]); LB = -Inf
    cuts = [Tuple{Float64,Float64,Vector{Float64}}[] for _ in 1:TT]
    for it in 1:iters
        R, v = R0, zeros(J); traj = [(R, v)]
        for t in 1:TT-1
            solve_stage!(S[t], mode, R, v, Ω[min(searchsortedfirst(cum, rand(r)), length(Ω))]); R, v = clamp(value(S[t].Rn), 0, RM), clamp.(value.(S[t].vn), 0, WID[mode]); push!(traj, (R, v))
        end
        for t in TT:-1:1
            R, v = traj[t]; val = 0.0; dR = 0.0; dv = zeros(J)
            for ω in Ω; val += ω[1] * solve_stage!(S[t], mode, R, v, ω); a, b = slopes(S[t], mode, v, ω); dR += ω[1] * a; dv .+= ω[1] .* b; end
            t == 1 && (LB = val; break)
            c0 = val - dR * R - sum(dv .* v); push!(cuts[t-1], (c0, dR, dv)); @constraint(S[t-1].m, S[t-1].θ >= c0 + dR * S[t-1].Rn + sum(dv[j] * S[t-1].vn[j] for j in 1:J))
        end
    end
    return S, LB
end
function dp(I)      # точное решение на целочисленной сетке: прибыль, максимум
    Ω = noises(I); V = [WT * R for R in 0:100, v in 0:10]; plan = Vector{Array{Tuple{Int,Int},3}}(undef, TT)
    for t in TT:-1:1
        W = zeros(101, 11); pl = Array{Tuple{Int,Int},3}(undef, 101, 11, length(Ω)); best = zeros(Int, 101); bv = zeros(101)
        for Rn in 0:100; q = t == TT ? [V[Rn+1, 1]] : [V[Rn+1, u+1] + I.k * u for u in 0:10]; bv[Rn+1], a = findmax(q); best[Rn+1] = a - 1; end
        for (n, (pr, p, x, w)) in enumerate(Ω), v in 0:10, R in 0:100
            F = min(v, Int(x)); av = R + Int(w) - F; b = -Inf; arg = (0, 0)
            if av < 0; b = SHORT * av + bv[1]; arg = (0, best[1]); av = -1; end
            for Rn in max(0, 0):min(100, av); q = p * min(av - Rn, GM - F) + bv[Rn+1]; q > b && (b = q; arg = (Rn, best[Rn+1])); end
            W[R+1, v+1] += pr * (b + I.π * F); pl[R+1, v+1, n] = arg
        end
        V = W; plan[t] = pl
    end
    return V[51, 1], plan
end
function main()
    W0, K0, S1, S2 = parse.(Int, ARGS[1:4])
    open(joinpath(@__DIR__, "results", "hydro_$(S1)_$W0.csv"), "w") do io
        println(io, "seed,c,method,promise,actual,offer"); jobs = [(s, c) for s in S1:S2 for c in (0.0, 0.5, 1.0)]
        for (i, (seed, c)) in enumerate(jobs)
            i % K0 == W0 - 1 || continue
            I = make(seed, c); Ω = noises(I); cum = cumsum(first.(Ω)); r = MersenneTwister(1000 + seed); paths = [min(searchsortedfirst(cum, rand(r)), length(Ω)) for _ in 1:400, _ in 1:TT]
            opt, plan = dp(I); tot = 0.0; off = 0.0
            for n in 1:400
                R, v = 50, 0
                for t in 1:TT
                    _, p, x, w = Ω[paths[n, t]]; F = min(v, Int(x)); Rn, vn = plan[t][R+1, v+1, paths[n, t]]; av = R + Int(w) - F
                    tot += I.π * F + I.k * vn + (av < 0 ? SHORT * av : p * min(av - Rn, GM - F)) + (t == TT ? WT * Rn : 0.0); R, v = Rn, vn; off += vn
                end
            end
            @printf(io, "%d,%g,точное,%.4f,%.4f,%.3f\n", seed, c, opt, tot / 400, off / 400 / (TT - 1))
            for mode in (:отказ, :оболочка, :слой, :изломы)
                S, LB = train(I, mode, seed); tot = 0.0; off = 0.0
                for n in 1:400
                    R, V = R0, 0.0
                    for t in 1:TT
                        ω = Ω[paths[n, t]]; z = solve_stage!(S[t], mode, R, zeros(0), ω, min(V, ω[3])); θ = value(S[t].θ); Rn = value(S[t].Rn)
                        tot -= z - θ; t == TT && (tot += WT * Rn); R, V = clamp(Rn, 0, RM), sum(value.(S[t].vn)); off += V
                    end
                end
                @printf(io, "%d,%g,%s,%.4f,%.4f,%.3f\n", seed, c, mode, -LB, tot / 400, off / 400 / (TT - 1))
            end
            flush(io)
        end
    end
end
abspath(PROGRAM_FILE) == @__FILE__() && main()
