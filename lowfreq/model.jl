# Выпуклая задача ребалансировки в SDDP.jl.
#
# Этап t = 1..T: сначала приходит доходность прошлой недели (на первом этапе её нет),
# затем принимается решение о сделках. Этап T+1 только фиксирует итоговое богатство.
# Состояние — позиции после сделок, деньги тоже состояние. Цель — богатство в конце
# по рыночной оценке, без ликвидации: фонд не закрывается на конце горизонта.
#
# Задача однородна первой степени по богатству, поэтому модель всегда решается
# при единичном богатстве, а решение применяется как доли.

using SDDP, JuMP, HiGHS

const LP_OPTIMIZER = optimizer_with_attributes(HiGHS.Optimizer,
    "output_flag" => false, "presolve" => "off", "threads" => 1)

"λ — вес AV@R, β — доля худших исходов. В SDDP.jl `lambda` — вес матожидания."
risk_measure(λ::Real, β::Real) =
    λ == 0 ? SDDP.Expectation() : SDDP.EAVaR(lambda = 1.0 - Float64(λ), beta = Float64(β))

"""
Строит модель. `R` — сценарии S×N валовых доходностей, этапы независимы, вероятности равны:
строки взяты совместно, поэтому связь между активами сохраняется, а равновероятный выбор
строки на каждом этапе и есть бутстрап обучающего окна.
"""
function build_model(R::Matrix{Float64}; T::Int = 12, c::Float64 = 0.001, rf::Float64 = 1.0,
        λ::Real = 0.0, β::Real = 0.1, x0::Vector{Float64} = zeros(size(R, 2)),
        cash0::Float64 = 1.0 - sum(x0))
    N, S = size(R, 2), size(R, 1)
    bound = (sum(x0) + cash0) * max(maximum(R), rf)^T
    model = SDDP.LinearPolicyGraph(stages = T + 1, sense = :Max, upper_bound = bound,
            optimizer = LP_OPTIMIZER) do sp, t
        @variable(sp, y[i in 1:N] >= 0, SDDP.State, initial_value = x0[i])
        @variable(sp, cash >= 0, SDDP.State, initial_value = cash0)
        @variable(sp, buy[1:N] >= 0)
        @variable(sp, sell[1:N] >= 0)
        @constraint(sp, balance[i in 1:N], y[i].out - y[i].in - buy[i] + sell[i] == 0)
        @constraint(sp, money,
            cash.out - (t == 1 ? 1.0 : rf) * cash.in + (1 + c) * sum(buy) - (1 - c) * sum(sell) == 0)
        if t == T + 1
            fix.(buy, 0.0; force = true)
            fix.(sell, 0.0; force = true)
            @stageobjective(sp, sum(y[i].out for i in 1:N) + cash.out)
        else
            @stageobjective(sp, 0.0)
        end
        if t > 1
            SDDP.parameterize(sp, 1:S) do s
                for i in 1:N
                    set_normalized_coefficient(balance[i], y[i].in, -R[s, i])
                end
            end
        end
    end
    return model
end

"Обучение до предела итераций; лог SDDP.jl не пишется."
function train!(model; iterations::Int, λ::Real, β::Real, add::Bool = false)
    SDDP.train(model;
        iteration_limit = iterations,
        risk_measure = risk_measure(λ, β),
        print_level = 0,
        log_file = "/dev/null",
        add_to_existing_cuts = add,
        run_numerical_stability_report = false)
    return model
end

"Новое начальное состояние; каты общие и остаются в силе."
function set_state!(model, x::Vector{Float64}, cash::Float64)
    for i in eachindex(x)
        model.initial_root_state[Symbol("y[$i]")] = x[i]
    end
    model.initial_root_state[:cash] = cash
    return model
end

"Решение первого этапа при текущем состоянии: позиции и деньги после сделок."
function first_decision(model, x::Vector{Float64}, cash::Float64; node = 1)
    state = Dict{Symbol,Float64}(Symbol("y[$i]") => x[i] for i in eachindex(x))
    state[:cash] = cash
    sol = SDDP.evaluate(SDDP.DecisionRule(model; node = node), state)
    y = [max(sol.outgoing_state[Symbol("y[$i]")], 0.0) for i in eachindex(x)]
    return y, max(sol.outgoing_state[:cash], 0.0)
end

upper_value(model) = SDDP.calculate_bound(model)

"""
Вариант с марковским режимом. `Rs[m]` — строки окна, отнесённые к режиму m, `P` — матрица переходов.
Режим этапа определяет распределение доходности прошедшей недели и известен к моменту решения.
На первом этапе по узлу на режим: решение берётся из узла текущего режима.
"""
function build_markov_model(Rs::Vector{Matrix{Float64}}, P::Matrix{Float64}; T::Int = 12, c::Float64 = 0.001,
        rf::Float64 = 1.0, x0::Vector{Float64} = zeros(size(Rs[1], 2)), cash0::Float64 = 1.0 - sum(x0))
    N = size(Rs[1], 2)
    K = length(Rs)
    bound = (sum(x0) + cash0) * max(maximum(maximum.(Rs)), rf)^T
    start = fill(1.0 / K, 1, K)
    return SDDP.MarkovianPolicyGraph(transition_matrices = vcat([start], [P for _ in 1:T]),
            sense = :Max, upper_bound = bound, optimizer = LP_OPTIMIZER) do sp, node
        t, regime = node
        @variable(sp, y[i in 1:N] >= 0, SDDP.State, initial_value = x0[i])
        @variable(sp, cash >= 0, SDDP.State, initial_value = cash0)
        @variable(sp, buy[1:N] >= 0)
        @variable(sp, sell[1:N] >= 0)
        @constraint(sp, balance[i in 1:N], y[i].out - y[i].in - buy[i] + sell[i] == 0)
        @constraint(sp, money,
            cash.out - (t == 1 ? 1.0 : rf) * cash.in + (1 + c) * sum(buy) - (1 - c) * sum(sell) == 0)
        if t == T + 1
            fix.(buy, 0.0; force = true)
            fix.(sell, 0.0; force = true)
            @stageobjective(sp, sum(y[i].out for i in 1:N) + cash.out)
        else
            @stageobjective(sp, 0.0)
        end
        if t > 1
            R = Rs[regime]
            SDDP.parameterize(sp, 1:size(R, 1)) do s
                for i in 1:N
                    set_normalized_coefficient(balance[i], y[i].in, -R[s, i])
                end
            end
        end
    end
end
