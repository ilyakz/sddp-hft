/-
  Утверждение 2. Замена равенства F = min(v, x) парой неравенств занижает затраты.
  Диссертация: раздел razd:32, теорема th:relax, пункт 2, формула (eq:nt_option).
  Статья: формула (eq:g).
-/
import Common
import T1_Nonconvex

namespace Diplom.T2

/-- Ограничения ослабленной модели для одной заявки: `0 ≤ F`, `F ≤ v`, `F ≤ x`. -/
def Feasible (v x F : Rat) : Prop := 0 ≤ F ∧ F ≤ v ∧ F ≤ x

/-- Теорема th:relax, пункт 2, один узел. Наименьшее значение `q·F` при `0 ≤ F ≤ v`,
    `F ≤ x` равно `min(q,0)·min(v,x)`.
    Отличие от текста: вероятность узла вынесена, она появляется в `relax_scenarios`. -/
theorem relax_value (v x q : Rat) (hv : 0 ≤ v) (hx : 0 ≤ x) :
    IsMinOf (Feasible v x) (fun F => q * F) (min q 0 * min v x) := by
  constructor
  · by_cases hq : q ≤ 0
    · exact ⟨min v x, by unfold Feasible; grind, by grind⟩
    · exact ⟨0, by unfold Feasible; grind, by grind⟩
  · intro F ⟨h0, h1, h2⟩
    have a := Rat.mul_nonneg (a := -min q 0) (b := min v x - F) (by grind) (by grind)
    have b := Rat.mul_nonneg (a := q - min q 0) (b := F) (by grind) h0
    grind

/-- Теорема th:relax, один узел: ослабленное значение `m` не больше настоящих затрат
    `q·min(v,x)` при любой цене `q`; если исполнение убыточно (`q > 0`) и
    `min(v,x) > 0`, то `m = 0` и `m` строго меньше настоящих затрат. -/
theorem relax_underestimates (v x q m : Rat) (hv : 0 ≤ v) (hx : 0 ≤ x)
    (hm : IsMinOf (Feasible v x) (fun F => q * F) m) :
    m ≤ q * min v x ∧ (0 < q → 0 < min v x → m = 0 ∧ m < q * min v x) := by
  have e := hm.unique (relax_value v x q hv hx)
  have a := Rat.mul_nonneg (a := q - min q 0) (b := min v x) (by grind) (by grind)
  constructor
  · grind
  · intro hq hp
    have b := Rat.mul_pos hq hp
    have c : min q 0 = 0 := by grind
    rw [c] at e
    grind

/-- Настоящие ожидаемые затраты, формула (eq:nt_f): `n` сценариев, вероятности `p`,
    затраты на единицу `q`, доходящий объём `x`. -/
def fTrue (n : Nat) (p q x : Nat → Rat) (v : Rat) : Rat :=
  sumTo n (fun s => p s * (q s * min v (x s)))

/-- Функция `g` из th:relax: `g(v) = Σ p_s·min(q_s,0)·min(v,x_s)`. -/
def gRelax (n : Nat) (p q x : Nat → Rat) (v : Rat) : Rat :=
  sumTo n (fun s => p s * (min (q s) 0 * min v (x s)))

/-- Ограничения ослабленной модели сразу во всех сценариях: своё `F s` в каждом. -/
def FeasibleAll (n : Nat) (x : Nat → Rat) (v : Rat) (F : Nat → Rat) : Prop :=
  ∀ s, s < n → Feasible v (x s) (F s)

/-- Теорема th:relax, пункт 2, конечное число сценариев с неотрицательными весами:
    наименьшее ожидаемое значение `Σ p_s q_s F_s` ослабленной задачи равно `g(v)`.
    Как и в тексте, очерёдность считается соблюдённой: `F_s ≤ x_s`, где `x_s` уже учитывает
    стоящие впереди заявки. Равенство суммы весов единице не требуется. -/
theorem relax_scenarios (n : Nat) (p q x : Nat → Rat) (v : Rat)
    (hp : ∀ s, s < n → 0 ≤ p s) (hx : ∀ s, s < n → 0 ≤ x s) (hv : 0 ≤ v) :
    IsMinOf (FeasibleAll n x v) (fun F => sumTo n (fun s => p s * (q s * F s)))
      (gRelax n p q x v) := by
  constructor
  · refine ⟨fun s => if q s ≤ 0 then min v (x s) else 0, ?_, ?_⟩
    · intro s hs
      have := hx s hs
      unfold Feasible
      grind
    · apply sumTo_congr
      intro s _
      grind
  · intro F hF
    apply sumTo_le
    intro s hs
    have h := (relax_value v (x s) (q s) hv (hx s hs)).2 (F s) (hF s hs)
    exact Rat.mul_le_mul_of_nonneg_left h (hp s hs)

