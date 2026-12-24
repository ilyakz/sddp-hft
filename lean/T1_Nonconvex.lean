/-
  Утверждение 1. Невыпуклость точной функции затрат и предел точности катов.
  Диссертация: раздел razd:32, основной пример, формула (eq:nt_example),
  таблица tab:nt_example, теорема th:nonconvex. Статья: формула (eq:ex) и абзац после неё.
-/
import Common

namespace Diplom.T1

/-! Данные основного примера. Цена собственной заявки 99, комиссия 1/2. -/

/-- Узел a: рыночный ордер 45, впереди внешняя заявка 5. -/
def xa : Rat := 45 - 5
/-- Узел b: рыночный ордер 15, впереди внешняя заявка 5. -/
def xb : Rat := 15 - 5
/-- Узел a: купили по 99, продали по 101; затраты на единицу. -/
def qa : Rat := (99 + 1/2) - (101 - 1/2)
/-- Узел b: купили по 99, продали по 97; затраты на единицу. -/
def qb : Rat := (99 + 1/2) - (97 - 1/2)

/-- Ожидаемые затраты как функция объёма собственной заявки, формула (eq:nt_f)
    для двух узлов с вероятностями `p` и `1 - p`. -/
def f (p v : Rat) : Rat := p * qa * min v xa + (1 - p) * qb * min v xb

/-- Числа примера: `x_a = 40`, `x_b = 10`, `q_a = -1`, `q_b = 3`. -/
theorem example_data : xa = 40 ∧ xb = 10 ∧ qa = -1 ∧ qb = 3 := by decide +kernel

/-- Формула (eq:nt_example): `f_p(v) = -p·min(v,40) + 3(1-p)·min(v,10)`. -/
theorem f_formula (p v : Rat) : f p v = -p * min v 40 + 3 * (1 - p) * min v 10 := by
  obtain ⟨h1, h2, h3, h4⟩ := example_data
  simp only [f, h1, h2, h3, h4]
  grind

/-- Таблица tab:nt_example целиком. -/
theorem example_table :
    (f (1/2) 0 = 0 ∧ f (1/2) 10 = 10 ∧ f (1/2) 30 = 0 ∧ f (1/2) 40 = -5 ∧ f (1/2) 50 = -5) ∧
    (f (1/4) 0 = 0 ∧ f (1/4) 10 = 20 ∧ f (1/4) 30 = 15 ∧ f (1/4) 40 = 25/2 ∧
      f (1/4) 50 = 25/2) := by
  decide +kernel

/-- Выпуклость функции на отрезке `[0, V]` (обычное определение, рациональные точки). -/
def ConvexOn (V : Rat) (ψ : Rat → Rat) : Prop :=
  ∀ x y t : Rat, 0 ≤ x → x ≤ V → 0 ≤ y → y ≤ V → 0 ≤ t → t ≤ 1 →
    ψ (t * x + (1 - t) * y) ≤ t * ψ x + (1 - t) * ψ y

/-- `ψ` не превосходит `g` на отрезке `[0, V]`. -/
def Minorant (V : Rat) (ψ g : Rat → Rat) : Prop :=
  ∀ v : Rat, 0 ≤ v → v ≤ V → ψ v ≤ g v

/-- Доказательство th:nonconvex, главная оценка; в статье: «любая выпуклая оценка снизу
    в точке 10 не больше -1,25».
    Утверждается: всякая функция, выпуклая на `[0,50]` и не превосходящая `f_{1/2}`,
    в точке 10 не больше `-5/4`.
    Отличие от текста: точки и значения рациональные, а не вещественные. -/
theorem convex_minorant_bound (ψ : Rat → Rat) (hc : ConvexOn 50 ψ)
    (hm : Minorant 50 ψ (f (1/2))) : ψ 10 ≤ -5/4 := by
  have h := hc 0 40 (3/4) (by decide +kernel) (by decide +kernel) (by decide +kernel)
    (by decide +kernel) (by decide +kernel) (by decide +kernel)
  have e : (3/4 : Rat) * 0 + (1 - 3/4) * 40 = 10 := by decide +kernel
  rw [e] at h
  have h0 := hm 0 (by decide +kernel) (by decide +kernel)
  have h4 := hm 40 (by decide +kernel) (by decide +kernel)
  have e0 : f (1/2) 0 = 0 := by decide +kernel
  have e4 : f (1/2) 40 = -5 := by decide +kernel
  grind

/-- Теорема th:nonconvex, первая часть: точная функция затрат основного примера
    (`p = 1/2`) не выпукла на `[0,50]`.
    Отличие от текста: равенство `Q_m = f_p(v)`, выведенное в тексте из правил стакана,
    здесь не доказывается; проверяется невыпуклость самой `f_{1/2}`. -/
