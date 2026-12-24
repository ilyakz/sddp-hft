/-
  Утверждение 3. «Исправленный» кат проходит выше настоящей функции затрат.
  Диссертация: раздел razd:32, теорема th:penalty (пункт 3 в общем виде; пункты 1 и 2 для
  основного примера) и последний абзац раздела: p = 1/4, h = 4, штрафы 4, 8, 12.
  Статья: утверждение st:pen и абзац после него, правая часть рисунка fig:f.
  Решение задачи линейного программирования не берётся как данное: его оптимальность
  при каждом v ≥ 0 доказана здесь.
-/
import Common
import T1_Nonconvex

namespace Diplom.T3

/-- Объёмы сделок двух рыночных ордеров на продажу. В узле a (вероятность 1/4, ордер 45)
    и в узле b (вероятность 3/4, ордер 15) ордер исполняется о внешнюю заявку по 99
    (`1`), собственную заявку по 99 (`2`) и внешнюю заявку по 97 (`3`). -/
structure Fills where
  a1 : Rat
  a2 : Rat
  a3 : Rat
  b1 : Rat
  b2 : Rat
  b3 : Rat

/-- Ограничения задачи со штрафами при объёме собственной заявки `v`: ордера исполнены
    полностью, объёмы сделок не больше объёмов заявок (5, `v`, 100). -/
def Feasible (v : Rat) (F : Fills) : Prop :=
  F.a1 + F.a2 + F.a3 = 45 ∧ F.b1 + F.b2 + F.b3 = 15 ∧
  0 ≤ F.a1 ∧ F.a1 ≤ 5 ∧ 0 ≤ F.a2 ∧ F.a2 ≤ v ∧ 0 ≤ F.a3 ∧ F.a3 ≤ 100 ∧
  0 ≤ F.b1 ∧ F.b1 ≤ 5 ∧ 0 ≤ F.b2 ∧ F.b2 ≤ v ∧ 0 ≤ F.b3 ∧ F.b3 ≤ 100

/-- Штраф `Σ H F` под знаком среднего, `H = h, 2h, 3h` при `h = 4`. -/
def penalty (F : Fills) : Rat :=
  1/4 * (4 * F.a1 + 8 * F.a2 + 12 * F.a3) + 3/4 * (4 * F.b1 + 8 * F.b2 + 12 * F.b3)

/-- Настоящие затраты сделок собственной заявки: `q_a = -1`, `q_b = 3`. -/
def trade (F : Fills) : Rat := 1/4 * (T1.qa * F.a2) + 3/4 * (T1.qb * F.b2)

/-- Целевая функция задачи со штрафами. -/
def cost (F : Fills) : Rat := penalty F + trade F

/-- Значение задачи со штрафами `Φ(v)` в явном виде. -/
def Phi (v : Rat) : Rat := 230 - 5/4 * min v 40 - 3/4 * min v 10

/-- Величина штрафа `P(v)` в решении. -/
def P (v : Rat) : Rat := 230 - min v 40 - 3 * min v 10

/-- Функция `Phi` действительно есть наименьшее значение задачи со штрафами при каждом
    `v ≥ 0`. Нижняя оценка есть двойственность: целевая функция складывается из ограничений
    с множителями. Множитель равенства в узле `s` равен 12 при `v < x_s` и `8 + q_s`
    (7 в узле a, 11 в узле b) при `v ≥ x_s`. Подбор множителей выполняет `grind`,
    получившееся доказательство проверяет ядро. -/
theorem Phi_is_optimum (v : Rat) (hv : 0 ≤ v) : IsMinOf (Feasible v) cost (Phi v) := by
  obtain ⟨-, -, h3, h4⟩ := T1.example_data
  constructor
  · refine ⟨⟨5, min v 40, 40 - min v 40, 5, min v 10, 10 - min v 10⟩, ?_, ?_⟩
    · simp only [Feasible]; grind
    · simp only [cost, penalty, trade, Phi, h3, h4]; grind
  · rintro ⟨a1, a2, a3, b1, b2, b3⟩ hF
    simp only [Feasible] at hF
    simp only [cost, penalty, trade, Phi, h3, h4]
    grind

/-- Пункт 1 th:penalty в основном примере: в любом решении задачи со штрафами очередь
    соблюдена, собственная заявка исполнена на `min(v, x_s)`, штраф равен `P(v)`,
    и `Φ(v) = f_{1/4}(v) + P(v)`. -/
