/-
  Утверждение 6. Когда право отказа безвредно, когда оно делает модель слепой и как выглядит
  самая тесная линейная замена min(v, x). Обозначения `fTrue`, `gRelax`, `Feasible` — из T2_Relax.
-/
import Common
import T1_Nonconvex
import T2_Relax

namespace Diplom.T6
open Diplom.T2

/-- Потеря от решения ослабленной модели не больше цены опциона в этом решении.
    `f` — настоящие затраты, `g ≤ f` — затраты ослабленной модели, `vR` — её решение, `v` — любое другое. -/
theorem loss_bound {α : Type} (S : α → Prop) (f g : α → Rat) (vR v : α)
    (hg : ∀ u, S u → g u ≤ f u) (hmin : ∀ u, S u → g vR ≤ g u) (hv : S v) :
    f vR - f v ≤ f vR - g vR := by
  have a := hmin v hv
  have b := hg v hv
  grind

/-- Слепота. Если есть сценарий `k` с положительной вероятностью, где сделка выгодна (`q k < 0`)
    и до заявки доходит больше `v`, то затраты ослабленной модели строго убывают от `v` к любому `v' > v`.
    Средняя цена сделки `Σ p q` в условие не входит. -/
theorem relax_strict_decr (n : Nat) (p q x : Nat → Rat) (v v' : Rat)
    (hp : ∀ s, s < n → 0 ≤ p s) (hvv : v < v')
    {k : Nat} (hk : k < n) (hpk : 0 < p k) (hqk : q k < 0) (hxk : v < x k) :
    gRelax n p q x v' < gRelax n p q x v := by
  have h : 0 < sumTo n (fun s => p s * (min (q s) 0 * min v (x s)) - p s * (min (q s) 0 * min v' (x s))) := by
    apply sumTo_pos (k := k) _ hk
    · have a : 0 < min v' (x k) - min v (x k) := by grind
      have b : min (q k) 0 = q k := by grind
      have c := Rat.mul_pos (a := -(q k)) (b := min v' (x k) - min v (x k)) (by grind) a
      have d := Rat.mul_pos hpk c
      simp only [b]
      grind
    · intro s hs
      have a : 0 ≤ min v' (x s) - min v (x s) := by grind
      have c := Rat.mul_nonneg (a := -(min (q s) 0)) (b := min v' (x s) - min v (x s)) (by grind) a
      have d := Rat.mul_nonneg (hp s hs) c
      grind
  rw [sumTo_sub] at h
  unfold gRelax
  grind

/-- Следствие: если выгодный сценарий доводит до заявки не меньше предела `Vmax`, то единственный
    минимум ослабленной модели на `[0, Vmax]` — заявка наибольшего объёма, какой бы ни была средняя цена. -/
theorem relax_posts_max (n : Nat) (p q x : Nat → Rat) (Vmax v : Rat)
    (hp : ∀ s, s < n → 0 ≤ p s) (hv : v < Vmax)
    {k : Nat} (hk : k < n) (hpk : 0 < p k) (hqk : q k < 0) (hxk : Vmax ≤ x k) :
    gRelax n p q x Vmax < gRelax n p q x v :=
  relax_strict_decr n p q x v Vmax hp hv hk hpk hqk (by grind)

/-- Пример слепоты: выгодный сценарий с вероятностью 1/100 и прибылью 1, убыточный с вероятностью 99/100 и потерей 1,
    в обоих до заявки доходит весь предел 10. Ослабленная модель обещает прибыль и ставит 10, настоящие затраты 98/10. -/
theorem blind_example :
    let p : Nat → Rat := fun s => if s = 0 then 1/100 else 99/100
    let q : Nat → Rat := fun s => if s = 0 then -1 else 1
    gRelax 2 p q (fun _ => 10) 10 = -1/10 ∧ fTrue 2 p q (fun _ => 10) 10 = 98/10 := by
  constructor <;> simp [gRelax, fTrue, sumTo] <;> grind

/-- Общая цена. Если затраты исполнения `Q` одни и те же во всех сценариях, не возрастают до `u` и `u` — их минимум,
    то заявка `u` не хуже любого плана ослабленной модели: право отказа ничего не даёт. (Случай n = 1 из Chen, Gao, Pang 2018.) -/
theorem common_cost (n : Nat) (p x : Nat → Rat) (Q : Rat → Rat) (u : Rat) (F : Nat → Rat)
    (hp : ∀ s, s < n → 0 ≤ p s) (hmin : ∀ y, 0 ≤ y → Q u ≤ Q y)
    (hdec : ∀ y z, 0 ≤ y → y ≤ z → z ≤ u → Q z ≤ Q y)
    (hF : ∀ s, s < n → 0 ≤ F s ∧ F s ≤ x s) :
    sumTo n (fun s => p s * Q (min u (x s))) ≤ sumTo n (fun s => p s * Q (F s)) := by
  apply sumTo_le
  intro s hs
  obtain ⟨h0, h1⟩ := hF s hs
  apply Rat.mul_le_mul_of_nonneg_left _ (hp s hs)
  by_cases h : u ≤ x s
  · have e : min u (x s) = u := by grind
    rw [e]; exact hmin (F s) h0
  · have e : min u (x s) = x s := by grind
    rw [e]; exact hdec (F s) (x s) h0 h1 (by grind)

/-- Слои по точкам излома точны в этих точках. `b 0 = 0 ≤ b 1 ≤ …` — точки излома, комната сценария — точка `b k`.
    Сумма первых `j` слоёв, до которых поток доходит (`i + 1 ≤ k`), равна `b (min j k) = min (b j) (b k)`. -/
theorem breaks_exact (b : Nat → Rat) (h0 : b 0 = 0) (k j : Nat) :
    sumTo j (fun i => if i + 1 ≤ k then b (i + 1) - b i else 0) = b (min j k) := by
  induction j with
  | zero => simp [sumTo, h0]
  | succ j ih =>
    simp only [sumTo, ih]
    by_cases h : j + 1 ≤ k
    · have e1 : min j k = j := by omega
      have e2 : min (j + 1) k = j + 1 := by omega
      simp only [h, e1, e2, ite_true]; grind
    · have e1 : min j k = k := by omega
      have e2 : min (j + 1) k = k := by omega
      simp only [h, e1, e2, ite_false]; grind

/-- Вспомогательное неравенство (преобразование Абеля): доли слоёв `t` не возрастают и лежат в `[0,1]`,
    `m` не больше любой частичной суммы `a 0 + … + a (j-1)`, `j ≤ n+1`, и `m ≤ 0`. -/
theorem abel (a t : Nat → Rat) (m : Rat) (n : Nat) (hm0 : m ≤ 0)
    (hm : ∀ j, j ≤ n + 1 → m ≤ sumTo j a)
    (h1 : t 0 ≤ 1) (hdec : ∀ i, i < n → t (i + 1) ≤ t i) :
    t n * sumTo (n + 1) a + (1 - t n) * m ≤ sumTo (n + 1) (fun i => t i * a i) := by
  induction n with
  | zero =>
    have := Rat.mul_nonneg (a := 1 - t 0) (b := -m) (by grind) (by grind)
    simp only [sumTo]; grind
  | succ n ih =>
    have H := ih (fun j hj => hm j (by omega)) (fun i hi => hdec i (by omega))
    have d := hdec n (by omega)
    have s := hm (n + 1) (by omega)
    have k := Rat.mul_nonneg (a := t n - t (n + 1)) (b := sumTo (n + 1) a - m) (by grind) (by grind)
    have e1 : sumTo (n + 1 + 1) a = sumTo (n + 1) a + a (n + 1) := rfl
    have e2 : sumTo (n + 1 + 1) (fun i => t i * a i) = sumTo (n + 1) (fun i => t i * a i) + t (n + 1) * a (n + 1) := rfl
    rw [e1, e2]
    grind

/-- Строка порядка. Затраты слоя `i` целиком равны `a i`, заполнена доля `t i`, `1 ≥ t 0 ≥ t 1 ≥ … ≥ 0`.
    Если `m` не больше затрат каждого набора «первые j слоёв полны», то и затраты любого упорядоченного решения не меньше `m`.
    Значит, минимум ЛП достигается на целых слоях, то есть в точке излома, где затраты точные (`breaks_exact`). -/
theorem ordered_layers (a t : Nat → Rat) (m : Rat) (n : Nat)
    (hm : ∀ j, j ≤ n + 1 → m ≤ sumTo j a)
    (h1 : t 0 ≤ 1) (hdec : ∀ i, i < n → t (i + 1) ≤ t i) (hpos : 0 ≤ t n) :
    m ≤ sumTo (n + 1) (fun i => t i * a i) := by
  have hm0 : m ≤ 0 := by have := hm 0 (by omega); simpa [sumTo] using this
  have A := abel a t m n hm0 hm h1 hdec
  have B := Rat.mul_nonneg hpos (b := sumTo (n + 1) a - m) (by have := hm (n + 1) (by omega); grind)
  grind

#print axioms loss_bound
#print axioms relax_strict_decr
#print axioms relax_posts_max
#print axioms blind_example
#print axioms common_cost
#print axioms breaks_exact
#print axioms ordered_layers

end Diplom.T6
