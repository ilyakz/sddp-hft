# Исполнение крупной заявки: стакан, модель и лента из code/ без изменений, здесь — задача «набрать Q лотов к сроку».
#
# Покупка Q лотов записана как начальная позиция −Q, которую надо закрыть; продажа — как +Q. Заявки ставятся только на свою сторону,
# их сумма не больше остатка. Остаток в конце окна исполняется по рынку. Затраты считаются от середины стакана в начале окна.
const FC = normpath(joinpath(@__DIR__, "..", "..", "code"))
include(joinpath(FC, "fast_lp.jl")); include(joinpath(FC, "btc_data.jl")); include(joinpath(FC, "btc26_data.jl")); include(joinpath(FC, "pools.jl"))
using Statistics
const ROOT = normpath(joinpath(@__DIR__, ".."))
const BTC26_SRC = joinpath(ROOT, "..", "data")             # Julia 1.12+: старые функции видят новое значение
const BTC26_DIR = joinpath(ROOT, "bin")
const OLD_DIR = joinpath(FC, "btc26")                     # ноябрь и декабрь уже собраны
const DAYS = ["2026-05-01", "2026-06-01", "2026-07-01", "2026-08-01", "2026-09-01", "2026-10-01", "2026-11-01", "2026-12-01"]
const DT = 5.0
const NPER = 360                                          # периодов в окне: 30 минут
const FEE_M, FEE_T = 0.0002, 0.00055                      # опубликованный тариф Bybit: пассивная и рыночная сделка, доли цены
# Сделка на укрупнённой цене считается по середине её ячейки: у биржи шаг 0,1 доллара, ячейка — 5 долларов. По краю ячейки пассивная
# сделка вышла бы на полшага выгоднее настоящей, а рыночная — на полшага хуже, и появился бы спред, которого на бирже нет.
const EDGE = 5.0
const LAT = 0.2
const G_PEN = 50.0

function load_day(day)
    p = joinpath(BTC26_DIR, "btc_$day.bin.gz")
    return load_btc(day; path = isfile(p) ? p : joinpath(OLD_DIR, "btc_$day.bin.gz"))
end

struct ExecInput
    b::Book
    left::Float64        # сколько лотов осталось
    rem::Int             # периодов до срока
    side::Int            # 1 покупка, 2 продажа
    seed::Int
end
struct ExecAction
    post::Vector{Tuple{Int,Float64}}      # (уровень, лоты) на своей стороне
    cancel::Vector{Tuple{Int,Float64}}
    mo::Float64                           # по рынку, лоты
end
ownside(b, side) = side == 1 ? b.bid : b.ask

function own_open(b, side)
    s = 0.0
    for q in ownside(b, side); s += ownvol(q); end
    return s
end

# Снять лишнее: сумма заявок не больше остатка. Первыми уходят самые дальние от рынка.
function trim_open!(b, side, left)
    q = ownside(b, side)
    extra = own_open(b, side) - left
    for l in (side == 1 ? eachindex(q) : reverse(eachindex(q)))
        extra <= 1e-9 && return
        v = ownvol(q[l])
        v > 0 || continue
        x = min(v, extra); cancel_own!(q[l], x); extra -= x
    end
end

mutable struct ExecStats
    passive::Float64; market::Float64; closed::Float64; cost::Float64; done::Float64; tau::Float64; late::Int; n::Int
end

function market!(b, w, side, lots, c_t, st)
    F, _ = own_mo!(b, side == 1 ? :buy : :sell, lots)
    for l in eachindex(F)
        F[l] > 0 || continue
        side == 1 ? (w.A -= (b.C[l] + c_t) * F[l]; w.S += F[l]) : (w.A += (b.C[l] - c_t) * F[l]; w.S -= F[l])
        st.market += F[l]
    end
end

