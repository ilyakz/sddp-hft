# Решения для одной заявки. y[s] — min(дошедший объём, предел 1), q[s] — затраты на единицу исполнения (минус — прибыль), сценарии равновероятны.
# Объём измеряется в пределах заявки: v от 0 до 1. Из равноценных решений берётся меньшее.
struct Dec; v::Float64; promise::Float64; end               # promise — обещанные затраты (минус прибыль)
mutable struct Work; o::Vector{Int}; Y::Vector{Float64}; Q::Vector{Float64}; end
Work() = Work(Int[], Float64[], Float64[])
ftrue(y, q, v) = sum(q[s] * min(v, y[s]) for s in eachindex(y); init = 0.0) / max(length(y), 1)
gref(y, q, v) = sum(min(q[s], 0.0) * min(v, y[s]) for s in eachindex(y); init = 0.0) / max(length(y), 1)
function decide_all(y, q, w::Work)
    n = length(y); n == 0 && return (Dec(0, 0), Dec(0, 0), Dec(0, 0), Dec(0, 0))
    resize!(w.o, n); sortperm!(w.o, y); xm = y[w.o[n]]; xm <= 0 && return (Dec(0, 0), Dec(0, 0), Dec(0, 0), Dec(0, 0))
    vr = 0.0; gr = 0.0; one = 0.0; pos = 0.0; tot = 0.0; neg = 0.0
    @inbounds for s in 1:n
        q[s] < 0 && y[s] > 0 && (vr = max(vr, y[s]); gr += q[s] * y[s])
        q[s] < 0 && (neg += q[s])
        q[s] > 0 && (pos += q[s] * y[s]); one += q[s] * y[s]; tot += q[s]
    end
    # точный минимум и минимум с одной строкой: обе функции кусочно-линейны, изломы в y
    bf = 0.0; vf = 0.0; bh = 0.0; vh = 0.0; c1 = 0.0; c2 = tot; d1 = 0.0; d2 = neg
    @inbounds for j in 1:n
        s = w.o[j]; b = y[s]; c1 += q[s] * b; c2 -= q[s]; if q[s] < 0; d1 += q[s] * b; d2 -= q[s]; end
        (j < n && y[w.o[j+1]] == b) && continue
        f = c1 + b * c2; f < bf - 1e-12 && (bf = f; vf = b)
        h = d1 + b * d2 + b / xm * pos; h < bh - 1e-12 && (bh = h; vh = b)
    end
    return (Dec(vr, gr / n), Dec(vh, bh / n), one < -1e-12 ? Dec(1.0, one / n) : Dec(0, 0), Dec(vf, bf / n))     # отказ, строка, один слой, слои = точное
end
