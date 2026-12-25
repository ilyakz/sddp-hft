# Журнал для независимой проверки: сырые решения стратегий (в ценах, а не уровнях) и итог окна по run_exec.
# julia trace.jl ДЕНЬ  ->  results/trace.csv, results/trace_ref.csv
include("value.jl")
day = ARGS[1]; d = load_day(day); ph = phantom_mask(d); V = read_value([day]); Q = 1000.0
pool = full_day_pool(d, 5.0; t0 = 40000.0, t1 = 80000.0)
A = open(joinpath(ROOT, "results", "trace.csv"), "w"); println(A, "run,rem,kind,price,lots")
R = open(joinpath(ROOT, "results", "trace_ref.csv"), "w"); println(R, "run,name,cx,T0,side,Q,N,lat,cost,passive,market,closed,done")
show2(x) = isinf(x) ? "inf" : repr(x)
let id = 0
    for T0 in 900.0 .* (4, 17, 33, 50, 66, 90), side in 1:2, cx in (:prop, :back), (name, f, lat) in
        (("сразу", at_once, 0.0), ("равномерно", twap(Q, 180, 12), 0.2), ("стоять 0", peg(Q, 180, 0, Inf), 0.2), ("стоять 3", peg(Q, 180, 3, 0.1), 5.0), ("стоять 10000", peg(10 * Q, 180, 1, 0.2), 0.2), ("поровну", split_peg(5), 0.2), ("модель", model(pool, V, Q), 0.2), ("близорукая", model(pool, nothing, Q), 0.2))
        id += 1; q = name == "стоять 10000" ? 10Q : Q
        rec = inp -> begin
            a = f(inp); C = inp.b.C
            println(A, join((id, inp.rem, "n", 0, 0), ","))
            for (l, x) in a.cancel; println(A, join((id, inp.rem, "c", C[l], show2(x)), ",")); end
            a.mo > 0 && println(A, join((id, inp.rem, "m", 0, show2(a.mo)), ","))
            for (l, x) in a.post; println(A, join((id, inp.rem, "p", 1 <= l <= length(C) ? C[l] : -1.0, show2(x)), ",")); end
            a
        end
        st, _ = run_exec(rec, d, ph, T0, 180, side, q; cx, lat, seed = id)
        println(R, join((id, name, cx, T0, side, q, 180, lat, st.cost, st.passive, st.market, st.closed, st.done), ","))
    end
end
close(A); close(R)
