# Прогоны окон: общая часть настройки и проверки.
include("exec.jl")
windows(d, len, step = len) = [T0 for T0 in 0.0:step:(86400.0 - len) if d.t[1] <= T0 + 5 && d.t[end] >= T0 + len - 5 && !isempty(rows_between(d, T0, T0 + len))]
const HEAD = "day,strat,Q,T0,side,seed,cost_bp,passive,market,closed,done,tau_mean,late,mid"
function row(io, day, name, Q, T0, side, seed, r)
    st, mid = r
    println(io, join((day, name, Q, T0, side, seed, round(1e4 * st.cost / mid; digits = 5), round(st.passive; digits = 3), round(st.market; digits = 3),
        round(st.closed; digits = 3), st.done, round(st.tau / max(st.n, 1); digits = 5), st.late, mid), ","))
end
