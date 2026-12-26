# Отладка на обучающем годе: путь — сам обучающий год
include("dp.jl")
for (area, days) in ((ARGS[1], 30), (ARGS[1], 120)), D in (Deal(:рынок, 1.0), Deal(mean(mean(d.s) for d in load(ARGS[1], "train")), 1.0), Deal(mean(mean(d.s) for d in load(ARGS[1], "train")), 0.0))
    C = Case(area, days, D; h = 400.0); path = C.tr[1:end-1]; dates = [d.date for d in path]; ref = 0.0
    for m in (:точное, :отказ, :строка, :слой)
        V = solve(C, m, dates); r = replay(C, V, path); m === :точное && (ref = r.total)
        @printf("%s %3d дн. оплата %-6s k×%.1f %-7s обещано %.2f млн, получено %.3f млн, потеря %6.2f %%, резерв %.1f, вызвано %.0f, непоставка %.0f\n", area, days, isnan(D.pay) ? "рынок" : @sprintf("%.1f", D.pay), D.ks, m, interp(V[1], C.S / 2, C.h, 1) / 1e6, r.total / 1e6, 100 * (1 - r.total / ref), mean(r.offer), r.called, r.short)
    end
end