theorem f_not_convex : ¬ ConvexOn 50 (f (1/2)) := by
  intro hc
  have h := convex_minorant_bound (f (1/2)) hc (fun _ _ _ => Rat.le_refl)
  revert h
  decide +kernel

/-- Теорема th:nonconvex, вторая часть, для одного ката.
    Для ЛЮБЫХ `a`, `b`: если `a + b·v ≤ f_{1/2}(v)` при всех `v` из `[0,50]`,
    то `a + b·10 ≤ -5/4`, хотя `f_{1/2}(10) = 10`; разрыв не меньше `45/4 = 11,25`.
    Отличие от текста: `a`, `b` рациональные. В доказательстве используются только точки
    0 и 40, поэтому для вещественных коэффициентов рассуждение то же. -/
theorem affine_minorant_bound (a b : Rat)
    (hm : ∀ v : Rat, 0 ≤ v → v ≤ 50 → a + b * v ≤ f (1/2) v) :
    a + b * 10 ≤ -5/4 ∧ f (1/2) 10 = 10 ∧ 45/4 ≤ f (1/2) 10 - (a + b * 10) := by
  have h0 := hm 0 (by decide +kernel) (by decide +kernel)
  have h4 := hm 40 (by decide +kernel) (by decide +kernel)
  have e0 : f (1/2) 0 = 0 := by decide +kernel
  have e4 : f (1/2) 40 = -5 := by decide +kernel
  have e1 : f (1/2) 10 = 10 := by decide +kernel
  grind

/-- Теорема th:nonconvex, вторая часть, для любого семейства катов, конечного или
    бесконечного. Семейство задано индексами `ι`; `M` есть верхняя грань его значений
    в точке 10, то есть наименьшее из чисел, которые не меньше всех этих значений.
    Тогда `M ≤ f_{1/2}(10) - 11,25`.
    Отличие от текста: существование верхней грани предполагается, поскольку в `Rat`
    она может не существовать. Условие «`M` наименьшая» записано через `hsup`. -/
theorem cut_family_bound {ι : Type} (a b : ι → Rat)
    (hm : ∀ i, ∀ v : Rat, 0 ≤ v → v ≤ 50 → a i + b i * v ≤ f (1/2) v)
    (M : Rat) (hsup : ∀ B : Rat, (∀ i, a i + b i * 10 ≤ B) → M ≤ B) :
    M ≤ f (1/2) 10 - 45/4 := by
  apply hsup
  intro i
  have h := affine_minorant_bound (a i) (b i) (hm i)
  grind

/-- Оценка точная: прямая `-v/8` является минорантой и в точке 10 равна `-5/4`.
    Этим же проверено, что условие предыдущих теорем выполнимо. -/
theorem affine_bound_attained :
    (∀ v : Rat, 0 ≤ v → v ≤ 50 → 0 + (-1/8) * v ≤ f (1/2) v) ∧
    (0 : Rat) + (-1/8) * 10 = -5/4 := by
  constructor
  · intro v h0 h1
    rw [f_formula]
    grind
  · decide +kernel

/-- Абзац после th:nonconvex: при ограничении `v ≤ 25` наименьшее значение `f_{1/2}`
    равно 0 и достигается только при `v = 0`; любой кат, верный на `[0,50]`, в точке 25
    не больше `-25/8`, а настоящие затраты там равны `5/2`. -/
theorem restricted_example :
    (∀ v : Rat, 0 ≤ v → v ≤ 25 → 0 ≤ f (1/2) v ∧ (f (1/2) v = 0 → v = 0)) ∧
    (∀ a b : Rat, (∀ v : Rat, 0 ≤ v → v ≤ 50 → a + b * v ≤ f (1/2) v) →
      a + b * 25 ≤ -25/8) ∧
    f (1/2) 25 = 5/2 := by
  refine ⟨?_, ?_, by decide +kernel⟩
  · intro v h0 h1
    rw [f_formula]
    grind
  · intro a b hm
    have h0 := hm 0 (by decide +kernel) (by decide +kernel)
    have h4 := hm 40 (by decide +kernel) (by decide +kernel)
    have e0 : f (1/2) 0 = 0 := by decide +kernel
    have e4 : f (1/2) 40 = -5 := by decide +kernel
    grind

end Diplom.T1

#print axioms Diplom.T1.f_formula
#print axioms Diplom.T1.example_table
#print axioms Diplom.T1.convex_minorant_bound
#print axioms Diplom.T1.f_not_convex
#print axioms Diplom.T1.affine_minorant_bound
#print axioms Diplom.T1.cut_family_bound
#print axioms Diplom.T1.affine_bound_attained
#print axioms Diplom.T1.restricted_example
