# Сверка своего SDDP с пакетом SDDP.jl: граница на двух наборах; и точный оптимум модели «изломы» с целочисленным порядком не нужен — сравнивается та же ЛП.
ARGS0 = copy(ARGS); include("hydro.jl")
import SDDP
function package_bound(I, mode; iters = 150)
    Ω = noises(I); w = WID[mode]; J = length(w)
    model = SDDP.LinearPolicyGraph(stages = TT, sense = :Min, lower_bound = -1e5, optimizer = HiGHS.Optimizer) do sp, t
        @variable(sp, 0 <= R <= RM, SDDP.State, initial_value = R0); @variable(sp, 0 <= v[j = 1:J] <= w[j], SDDP.State, initial_value = 0)
        t == TT && @constraint(sp, [j = 1:J], v[j].out == 0)
        J == 2 && @constraint(sp, v[2].out / w[2] <= v[1].out / w[1])
        @variable(sp, g >= 0); @variable(sp, short >= 0); @variable(sp, spill >= 0); @variable(sp, F[1:J] >= 0)
        bal = @constraint(sp, R.out + g + sum(F) + spill - short - R.in == 0); @constraint(sp, g + sum(F) <= GM)
        lo = @constraint(sp, [j = 1:J], F[j] - 1.0 * v[j].in >= 0); up = @constraint(sp, [j = 1:J], F[j] - 1.0 * v[j].in <= 0); cap = @constraint(sp, sum(F) <= 10)
        SDDP.parameterize(sp, Ω, first.(Ω)) do ω
            _, p, x, inflow = ω; set_normalized_rhs(bal, inflow); k = κ(mode, x); set_normalized_rhs(cap, x)
            for j in 1:J
                set_normalized_coefficient(lo[j], v[j].in, mode == :отказ ? 0.0 : -k[j]); set_normalized_coefficient(up[j], v[j].in, mode in (:отказ, :оболочка) ? -1.0 : -k[j])
            end
            SDDP.@stageobjective(sp, -p * g - I.π * sum(F) + SHORT * short - I.k * sum(v[j].out for j in 1:J) - (t == TT ? WT * R.out : 0.0))
        end
    end
    SDDP.train(model; iteration_limit = iters, print_level = 0, run_numerical_stability_report = false, risk_measure = SDDP.Expectation())
    return SDDP.calculate_bound(model)
end
for (seed, c) in ((1, 0.5), (2, 1.0)), mode in (:отказ, :изломы)
    I = make(seed, c); _, a = train(I, mode, seed; iters = 150); b = package_bound(I, mode); @printf("набор %d, c = %.1f, %-7s: свой %.4f, SDDP.jl %.4f, разность %.1e\n", seed, c, mode, -a, -b, abs(a - b) / abs(b))
end