theorem penalty_keeps_queue (v : Rat) (F : Fills)
    (hF : Feasible v F) (hopt : cost F = Phi v) :
    F.a1 = 5 ∧ F.b1 = 5 ∧ F.a2 = min v T1.xa ∧ F.b2 = min v T1.xb ∧
    penalty F = P v ∧ Phi v = T1.f (1/4) v + P v := by
  obtain ⟨h1, h2, h3, h4⟩ := T1.example_data
  obtain ⟨a1, a2, a3, b1, b2, b3⟩ := F
  simp only [Feasible] at hF
  simp only [cost, penalty, trade, Phi, h3, h4] at hopt
  have e1 : a1 = 5 := by grind
  have e2 : b1 = 5 := by grind
  have e3 : a2 = min v 40 := by grind
  have e4 : b2 = min v 10 := by grind
  have e5 : Phi v = T1.f (1/4) v + P v := by
    rw [T1.f_formula]; simp only [Phi, P]; grind
  refine ⟨e1, e2, by rw [h1]; exact e3, by rw [h2]; exact e4, ?_, e5⟩
  simp only [penalty, P]
  grind

/-- Пункт 2 th:penalty в основном примере: `Φ` строго убывает до `v = 40`, поэтому
    наименьшее на `[0,50]` значение `Φ` достигается только при `v ≥ 40`, где настоящие
    затраты равны `12,5`, тогда как `f_{1/4}(0) = 0`. -/
theorem penalty_choice :
    (∀ v w : Rat, 0 ≤ v → v < w → w ≤ 40 → Phi w < Phi v) ∧
    (∀ v : Rat, 0 ≤ v → v ≤ 50 → (∀ w : Rat, 0 ≤ w → w ≤ 50 → Phi v ≤ Phi w) →
      40 ≤ v ∧ T1.f (1/4) v = 25/2) ∧
    T1.f (1/4) 0 = 0 := by
  refine ⟨?_, ?_, by decide +kernel⟩
  · intro v w _ _ _
    simp only [Phi]
    grind
  · intro v h0 h1 h
    have a := h 40 (by decide +kernel) (by decide +kernel)
    simp only [Phi] at a
    have b : 40 ≤ v := by grind
    refine ⟨b, ?_⟩
    rw [T1.f_formula]
    grind

/-- `π` есть субградиент функции `Φ` в точке `v*` на отрезке `[0, V]`. -/
def IsSubgrad (Φ : Rat → Rat) (V vs π : Rat) : Prop :=
  ∀ v : Rat, 0 ≤ v → v ≤ V → Φ vs + π * (v - vs) ≤ Φ v

/-- Исправленный кат `f(v*) + π(v - v*)`: свободный член исправлен, наклон прежний. -/
def corrCut (f : Rat → Rat) (vs π v : Rat) : Rat := f vs + π * (v - vs)

/-- Теорема th:penalty, пункт 3, в общем виде. Пусть `Φ` не возрастает на `[0,V]`,
    `0 ≤ v* < V` и `π` есть субградиент `Φ` в точке `v*`. Тогда `π ≤ 0`; исправленный кат
    при всех `v ≤ v*` не меньше `f(v*)`; если `f(v) < f(v*)` при некотором `v < v*`,
    то в этой точке кат выше `f`.
    Отличие от текста: `f` и `Φ` произвольные, невозрастание `Φ` взято условием (в тексте
    оно следует из пункта 2 той же теоремы); выпуклость `Φ` не понадобилась. -/
theorem corrected_cut_general (Φ f : Rat → Rat) (V vs π : Rat)
    (hmono : ∀ v w : Rat, 0 ≤ v → v ≤ w → w ≤ V → Φ w ≤ Φ v)
    (h0 : 0 ≤ vs) (h1 : vs < V) (hπ : IsSubgrad Φ V vs π) :
    π ≤ 0 ∧ (∀ v : Rat, v ≤ vs → f vs ≤ corrCut f vs π v) ∧
    (∀ v : Rat, v < vs → f v < f vs → f v < corrCut f vs π v) := by
  have a := hπ V (by grind) Rat.le_refl
  have b := hmono vs V h0 (Rat.le_of_lt h1) Rat.le_refl
  have hp : π ≤ 0 := by
    apply Rat.not_lt.mp
    intro hpos
    have := Rat.mul_pos hpos (b := V - vs) (by grind)
    grind
  have key : ∀ v : Rat, v ≤ vs → f vs ≤ corrCut f vs π v := by
    intro v hv
    have := Rat.mul_nonneg (a := -π) (b := vs - v) (by grind) (by grind)
    simp only [corrCut]
    grind
  refine ⟨hp, key, ?_⟩
  intro v hv hlt
  have := key v (Rat.le_of_lt hv)
  grind

/-- Последний абзац раздела razd:32. В точке `v* = 5` единственный субградиент равен `-2`,
    `f_{1/4}(5) = 10`, и исправленный кат в нуле равен 20 при `f_{1/4}(0) = 0`.
    Кат выше настоящей функции при всех `v` из `[0,5)`, а не только в нуле. -/
