# Эталон для check_replay.py: run_window из replay.jl со стратегией-лесенкой на 24 окнах калибровки.
#   ./jl.sh check_replay_ref.jl эталон.csv исполнения.csv                     окна [12:00, 14:00)
#   START_HOUR=10 ./jl.sh check_replay_ref.jl эталон.csv исполнения.csv       окна [10:00, 12:00)
#
# Прибыль и объём берутся из неизменённого run_window. Знак позиции перед закрытием и журнал исполнений он не возвращает,
# поэтому рядом загружается копия replay.jl, у которой в возвращаемый набор добавлены log.idx и S_close; на каждом окне
# проверяется, что прибыль и объём копии совпали с исходными.
include("engine.jl")
include("real_data.jl")
include("replay.jl")

const JOURNAL = "fills = log.vol," => "fills = log.vol, idx = log.idx, S_signed = S_close,"

module Traced
    include("engine.jl")
    include("real_data.jl")
end
let src = read(joinpath(@__DIR__, "replay.jl"), String)
    length(findall(first(JOURNAL), src)) == 1 || error("replay.jl изменился: не нашёл «$(first(JOURNAL))»")
    Base.include_string(Traced, replace(src, JOURNAL), "replay.jl (журнал)")
end

const G_REF = 50.0      # надбавка к цене за объём глубже известного стакана, пункты
const C_REF = 3.0       # комиссия за лот, пункты
const WIN = 300.0
const T_REF = 3600.0 * parse(Int, get(ENV, "START_HOUR", "12"))      # начало первого из 24 окон
T_REF + 24WIN <= T_CALIB_END || error("окна должны закончиться до 14:00")
const VMAXES = (1.0, 5.0, 10.0)

# (k, off, Smax в долях Vmax, persist, delay, dt)
const LADDERS = [
    (1, 0, 1.0, true, 0, 1.0),
    (1, 0, 5.0, true, 0, 1.0),
    (1, 0, 5.0, false, 0, 1.0),
    (1, 0, 5.0, true, 1, 1.0),
    (1, 0, 5.0, false, 1, 5.0),
    (2, 0, 2.0, true, 1, 1.0),
    (2, 1, Inf, true, 0, 5.0),
    (2, 1, 5.0, false, 0, 1.0),
    (3, 0, Inf, true, 1, 1.0),
    (3, 0, 5.0, false, 1, 1.0),
    (3, 1, 2.0, true, 0, 1.0),
    (3, 2, 5.0, true, 1, 5.0),
    (3, 3, 5.0, true, 0, 1.0),
    (1, 3, 1.0, false, 1, 5.0),
    (4, 0, 1.0, true, 1, 1.0),
    (5, 0, 5.0, true, 0, 1.0),
]

function main(out, fillpath)
    d = load_calib()
    ph = phantom_mask(d)
    dcopy = Traced.RawData(d.t, d.typ, d.dir, d.price, d.vol, d.bb, d.ba, d.depth)
    first_row = searchsortedfirst(d.t, T_REF)     # check_replay.py считает строки от нуля от этого места
    io = open(out, "w")
    fo = open(fillpath, "w")
    println(io, "cx,vmax,k,off,smax,persist,delay,dt,win,pnl,vol,fills,inv,rejected")
    println(fo, "cx,vmax,cfg,win,row,side,price,qty")
    for cx in (:back, :prop), V in VMAXES, (j, (k, off, s, p, delay, dt)) in enumerate(LADDERS)
        smax = s * V
        for (m, T0) in enumerate(T_REF .+ WIN .* (0:23))
            N = round(Int, WIN / dt)
            kw = (; c = C_REF, G = G_REF, Vmax = V, delay, cx)
            r = run_window(ladder_strategy(V, k, off, smax, p), d, ph, T0, N, dt; kw...)
            r === nothing && continue
            q = Traced.run_window(Traced.ladder_strategy(V, k, off, smax, p), dcopy, ph, T0, N, dt; kw...)
            (q.pnl == r.pnl && q.vol == r.vol) || error("копия с журналом разошлась с исходником")
            println(io, join((cx, V, k, off, smax, p, delay, dt, m, q.pnl, q.vol, q.fills, q.S_signed, q.stats.rejected), ","))
            for (i, side, price, x) in q.idx
                println(fo, join((cx, V, j, m, i - first_row, side == 1 ? 1 : -1, price, x), ","))
            end
        end
    end
    close(io)
    close(fo)
end

length(ARGS) == 2 || error("укажите два пути: эталон и исполнения")
main(ARGS...)
