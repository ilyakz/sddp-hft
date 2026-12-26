# SDDP на тех же данных. julia sddp_real.jl РАЙОН ЗАПАС отказ|изломы|строка train|test ИТЕРАЦИЙ твёрдая|рынок
include("dp.jl"); using JuMP, HiGHS
struct Stage; m::Model; g; F; u; Rn; sh; θ; bal; cap; up; lo; sc; end
function stage(mode, S, last)
    J = mode === :изломы ? NV : 1; m = Model(HiGHS.Optimizer; add_bridges = false); set_silent(m); set_string_names_on_creation(m, false); set_attribute(m, "threads", 1)
    @variable(m, g[1:6] >= 0); @variable(m, F[1:NV] >= 0); @variable(m, sh >= 0); @variable(m, sp >= 0); @variable(m, 0 <= Rn <= S); @variable(m, θ >= -1e9)
    @variable(m, 0 <= u[1:J] <= (last ? 0.0 : mode === :изломы ? DV : NV * DV)); J > 1 && @constraint(m, [j = 1:J-1], u[j+1] <= u[j])
    bal = @constraint(m, Rn + sum(g) + sum(F) + sp - sh == 0); cap = [@constraint(m, g[i] <= 0) for i in 1:6]; up = [@constraint(m, F[j] <= 0) for j in 1:NV]; lo = [@constraint(m, F[j] >= 0) for j in 1:NV]; sc = @constraint(m, sh <= 0)
    @objective(m, Min, 0 * sum(g) + 0 * sum(F) + 0 * sh + 0 * sum(u) + θ); return Stage(m, g, F, u, Rn, sh, θ, bal, cap, up, lo, sc)
end
# forced: исполнение задано (энергия, деньги) — для проверки
function run!(Q, mode, D, d, knext, R, x, forced = nothing)
    v = forced === nothing ? sum(x) : forced[3]; money = 0.0; E = 0.0
    for i in 1:6; set_objective_coefficient(Q.m, Q.g[i], -d.s[i]); set_normalized_rhs(Q.cap[i], 4 * (PW - v)); end
    for j in 1:NV; set_normalized_rhs(Q.up[j], forced === nothing && mode !== :изломы ? d.n[j] * min(v, DV * j) : 0.0); set_normalized_rhs(Q.lo[j], forced === nothing && mode === :строка ? d.n[j] * v * j / NV : 0.0); set_objective_coefficient(Q.m, Q.F[j], -price(D, d, j)); end
    if forced !== nothing; E, money = forced[1], forced[2]
    elseif mode === :изломы; for i in 1:NV; for j in i:NV; E += d.n[j] * x[i]; money += d.n[j] * x[i] * price(D, d, j); end; end; end
    # докупка возможна только взамен обязательной поставки и не дешевле самой дорогой продажи дня, чтобы модель не перепродавала докупленное
    set_normalized_rhs(Q.sc, forced !== nothing ? 0.0 : mode === :строка ? sum(d.n[j] * v * j / NV for j in 1:NV) : E); set_objective_coefficient(Q.m, Q.sh, max(fine(D, d), d.s[1]) + 1e-4); for a in Q.u; set_objective_coefficient(Q.m, a, -24 * D.ks * knext); end
    set_normalized_rhs(Q.bal, R + d.w - E); optimize!(Q.m)
    if termination_status(Q.m) != MOI.OPTIMAL      # редкий сбой тёплого старта: решить заново с нуля
        HiGHS.Highs_clearSolver(unsafe_backend(Q.m)); set_attribute(Q.m, "presolve", "off"); optimize!(Q.m)
    end
    termination_status(Q.m) == MOI.OPTIMAL || error("ЛП: $(termination_status(Q.m))")
    return objective_value(Q.m) - money
end
function grad(Q, mode, D, d, x)
    λ = dual(Q.bal); c = -4 * sum(dual, Q.cap); du = fill(c, length(x)); σ = dual(Q.sc)      # σ: предел докупки растёт вместе с обязательной поставкой
    if mode === :изломы; for i in 1:NV, j in i:NV; du[i] -= d.n[j] * (price(D, d, j) + λ - σ); end
    else; for j in 1:NV; x[1] < DV * j && (du[1] += d.n[j] * dual(Q.up[j])); mode === :строка && (du[1] += d.n[j] * j / NV * (dual(Q.lo[j]) + σ)); end; end
    return λ, du
