# Пул окон потока по произвольной части дня. FlowPool в real_data.jl строится только по калибровке RTS (до 14:00);
# здесь то же содержание пула без этого предела — для обучающего дня BTC — и с исключением отрезков времени.
# Совпадение с FlowPool на 10:00–14:00 RTS проверяет test_pools (запуск: julia pools.jl).
# За то, чтобы в пул не попали проверочные данные, отвечает вызывающий: какие строки загружены в d, те и доступны.
isdefined(@__MODULE__, :FlowPool) || include("real_data.jl")

# Окна [tw, tw + dt) с шагом stride внутри [t0, t1). exclude — отрезки (a, b): окно, которое пересекает хотя бы один из них,
# в пул не входит, а его строки не влияют и на медианы touch_med и deep_fill.
# По умолчанию берутся все целые отрезки сетки dt, полностью покрытые записью.
function full_day_pool(d::RawData, dt; t0 = dt * ceil(d.t[1] / dt), t1 = dt * floor(d.t[end] / dt), stride = dt, exclude = ())
    ph = phantom_mask(d)
    clean(i) = goodrow(d, i) && !(ph[i] && d.typ[i] == 2)
    tmed, fill = pool_medians(d, t0, t1, exclude)

    ev = RelEvent[]
    ranges = UnitRange{Int}[]
    start = Float64[]
    spread = Int16[]
    bids = Float32[]
    asks = Float32[]
    tw = Float64(t0)
    while tw + dt <= t1 + 1e-9
        if !any(e -> tw < e[2] && tw + dt > e[1], exclude)
            rows = rows_between(d, tw, tw + dt)
            k0 = something(findfirst(clean, rows), 0)
            if k0 > 0
                i0 = rows[k0]
                a = length(ev) + 1
                for i in i0:last(rows)
                    (ph[i] || !goodrow(d, i)) && continue
                    e = rel_event(d, i, d.bb[i0])
                    e === nothing || push!(ev, e)
                end
                push!(ranges, a:length(ev))
                push!(start, tw)
                push!(spread, Int16((d.ba[i0] - d.bb[i0]) ÷ TICK))
                append!(bids, d.depth[1:2:9, i0])
                append!(asks, d.depth[2:2:10, i0])
            end
        end
        tw += stride
    end
    bid0, ask0 = reshape(bids, 5, :), reshape(asks, 5, :)
    strata, bysp = window_groups(spread, bid0, ask0, tmed)
    return FlowPool(Float64(dt), ev, ranges, start, spread, bid0, ask0, strata, bysp, fill, tmed, Float64(t0), Float64(t1))
end

# Медианы объёма у лучших цен (бид + аск) и объёма пятого уровня по строкам [t0, t1) вне отрезков exclude
function pool_medians(d::RawData, t0, t1, exclude)
    touch = Int32[]
    deep = Int32[]
    from = t0
    for (a, b) in [sort(collect(exclude)); (t1, t1)]
        for i in rows_between(d, from, min(a, t1))
            goodrow(d, i) && push!(touch, d.depth[1, i] + d.depth[2, i])
            push!(deep, d.depth[9, i], d.depth[10, i])
        end
        from = max(from, b)
    end
    med(x) = Float64(partialsort!(x, length(x) ÷ 2 + 1))
    return med(touch), med(deep)
end

# Номера окон по признакам начала: (спред, дисбаланс, глубина) и только спред
function window_groups(spread, bid0, ask0, tmed)
    strata = Dict{Tuple{Int,Int,Int},Vector{Int}}()
    bysp = Dict{Int,Vector{Int}}()
    for w in eachindex(spread)
        sp, b1, a1 = spread_bucket(spread[w]), Int(bid0[1, w]), Int(ask0[1, w])
        push!(get!(strata, (sp, imb_bucket(imbalance(b1, a1)), touch_bucket(b1, a1, tmed)), Int[]), w)
        push!(get!(bysp, sp, Int[]), w)
    end
    return strata, bysp
end

# Тот же пул без окон, пересекающих [a, b). Окна именно удаляются с перенумерацией, а не вычёркиваются из групп: draw_window
# при малой группе берёт любое окно пула. Нужен, когда у каждого состояния свой запретный отрезок: события заново не собираются.
# d — лента, по которой построен pool.
function without_interval(pool::FlowPool, d::RawData, a, b)
    tmed, fill = pool_medians(d, pool.t0, pool.t1, [(a, b)])
    keep = findall(tw -> !(tw < b && tw + pool.dt > a), pool.start)
    spread, bid0, ask0 = pool.spread[keep], pool.bid0[:, keep], pool.ask0[:, keep]
    strata, bysp = window_groups(spread, bid0, ask0, tmed)
    return FlowPool(pool.dt, pool.ev, pool.ranges[keep], pool.start[keep], spread, bid0, ask0, strata, bysp,
        fill, tmed, pool.t0, pool.t1)
end

samepool(x::FlowPool, y::FlowPool) = all(f -> getfield(x, f) == getfield(y, f), fieldnames(FlowPool))
# То же содержание окон, когда события лежат в разных массивах
sameevents(x::FlowPool, y::FlowPool) = length(x.ranges) == length(y.ranges) &&
    all(w -> view(x.ev, x.ranges[w]) == view(y.ev, y.ranges[w]), eachindex(x.ranges))

function test_pools()
    d = load_calib()
    # Последний отрезок — с границами не на сетке и с окнами, которые перекрываются
    for dt in (1.0, 5.0), (a, z, stride) in ((T_OPEN, T_CALIB_END, dt), (T_OPEN, T_FIT_END, dt), (T_OPEN + 7.3, T_CALIB_END - 1000.1, 0.6dt))
        @assert samepool(FlowPool(d, a, z, dt; stride), full_day_pool(d, dt; t0 = a, t1 = z, stride))
    end
    # Исключение: оба способа дают одно и то же, запретный отрезок пуст, остальные окна на месте
    full = full_day_pool(d, 5.0; t0 = T_OPEN, t1 = T_CALIB_END)
    a, b = T_OPEN + 3601.0, T_OPEN + 3700.0
    x = full_day_pool(d, 5.0; t0 = T_OPEN, t1 = T_CALIB_END, exclude = [(a, b)])
    y = without_interval(full, d, a, b)
    @assert sameevents(x, y)
    @assert all(f -> getfield(x, f) == getfield(y, f), setdiff(fieldnames(FlowPool), (:ev, :ranges)))
    @assert !any(tw -> tw < b && tw + 5.0 > a, x.start)
    @assert length(full.ranges) - length(x.ranges) == count(tw -> tw < b && tw + 5.0 > a, full.start) == 20
    println("pools.jl: пул совпадает с FlowPool, исключение отрезка верно; окон $(length(full.ranges)) и $(length(x.ranges))")
end

abspath(PROGRAM_FILE) == @__FILE__() && test_pools()