theorem corrected_cut_example (π : Rat) :
    (IsSubgrad Phi 50 5 π ↔ π = -2) ∧
    T1.f (1/4) 5 = 10 ∧
    corrCut (T1.f (1/4)) 5 (-2) 0 = 20 ∧ T1.f (1/4) 0 = 0 ∧
    (∀ v : Rat, 0 ≤ v → v < 5 → T1.f (1/4) v < corrCut (T1.f (1/4)) 5 (-2) v) := by
  refine ⟨⟨?_, ?_⟩, by decide +kernel, by decide +kernel, by decide +kernel, ?_⟩
  · intro h
    have a := h 4 (by decide +kernel) (by decide +kernel)
    have b := h 6 (by decide +kernel) (by decide +kernel)
    simp only [Phi] at a b
    grind
  · intro h v h0 h1
    subst h
    simp only [Phi]
    grind
  · intro v h0 h1
    have e : T1.f (1/4) 5 = 10 := by decide +kernel
    simp only [corrCut, e]
    rw [T1.f_formula]
    grind

/-- Кат в точке `v* = 40` при любом допустимом наклоне даёт в нуле не меньше `12,5`. -/
theorem cut_at_40 (π : Rat) (h : IsSubgrad Phi 50 40 π) :
    25/2 ≤ corrCut (T1.f (1/4)) 40 π 0 := by
  have e : T1.f (1/4) 40 = 25/2 := by decide +kernel
  have g := (corrected_cut_general Phi (T1.f (1/4)) 50 40 π
    (by intro v w _ _ _; simp only [Phi]; grind) (by decide +kernel) (by decide +kernel) h).2.1
    0 (by decide +kernel)
  rw [e] at g
  exact g

/-- «Нижняя оценка» 12,5. Пусть `C` есть любое семейство исправленных катов (точка `v*`,
    наклон `π`), построенных на `[0,V]`, `V ≥ 50`, и среди них есть кат из точки `v* > 40`,
    `v* < V`. Тогда верхняя грань катов при каждом `v` не меньше `12,5`, а в точке 50
    ни один кат не больше `12,5`. Значит, наименьшее на `[0,50]` значение верхней грани
    катов равно ровно `12,5`, хотя `v = 0` допустимо с затратами 0.
    Уточнение к тексту: одного ката из `v* = 40` для этого мало, если его наклон отрицателен
    (см. `cut_at_40_slope`); нужна пробная точка правее 40. -/
theorem false_lower_bound (V : Rat) (hV : 50 ≤ V) (C : Rat → Rat → Prop)
    (hC : ∀ vs π, C vs π → 0 ≤ vs ∧ IsSubgrad Phi V vs π)
    (hex : ∃ vs π, C vs π ∧ 40 < vs ∧ vs < V) :
    (∀ v : Rat, ∃ vs π, C vs π ∧ 25/2 ≤ corrCut (T1.f (1/4)) vs π v) ∧
    (∀ vs π, C vs π → corrCut (T1.f (1/4)) vs π 50 ≤ 25/2) ∧
    T1.f (1/4) 0 = 0 := by
  refine ⟨?_, ?_, by decide +kernel⟩
  · intro v
    obtain ⟨vs, π, hc, h1, h2⟩ := hex
    refine ⟨vs, π, hc, ?_⟩
    have hs := (hC vs π hc).2
    have a := hs 40 (by decide +kernel) (by grind)
    have b := hs V (by grind) Rat.le_refl
    simp only [Phi] at a b
    have a' : π * (vs - 40) ≥ 0 := by grind
    have b' : π * (V - vs) ≤ 0 := by grind
    have hz : π = 0 := by
      apply Rat.le_antisymm
      · apply Rat.not_lt.mp
        intro hp
        have := Rat.mul_pos hp (b := V - vs) (by grind)
        grind
      · apply Rat.not_lt.mp
        intro hp
        have := Rat.mul_pos (a := -π) (b := vs - 40) (by grind) (by grind)
        grind
    subst hz
    simp only [corrCut]
    rw [T1.f_formula]
    grind
  · intro vs π hc
    obtain ⟨h0, hs⟩ := hC vs π hc
    have a := hs 50 (by decide +kernel) hV
    simp only [Phi] at a
    simp only [corrCut]
    rw [T1.f_formula]
    grind

/-- Наклон `-5/4` допустим в точке 40, и такой кат в точке 50 равен 0. Поэтому, пока нет
    пробных точек правее 40, «нижняя оценка» может быть меньше `12,5`. -/
theorem cut_at_40_slope :
    IsSubgrad Phi 50 40 (-5/4) ∧ corrCut (T1.f (1/4)) 40 (-5/4) 50 = 0 := by
  constructor
  · intro v h0 h1
    simp only [Phi]
    grind
  · decide +kernel

end Diplom.T3

#print axioms Diplom.T3.Phi_is_optimum
#print axioms Diplom.T3.penalty_keeps_queue
#print axioms Diplom.T3.penalty_choice
#print axioms Diplom.T3.corrected_cut_general
#print axioms Diplom.T3.corrected_cut_example
#print axioms Diplom.T3.cut_at_40
#print axioms Diplom.T3.false_lower_bound
#print axioms Diplom.T3.cut_at_40_slope
