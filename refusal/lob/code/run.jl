# Проигрывание дня: решения по прошлым окнам того же дня, результат — принудительное исполнение в следующем окне.
# Строки: день, час, окно, правило, закрытие, комиссия, модель, суммы.
include("models.jl"); using Printf, Statistics
const STEP_S = 10; const HS = (1, 3, 6); const NLV = 5; const NCOL = 8 + 2NLV * 8; const KK = 8640
const FEES = ((0.0, 0.0), (2.0, 5.5), (-0.5, 3.0), (-2.5, 7.5)); const NM = 5       # пассивная и рыночная комиссия, б.п.
load_win(ex, sym, day) = (M = Matrix{Float32}(undef, KK, NCOL); open(io -> read!(io, M), `gzip -dc ../data/win/$(ex)_$(sym)_$day.bin.gz`); Float64.(M))
# затраты на единицу для заявки c окна k: закрытие по середине (cl = 1) или по встречной цене (cl = 2)
function cost(M, k, c, h, cl, mk, tk)
    P = M[k, 8+8(c-1)+1]; b = M[k, 2+2h-1]; a = M[k, 2+2h]
    c <= NLV ? (cl == 1 ? P - (a + b) / 2 + mk : P - b + mk + tk) : (cl == 1 ? (a + b) / 2 - P + mk : a - P + mk + tk)
end
xval(M, k, c, h, rule) = (z = 8 + 8(c - 1); rule == 1 && M[k, z+5+h] > 0 ? Inf : M[k, z+2+h])      # правило А: пробой исполняет всё
good(M, k, c, h) = !isnan(M[k, 8+8(c-1)+2+h]) && !isnan(M[k, 2+2h]) && !isnan(M[k, 2+2h-1]) && !isnan(M[k, 8+8(c-1)+1])
function run_day(M, h, rule, cl, fee, N; shift = 0, gap = 0, vmul = 1.0, every = 1)
    H = HS[h]; mk, tk = FEES[fee]; R = zeros(24, NM, 6); cnt = zeros(Int, 24); w = Work(); y = Float64[]; q = Float64[]; W = 0.0
    # столбцы R: прибыль, поставлено, исполнено, обещание, цена опциона C, затраты того же решения на сценариях
    for k in 361:H*every:KK-H
        hr = (k - 1) ÷ 360 + 1; last = k - H - 1 - gap      # последнее окно, закончившееся до решения; gap — добавочная давность, шагов по 10 с
        if (k - 361) % 360 < H * every       # предел заявки — медиана положительного объёма, дошедшего до лучшей цены за прошлый час (правило Б)
            z = [M[j, 8+8(c-1)+2+h] for j in max(1, last - 359):last for c in (1, NLV + 1) if good(M, j, c, h) && M[j, 8+8(c-1)+2+h] > 0]; length(z) >= 10 && (W = vmul * median(z))
        end
        W > 0 || continue
        any(good(M, k, c, h) for c in 1:2NLV) || continue
        cnt[hr] += 1
        for c in 1:2NLV
            good(M, k, c, h) || continue
            empty!(y); empty!(q); j = last
            while j >= 1 && length(y) < N
                if good(M, j, c, h); push!(y, min(xval(M, j, c, h, rule) / W, 1.0)); push!(q, cost(M, j, c, h, cl, mk, tk)); end; j -= 1
            end
            length(y) >= N ÷ 2 || continue
            if shift > 0; q = circshift(q, shift); end      # контроль: связь между объёмом и ходом цены разорвана
            D = decide_all(y, q, w); xr = min(xval(M, k, c, h, rule) / W, 1.0); qr = cost(M, k, c, h, cl, mk, tk)
            for (m, d) in enumerate((D..., Dec(1.0, NaN)))        # пятая — всегда стоять полным объёмом
                d.v > 0 || continue
                F = min(d.v, xr); R[hr, m, 1] -= qr * F; R[hr, m, 2] += d.v; R[hr, m, 3] += F
                ft = ftrue(y, q, d.v); R[hr, m, 4] -= m == 5 ? ft : d.promise; R[hr, m, 5] += ft - gref(y, q, d.v); R[hr, m, 6] -= ft
            end
        end
    end
    return R, cnt
end
const NAMES = ("отказ", "строка", "слой", "изломы", "всегда")
function emit(io, ex, sym, day, h, rule, cl, fee, N, vmul, R, cnt)
    for hr in 1:24, m in 1:NM
        cnt[hr] > 0 || continue
        println(io, join((ex * "_" * sym, day, hr - 1, (10, 30, 60)[h], rule == 1 ? "А" : "Б", cl == 1 ? "середина" : "рынок", FEES[fee][1], N, vmul, NAMES[m], cnt[hr], (round(R[hr, m, z]; digits = 5) for z in 1:6)...), ","))
    end
end
const HEAD = "inst,day,hour,H,rule,close,fee,N,vmul,model,windows,profit,posted,filled,promise,option,replay"