# Одно окно. Возвращает затраты в единицах цены на лот относительно начальной середины.
# lat — секунды от решения до его действия на бирже (данные, расчёт, сеть); до этого стоят прежние заявки.
function run_exec(strategy, d::RawData, ph::BitVector, T0, N, side, Q; dt = DT, cx = :prop, lat = LAT, seed = 1)
    0 <= lat <= dt || error("задержка должна быть не больше периода")
    T_end = T0 + N * dt
    rows = rows_between(d, T0, T_end)
    isempty(rows) && return nothing
    i0 = first(rows)
    while !goodrow(d, i0); i0 += 1; end
    base, L = window_grid(d, rows)
    b = book_from_snapshot(d, i0, base, L)
    mid0 = (d.bb[i0] + d.ba[i0]) / 2
    c_m, c_t = FEE_M * mid0 + EDGE, FEE_T * mid0 - EDGE
    w = Wallet(0.0, side == 1 ? -Q : Q)
    left() = side == 1 ? -w.S : w.S
    sy = SyncState(level(base, d.bb[i0]), level(base, d.ba[i0]), 0.0)
    ob = own_bounds(b); log = FillLog(); st = ExecStats(0.0, 0.0, 0.0, 0.0, T_end - T0, 0.0, 0, 0)
    pending = nothing; ready = Inf; i = first(rows); nrow = length(d)
    function apply!(a::ExecAction, vint)
        q = ownside(b, side)
        for (l, x) in a.cancel; cancel_own!(q[l], x); end
        x = min(round(a.mo), left())
        x >= HALF_LOT && market!(b, w, side, x, c_t, st)
        trim_open!(b, side, left())
        bb, ba = best_ext_bid(b), best_ext_ask(b)
        for (l, v) in a.post
            1 <= l <= L || continue
            (side == 1 ? bb - 4 <= l < ba : bb < l <= ba + 4) || continue
            v = min(v, left() - own_open(b, side))
            v >= HALF_LOT && own_lo!(b, side == 1 ? :bid : :ask, l, v, vint)
        end
        ob = own_bounds(b)
    end
    for k in 0:(N-1)
        Tk = T0 + k * dt
        if pending !== nothing && ready <= Tk + 1e-9
            apply!(pending, k + 1); pending = nothing
        end
        if left() < HALF_LOT
            st.done = Tk - T0
            break
        end
        if pending === nothing && k < N - 1
            t0 = time()
            a = strategy(ExecInput(b, left(), N - k, side, seed * 100_000 + k))
            τ = time() - t0
            st.n += 1; st.tau += τ; τ > lat && (st.late += 1)
            lat == 0 ? apply!(a, k + 1) : (pending = a; ready = Tk + lat)
        end
        t1 = Tk + dt
        while i <= last(rows) && d.t[i] < t1
            if pending !== nothing && d.t[i] >= ready
                apply!(pending, k + 1); pending = nothing
            end
            if !ph[i] && goodrow(d, i)
                replay_row!(b, w, d, i, base, c_m, sy, ob, log, cx)
            end
            i < nrow && !(ph[i+1] && d.typ[i+1] == 2) && sync_snapshot!(b, d, i + 1, base, sy, cx)
            i += 1
        end
        ob = own_bounds(b)
    end
    st.passive = sum(x[4] for x in log.idx; init = 0.0)
    if left() >= HALF_LOT || left() > 1e-6
        r = left(); m = st.market
        for q in ownside(b, side), o in q; o.own && (o.vol = 0.0); end
        market!(b, w, side, r, c_t, st)
        rest = left(); st.closed = r; st.market = m
        if rest > 1e-9        # стакан кончился: край сетки с надбавкой
            side == 1 ? (w.A -= (b.C[end] + G_PEN + c_t) * rest) : (w.A += (b.C[1] - G_PEN - c_t) * rest)
            w.S = 0.0
        end
    end
    st.cost = side == 1 ? (-w.A - mid0 * Q) / Q : (mid0 * Q - w.A) / Q
    return st, mid0
end

# ---- Простые правила ----

# Рыночными частями поровну: каждые `every` периодов
twap(Q, N, every = 12) = inp -> begin
    k = N - inp.rem
    need = Q * min(1.0, (k ÷ every + 1) / (N / every)) - (Q - inp.left)
    ExecAction(Tuple{Int,Float64}[], Tuple{Int,Float64}[], k % every == 0 ? max(need, 0.0) : 0.0)
end
at_once(inp) = ExecAction(Tuple{Int,Float64}[], Tuple{Int,Float64}[], inp.left)

# Стоять на `off` шагов глубже лучшей цены всем остатком. Заявка, которая оказалась ближе к рынку, остаётся на месте.
# lag: если исполнено меньше равномерного графика больше чем на lag·Q, недостача покупается по рынку.
function peg(Q, N, off, lag)
    return function (inp)
        b, side = inp.b, inp.side
        bb, ba = best_ext_bid(b), best_ext_ask(b)
        post, cancel = Tuple{Int,Float64}[], Tuple{Int,Float64}[]
        (bb == 0 || ba > length(b.C)) && return ExecAction(post, cancel, 0.0)
        target = side == 1 ? bb - off : ba + off
        have = 0.0
        for (l, q) in enumerate(ownside(b, side))
            v = ownvol(q)
            v > 0 || continue
            (side == 1 ? l >= target : l <= target) ? (have += v) : push!(cancel, (l, Inf))
        end
        mo = 0.0
        if isfinite(lag)
            k = N - inp.rem + 1
            mo = max(0.0, Q * (k / N - lag) - (Q - inp.left))
        end
        inp.left - have >= HALF_LOT && push!(post, (target, inp.left - have))
        return ExecAction(post, cancel, mo)
    end