/-- Формула (eq:nt_option): `f(v) - g(v) = Σ p_s·max(q_s,0)·min(v,x_s)`. -/
theorem relax_gap (n : Nat) (p q x : Nat → Rat) (v : Rat) :
    fTrue n p q x v - gRelax n p q x v
      = sumTo n (fun s => p s * (max (q s) 0 * min v (x s))) := by
  unfold fTrue gRelax
  rw [← sumTo_sub]
  apply sumTo_congr
  intro s _
  have : q s = min (q s) 0 + max (q s) 0 := by grind
  grind

/-- Следствие: ослабленная модель никогда не завышает затраты, а если есть сценарий
    положительной вероятности, где исполнение убыточно и объём положителен,
    то она их строго занижает. -/
theorem relax_strict (n : Nat) (p q x : Nat → Rat) (v : Rat)
    (hp : ∀ s, s < n → 0 ≤ p s) (hx : ∀ s, s < n → 0 ≤ x s) (hv : 0 ≤ v) :
    gRelax n p q x v ≤ fTrue n p q x v ∧
    ((∃ s, s < n ∧ 0 < p s ∧ 0 < q s ∧ 0 < min v (x s)) →
      gRelax n p q x v < fTrue n p q x v) := by
  have g := relax_gap n p q x v
  have nn : ∀ s, s < n → 0 ≤ p s * (max (q s) 0 * min v (x s)) := by
    intro s hs
    have := hx s hs
    exact Rat.mul_nonneg (hp s hs) (Rat.mul_nonneg (by grind) (by grind))
  constructor
  · have := sumTo_nonneg nn
    grind
  · rintro ⟨s, hs, h1, h2, h3⟩
    have := sumTo_pos nn hs (Rat.mul_pos h1 (Rat.mul_pos (by grind) h3))
    grind

/-! Числа основного примера (абзац после th:relax и статья, абзац после (eq:g)). -/

/-- Значение ослабленной модели в основном примере при комнатах `ra`, `rb`. -/
def gEx (p ra rb v : Rat) : Rat :=
  gRelax 2 (fun s => if s = 0 then p else 1 - p) (fun s => if s = 0 then T1.qa else T1.qb)
    (fun s => if s = 0 then ra else rb) v

/-- С соблюдением очереди (комнаты 40 и 10): `g_{1/2}(40) = -20` вместо `-5`,
    `g_{1/4}(40) = -10` вместо `12,5`. Без соблюдения очереди доступен весь рыночный
    ордер (45 и 15): обещание равно `-22,5` при `p = 1/2` и `-11,25` при `p = 1/4`. -/
theorem example_numbers :
    gEx (1/2) 40 10 40 = -20 ∧ T1.f (1/2) 40 = -5 ∧
    gEx (1/4) 40 10 40 = -10 ∧ T1.f (1/4) 40 = 25/2 ∧
    gEx (1/2) 45 15 45 = -45/2 ∧ gEx (1/4) 45 15 45 = -45/4 := by
  decide +kernel

/-- Те же обещания без соблюдения очереди наименьшие по всем `v`, и при `p = 1/4`
    достигаются только при `v ≥ 45`, как сказано в тексте. -/
theorem example_no_queue (v : Rat) :
    -45/2 ≤ gEx (1/2) 45 15 v ∧ -45/4 ≤ gEx (1/4) 45 15 v ∧
    (gEx (1/4) 45 15 v = -45/4 → 45 ≤ v) := by
  have e : ∀ p : Rat, gEx p 45 15 v = -p * min v 45 := by
    intro p
    obtain ⟨-, -, h3, h4⟩ := T1.example_data
    have a : min (-1 : Rat) 0 = -1 := by decide +kernel
    have b : min (3 : Rat) 0 = 0 := by decide +kernel
    simp [gEx, gRelax, sumTo, h3, h4, a, b]
    grind
  rw [e, e]
  grind

end Diplom.T2

#print axioms Diplom.T2.relax_value
#print axioms Diplom.T2.relax_underestimates
#print axioms Diplom.T2.relax_scenarios
#print axioms Diplom.T2.relax_gap
#print axioms Diplom.T2.relax_strict
#print axioms Diplom.T2.example_numbers
#print axioms Diplom.T2.example_no_queue