end
function train(C, mode, dates, iters; seed = 1)
    T = length(dates); r = MersenneTwister(seed); W = [window(C.tr, d) for d in dates]; Q = [stage(mode, C.S, t == T) for t in 1:T]; J = mode === :изломы ? NV : 1
    @constraint(Q[T].m, Q[T].θ >= -C.WT * Q[T].Rn); LB = Float64[]
    for it in 1:iters
        R, x = C.S / 2, zeros(J); tj = [(R, x)]
        for t in 1:T-1; i = rand(r, W[t]); run!(Q[t], mode, C.D, C.tr[i], C.tr[i+1].k, R, x); R = clamp(value(Q[t].Rn), 0, C.S); x = max.(value.(Q[t].u), 0.0); push!(tj, (R, x)); end
        for t in T:-1:1
            R, x = tj[t]; z = 0.0; a = 0.0; b = zeros(J); n = length(W[t])
            for i in W[t]; z += run!(Q[t], mode, C.D, C.tr[i], C.tr[i+1].k, R, x) / n; p, q = grad(Q[t], mode, C.D, C.tr[i], x); a += p / n; b .+= q ./ n; end
            t == 1 && (push!(LB, z); break)
            @constraint(Q[t-1].m, Q[t-1].θ >= z - a * R - sum(b .* x) + a * Q[t-1].Rn + sum(b[j] * Q[t-1].u[j] for j in 1:J))
        end
    end
    return Q, LB
end
function replay_cuts(C, Q, mode, path)
    T = length(path); R, v = C.S / 2, 0.0; daily = zeros(T); offer = zeros(T); short = 0.0
    for t in 1:T
        d = path[t]; E, money, _ = menu(:точное, C.D, d, v); miss = max(0.0, E - R - d.w); E -= miss; money -= miss * fine(C.D, d); short += miss; k = t < T ? path[t+1].k : 0.0; z = run!(Q[t], mode, C.D, d, k, R, zeros(0), (E, money, v)); daily[t] = -(z - value(Q[t].θ))
        R = clamp(value(Q[t].Rn), 0, C.S); v = t < T ? sum(value.(Q[t].u)) : 0.0; offer[t] = v
    end
    daily[T] += C.WT * R; return (; total = sum(daily), daily, offer, short)
end
step_of(days) = days == 1 ? 50.0 : days == 3 ? 100.0 : days == 10 ? 200.0 : 400.0
function main()
    area, days, mode, part, iters, pay = ARGS[1], parse(Int, ARGS[2]), Symbol(ARGS[3]), ARGS[4], parse(Int, ARGS[5]), ARGS[6]
    tr = load(area, "train"); C = Case(area, days, Deal(pay == "рынок" ? NaN : mean(mean(d.s) for d in tr), 1.0); h = step_of(days)); path = part == "train" ? tr[1:end-1] : load(area, part)
    length(ARGS) > 6 && (path = path[1:parse(Int, ARGS[7])]); dates = [d.date for d in path]
    t0 = time(); Q, LB = train(C, mode, dates, iters); r = replay_cuts(C, Q, mode, path); sec = time() - t0
    chk = mode === :отказ ? interp(solve(C, :отказ, dates)[1], C.S / 2, C.h, 1) : NaN; ex = replay(C, solve(C, :точное, dates), path)
    @printf("%s,%d,%s,%s,%s,%d,обещание %.1f (середина пути %.1f),сетка %.1f,прибыль %.1f,точное %.1f,потеря %.3f %%,резерв %.2f,непоставка %.0f,%.0f с\n", area, days, mode, part, pay, iters, -LB[end], -LB[end÷2], chk, r.total, ex.total, 100 * (1 - r.total / ex.total), mean(r.offer), r.short, sec)
    open(io -> foreach(z -> println(io, z), r.daily), joinpath(DIR, "results", "part", "daily_sddp_$(area)_$(days)_$(mode)_$(part)_$pay.csv"), "w")
end
abspath(PROGRAM_FILE) == @__FILE__() && main()