end

# Глубина зависит от перекоса стакана: imb = доля нашей стороны в объёме у лучших цен. Когда своя сторона тоньше порога, цена чаще идёт
# к нам навстречу, и заявка отступает на off2; иначе стоит на off1.
function peg_imb(Q, off1, off2, thr)
    near, far = peg(Q, 1, off1, Inf), peg(Q, 1, off2, Inf)
    return function (inp)
        _, _, b1, a1 = top_state(inp.b)
        own = (inp.side == 1 ? b1 : a1) / max(b1 + a1, 1.0)
        return own < thr ? far(inp) : near(inp)
    end
end
# Остаток поровну на m цен начиная с off шагов от лучшей. Каждый период заявки приводятся к этому виду; место в очереди теряет
# только то, что снято: на цене, где стоит меньше нужного, доставляется недостача, где больше — снимается лишнее.
function split_peg(m, off = 0)
    return function (inp)
        b, side = inp.b, inp.side
        bb, ba = best_ext_bid(b), best_ext_ask(b)
        post, cancel = Tuple{Int,Float64}[], Tuple{Int,Float64}[]
        (bb == 0 || ba > length(b.C)) && return ExecAction(post, cancel, 0.0)
        s = side == 1 ? -1 : 1; top = (side == 1 ? bb : ba) + s * off
        want = Dict{Int,Float64}(); part = floor(inp.left / m)
        for j in 0:(m-1); want[top+s*j] = j == 0 ? inp.left - (m - 1) * part : part; end
        for (l, q) in enumerate(ownside(b, side))
            v = ownvol(q)
            v > 0 || continue
            # заявка ближе к рынку, чем верхняя цена, засчитывается верхней
            k = (l - top) * s < 0 ? top : l
            w = get(want, k, 0.0)
            v > w + HALF_LOT && push!(cancel, (l, v - w))
            haskey(want, k) && (want[k] = max(w - v, 0.0))
        end
        for (l, x) in want; x >= HALF_LOT && push!(post, (l, x)); end
        return ExecAction(sort!(post), cancel, 0.0)
    end
end

# Глубина убывает с временем: от off0 в начале до 0, когда до срока остаётся доля z окна
peg_time(Q, N, off0, z) = inp -> peg(Q, N, clamp(ceil(Int, off0 * (inp.rem / N - z) / (1 - z)), 0, off0), Inf)(inp)

# ---- Функция ценности: во что обойдётся остаток q за n периодов, если дальше вести его простым правилом ----

struct Value
    n::Vector{Float64}       # сетка сроков, секунд
    q::Vector{Float64}       # сетка остатков, лоты
    slope::Matrix{Float64}   # [отрезок по q, срок]: затраты на лот от текущей середины в долях цены, не убывают по отрезкам
end
function slopes(V::Value, n)      # n — секунд до срока
    n <= V.n[1] && return V.slope[:, 1]
    n >= V.n[end] && return V.slope[:, end]
    j = searchsortedlast(V.n, n); u = (n - V.n[j]) / (V.n[j+1] - V.n[j])
    return (1 - u) .* V.slope[:, j] .+ u .* V.slope[:, j+1]
end

# ---- Модель: дерево и ЛП из fast_lp.jl с тремя отличиями: одна сторона, сумма заявок не больше остатка, цена остатка в листе ----

# Копия build_fast_lp не нужна: лист считает close_leaf!, и он заменён ниже. Если SEG пуст, лист прежний: закрыть остаток по рынку.
const SEG = Ref{Vector{Float64}}(Float64[])     # цена остатка за лот от середины листа, по отрезкам
const WID = Ref{Vector{Float64}}(Float64[])     # ширина отрезков, лоты

