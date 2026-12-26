# Перебор условий: julia sweep.jl РАЙОН train|test файл. Для train путь — обучающий год (внутри выборки), для test — проверочный период.
include("dp.jl")
function main()
    area, part, out = ARGS[1:3]; penalty = length(ARGS) > 4 ? parse(Float64, ARGS[5]) : NaN; tr = load(area, "train"); base = mean(mean(d.s) for d in tr); path = part == "train" ? tr[1:end-1] : load(area, part); dates = [d.date for d in path]
    open(out, "w") do io
        println(io, "area,days,pay,ks,method,promise,total,offer,called,short")
        for days in parse.(Int, split(ARGS[4], ",")), pm in (NaN, 0.5, 1.0, 1.5), ks in (0.0, 0.25, 1.0)
            C = Case(area, days, Deal(pm * base, ks, penalty); h = days == 1 ? 50.0 : days == 3 ? 100.0 : days == 10 ? 200.0 : 400.0)
            for m in (:точное, :отказ, :строка, :слой)
                V = solve(C, m, dates); r = replay(C, V, path)
                @printf(io, "%s,%d,%s,%g,%s,%.1f,%.1f,%.3f,%.1f,%.1f\n", area, days, isnan(pm) ? "рынок" : string(pm), ks, m, interp(V[1], C.S / 2, C.h, 1), r.total, mean(r.offer), r.called, r.short)
            end
            flush(io)
        end
    end
end
main()
