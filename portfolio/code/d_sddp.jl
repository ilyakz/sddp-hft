# Проверка раздела Г: та же задача на 40 кварталов, решённая SDDP.jl.  jl.sh d_sddp.jl <файл сценариев> <итераций>
using SDDP, HiGHS, Printf, Random
L = readlines(ARGS[1]); rf = parse(Float64, L[1]); ref = parse(Float64, L[2]); e = parse.(Float64, L[3:end])
Random.seed!(1)
m = SDDP.LinearPolicyGraph(stages = 41, sense = :Max, upper_bound = 6.0, optimizer = HiGHS.Optimizer) do sp, t
    @variable(sp, w >= 0, SDDP.State, initial_value = 1.0)       # капитал после выплаты
    @variable(sp, x >= 0, SDDP.State, initial_value = 0.0)       # вложено в акции на начало квартала
    set_silent(sp)
    if t == 1
        @constraint(sp, w.out == w.in); @constraint(sp, x.out <= w.out); @stageobjective(sp, 0.0)
        return
    end
    @variable(sp, lack >= 0)
    c = @constraint(sp, w.out - lack - (1 + rf) * w.in - 0.0 * x.in == -0.01)
    SDDP.parameterize(sp, e) do z
        set_normalized_coefficient(c, x.in, -(1 + rf) * z)
    end
    @constraint(sp, x.out <= w.out)
    if t == 41
        @variable(sp, u); @constraint(sp, u <= w.out); @constraint(sp, u <= 0.9 + 0.1 * w.out)
        @stageobjective(sp, u - 10 * lack)
    else
        @stageobjective(sp, -10 * lack)
    end
end
SDDP.train(m; iteration_limit = parse(Int, ARGS[2]), print_level = 0)
b = SDDP.calculate_bound(m)
s = SDDP.simulate(m, 2000); v = [sum(st[:stage_objective] for st in r) for r in s]
mu = sum(v) / length(v); sd = sqrt(sum((v .- mu) .^ 2) / (length(v) - 1) / length(v))
@printf("%s: сетка %.4f; SDDP: граница сверху %.4f, моделирование %.4f ± %.4f\n", ARGS[1], ref, b, mu, 1.96sd)