# Лист: остаток либо закрывается по рынку, либо откладывается по цене функции ценности. Второе — новые столбцы того же равенства.
function exec_leaf!(lp::SparseLP, position, lo, hi, d::NodeData, price, G, weight, fee)
    buy = lo < 0 ? 1e-6 - lo : 0.0
    sell = hi > 0 ? 1e-6 + hi : 0.0
    buy == 0 && sell == 0 && return
    la, lb = findfirst(>(0), d.E_ask), findlast(>(0), d.E_bid)
    mid = la === nothing ? price[lb] + TICK / 2 : lb === nothing ? price[la] - TICK / 2 : (price[la] + price[lb]) / 2
    row = copy(position)
    if buy > 0
        terms, covered = take_levels!(lp, 1, price, d.E_ask, buy, weight, fee)
        append!(row, terms)
        covered < buy && push!(row, Term(1.0, addcol!(lp, weight * (price[end] + G), Inf)))
        for (c, w) in zip(SEG[], WID[]); push!(row, Term(1.0, addcol!(lp, weight * (mid + c), w))); end
    end
    if sell > 0
        terms, covered = take_levels!(lp, 2, price, d.E_bid, sell, weight, fee)
        append!(row, (-1.0 * t for t in terms))
        covered < sell && push!(row, Term(-1.0, addcol!(lp, -weight * (price[1] - G), Inf)))
        for (c, w) in zip(SEG[], WID[]); push!(row, Term(-1.0, addcol!(lp, -weight * (mid - c), w))); end
    end
    addrow!(lp, row, 0.0, 0.0)
    return
end
# Та же сборка ЛП, что в fast_lp.jl: берётся её исходный текст и заменяется один вызов — лист.
let src = read(joinpath(FC, "fast_lp.jl"), String)
    ex, _ = Meta.parse(src, first(findfirst("function build_fast_lp(", src)))
    text = string(ex)
    count("close_leaf!", text) == 1 && count("build_fast_lp", text) == 1 || error("fast_lp.jl изменился")
    eval(Meta.parse(replace(text, "build_fast_lp" => "build_exec_lp", "close_leaf!" => "exec_leaf!")))
end

function exec_lp(inst, nodes, data, Q, v0, S0, left, Δ, c_t, seg, wid; eps = POST_EPS)
    SEG[], WID[] = seg, wid
    lp, root = build_exec_lp(inst, nodes, data, Q, v0; S0, allow_mo = true, Rmax = left, persist = true, Δ, eps, c_close = c_t)
    cols = [c for c in vcat(vec(root.post), vec(root.keep)) if c > 0]
    isempty(cols) || addrow!(lp, [Term(1.0, c) for c in cols], -Inf, left)      # заявок не больше остатка
    x, _ = solve_lp(lp)
    return root_decision(x, root, true)
end

# V === nothing: близорукая модель, через H периодов остаток закрывается по рынку
function model(pool::FlowPool, V, Qtot; B = 12, H = 2, layers = 4, W = 12, Dq = 4)     # период дерева — длина окна пула, она же период решений
    return function (inp::ExecInput)
        b, side = inp.b, inp.side
        L = length(b.C); bb, ba = best_ext_bid(b), best_ext_ask(b)
        none = ExecAction(Tuple{Int,Float64}[], Tuple{Int,Float64}[], 0.0)
        (bb == 0 || ba > L || inp.rem < 2) && return none
        lmin, lmax = max(1, bb - W), min(L, ba + W)
        root, v0 = tree_root_book(b, lmin, lmax)
        LT = lmax - lmin + 1; bbk, bak = bb - lmin + 1, ba - lmin + 1
        Q = side == 1 ? [(1, l) for l in max(1, bbk - Dq):(bak-1)] : [(2, l) for l in (bbk+1):min(LT, bak + Dq)]
        cancel = Tuple{Int,Float64}[]
        for (l, q) in enumerate(ownside(b, side))
            ownvol(q) > 1e-9 || continue
            k = l - lmin + 1
            if !(1 <= k <= LT) || !((side, k) in Q)
                push!(cancel, (l, Inf)); 1 <= k <= LT && (v0[side, k] = 0.0)
            end
        end
        depth = min(inp.rem, H)
        nodes, data = build_boot_tree(root, pool, depth, B; seed = inp.seed, conditional = true, cx = :prop)
        mid = (b.C[bb] + b.C[ba]) / 2
        left = inp.left; Δ = max(1.0, ceil(left / layers))
        n = inp.rem - depth
        seg, wid = V === nothing || n <= 0 ? (Float64[], Float64[]) : (slopes(V, n * pool.dt), [diff([0.0; V.q[1:end-1]]); 1e6])      # последний отрезок не ограничен
        c_m, c_t = FEE_M * mid + EDGE, FEE_T * mid - EDGE
        inst = Instance(root.C, Float64[], Float64[], c_m, G_PEN + c_t, left)
        pL, pC, pR = exec_lp(inst, nodes, data, Q, v0, side == 1 ? -left : left, left, Δ, c_t, seg .* mid, wid)
        post = Tuple{Int,Float64}[]
        for (q, (_, k)) in enumerate(Q)
            l = k + lmin - 1
            round(pL[q]) >= 1 && push!(post, (l, round(pL[q])))
            pC[q] > 1e-6 && push!(cancel, (l, pC[q]))
        end
        return ExecAction(post, cancel, side == 1 ? pR[1] : pR[2])
    end
end
