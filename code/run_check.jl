# Проверка многопериодной модели:
#  1) нижняя граница SDDP должна совпасть с точным решением детерминированного эквивалента;
#  2) обещание LP сравнивается с прибылью той же политики на точном симуляторе;
#  3) политика сравнивается с отказом от торговли и простым выставлением заявок на лучшие цены.

include("model.jl")
using Random

function make_multi_instance()
    C = collect(96.0:105.0)
    bid0 = [300.0, 200.0, 150.0, 100.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
    ask0 = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 100.0, 150.0, 200.0, 300.0]
    return Instance(C, bid0, ask0, 0.05, 10.0, 300.0)
end

const FLOW = (mo_sizes = [40, 120, 200, 320], lo_sizes = [20, 50, 100], p_lo = 0.15, p_cx = 0.10, keep = 0.7)

function run_one(; depth = 3, branching = 3, seed = 1, iters = 150, check_de = false, Δ = 100.0)
    inst = make_multi_instance()
    nodes = build_tree(inst, depth, branching; seed = seed, flow = FLOW)
    de = NaN
    if check_de
        fresh, _ = build_model(inst, nodes; Δ = Δ)
        det = SDDP.deterministic_equivalent(fresh, HiGHS.Optimizer)
        set_silent(det)
        optimize!(det)
        de = objective_value(det)
    end
    model, info = build_model(inst, nodes; Δ = Δ)
    t = @elapsed SDDP.train(model; iteration_limit = iters, print_level = 0)
    bound = SDDP.calculate_bound(model)
    exact, _ = exact_eval(sddp_decider(model, inst, info), inst, nodes)
    quotes = [(q, first(exact_eval(fixed_quote_decider(inst, q), inst, nodes))) for q in (10.0, 25.0, 50.0, 100.0, 200.0)]
    best_q, best_val = quotes[argmax(last.(quotes))]
    @printf("seed=%-3d узлов=%-4d t=%6.1fс  LP обещает %8.2f  DE %8.2f | точно: SDDP %8.2f; лучшая из котировок (q=%g, подобрана задним числом) %8.2f\n",
        seed, length(graph_size(nodes)), t, -bound, -de, exact, best_q, best_val)
    flush(stdout)
    return (bound = -bound, de = -de, exact = exact, quotes = best_val)
end
graph_size(nodes) = 1:(2 * length(nodes) - 1)

if abspath(PROGRAM_FILE) == @__FILE__
    res = [run_one(; seed = seed, check_de = seed <= 2) for seed in 1:10]
    m(f) = sum(f(r) for r in res) / length(res)
    @printf("\nСреднее: LP обещает %.2f | точная прибыль SDDP %.2f | лучшая котировка %.2f\n", m(r -> r.bound), m(r -> r.exact), m(r -> r.quotes))
end
