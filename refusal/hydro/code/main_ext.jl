# Проверка, добавленная ПОСЛЕ просмотра результата: модель смотрит на 90 суток дальше конца пути, остаток воды у всех оценён одной функцией (точной модели).
# julia main_ext.jl РАЙОН train|test ЗАПАСЫ
include("dp.jl")
function replay_ext(C, V, VT, path)
    T = length(path); R, v = C.S / 2, 0.0; daily = zeros(T); offer = zeros(T)
    for t in 1:T
        d = path[t]; B = t == T ? VT[:, 1:1] : reserve_best(C, V[t+1], path[t+1].k); E, money, L = menu(:точное, C.D, d, v)
        q, Rn = choose(B, C.h, C.S, R, d.w, E, money, L, fine(C.D, d)); daily[t] = q - interp(B, Rn, C.h, 1)
        if t < T; k = path[t+1].k; v = DV * (argmax([interp(V[t+1], Rn, C.h, i) + 24 * C.D.ks * k * DV * (i - 1) for i in 1:NV+1]) - 1); daily[t] += 24 * C.D.ks * k * v; offer[t] = v; end
        R = Rn
    end
    daily[T] += interp(VT, R, C.h, 1) - interp(VT, 0.0, C.h, 1); return daily, offer
end
function main()
    area, part = ARGS[1:2]; tr = load(area, "train"); base = mean(mean(d.s) for d in tr); path = part == "train" ? tr[1:end-1] : load(area, part); T = length(path)
    dates = [[d.date for d in path]; [path[end].date + Day_(i) for i in 1:90]]
    open(joinpath(DIR, "results", "part", "ext_$(part)_$(area)_$(ARGS[3]).csv"), "w") do io
        println(io, "area,days,pay,method,t,date,profit,offer")
        for days in parse.(Int, split(ARGS[3], ",")), pay in ("твёрдая", "рынок")
            C = Case(area, days, Deal(pay == "рынок" ? NaN : base, 1.0); h = days == 1 ? 50.0 : days == 3 ? 100.0 : days == 10 ? 200.0 : 400.0); VT = zeros(0, 0)
            for m in (:точное, :отказ, :строка)
                V = solve(C, m, dates); m === :точное && (VT = V[T+1]); x, o = replay_ext(C, V, VT, path)
                for t in 1:T; @printf(io, "%s,%d,%s,%s,%d,%s,%.3f,%.1f\n", area, days, pay, m, t, dates[t], x[t], o[t]); end
            end
        end
    end
end
const Day_ = Dates.Day
main()
