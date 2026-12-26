# Главные прогоны с суточными рядами: julia main_run.jl РАЙОН train|test
include("dp.jl")
function main()
    area, part = ARGS[1:2]; tr = load(area, "train"); base = mean(mean(d.s) for d in tr); path = part == "train" ? tr[1:end-1] : load(area, part); dates = [d.date for d in path]
    open(joinpath(DIR, "results", "daily_$(part)_$area.csv"), "w") do io
        println(io, "area,days,pay,method,t,date,profit,offer,R")
        for days in (1, 3, 10, 30, 120), pay in ("твёрдая", "рынок")
            C = Case(area, days, Deal(pay == "рынок" ? NaN : base, 1.0); h = days == 1 ? 50.0 : days == 3 ? 100.0 : days == 10 ? 200.0 : 400.0)
            for m in (:точное, :отказ, :строка, :слой)
                r = replay(C, solve(C, m, dates), path)
                for t in eachindex(path); @printf(io, "%s,%d,%s,%s,%d,%s,%.3f,%.1f,%.1f\n", area, days, pay, m, t, dates[t], r.daily[t], r.offer[t], r.Rs[t]); end
            end
        end
    end
end
main()
