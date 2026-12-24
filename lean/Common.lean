/-
  Общая часть: конечные суммы рациональных чисел и определение минимума.
  Используется только ядро Lean 4 (без Mathlib). Все числа рациональные (тип Rat).
-/

namespace Diplom

/-- Сумма `g 0 + g 1 + … + g (n-1)`. -/
def sumTo : Nat → (Nat → Rat) → Rat
  | 0, _ => 0
  | n + 1, g => sumTo n g + g n

/-- `m` есть минимум функции `φ` на множестве `S`: он достигается и является нижней гранью. -/
def IsMinOf {α : Type} (S : α → Prop) (φ : α → Rat) (m : Rat) : Prop :=
  (∃ F, S F ∧ φ F = m) ∧ ∀ F, S F → m ≤ φ F

/-- Минимум единствен, поэтому `IsMinOf` действительно задаёт «значение задачи». -/
theorem IsMinOf.unique {α : Type} {S : α → Prop} {φ : α → Rat} {m m' : Rat}
    (h : IsMinOf S φ m) (h' : IsMinOf S φ m') : m = m' := by
  obtain ⟨⟨F, hF, e⟩, hl⟩ := h
  obtain ⟨⟨F', hF', e'⟩, hl'⟩ := h'
  have a := hl F' hF'
  have b := hl' F hF
  grind

theorem sumTo_congr {n : Nat} {g h : Nat → Rat} (H : ∀ i, i < n → g i = h i) :
    sumTo n g = sumTo n h := by
  induction n with
  | zero => rfl
  | succ n ih =>
    have a := ih (fun i hi => H i (by omega))
    have b := H n (by omega)
    simp only [sumTo, a, b]

theorem sumTo_le {n : Nat} {g h : Nat → Rat} (H : ∀ i, i < n → g i ≤ h i) :
    sumTo n g ≤ sumTo n h := by
  induction n with
  | zero => exact Rat.le_refl
  | succ n ih =>
    have a := ih (fun i hi => H i (by omega))
    have b := H n (by omega)
    simp only [sumTo]
    grind

theorem sumTo_add (n : Nat) (g h : Nat → Rat) :
    sumTo n (fun i => g i + h i) = sumTo n g + sumTo n h := by
  induction n with
  | zero => simp only [sumTo]; grind
  | succ n ih => simp only [sumTo, ih]; grind

theorem sumTo_sub (n : Nat) (g h : Nat → Rat) :
    sumTo n (fun i => g i - h i) = sumTo n g - sumTo n h := by
  induction n with
  | zero => simp only [sumTo]; grind
  | succ n ih => simp only [sumTo, ih]; grind

theorem sumTo_mul (n : Nat) (c : Rat) (g : Nat → Rat) :
    sumTo n (fun i => c * g i) = c * sumTo n g := by
  induction n with
  | zero => simp [sumTo]
  | succ n ih => simp only [sumTo, ih]; grind

theorem sumTo_const (n : Nat) (c : Rat) : sumTo n (fun _ => c) = n * c := by
  induction n with
  | zero => simp [sumTo]
  | succ n ih => simp only [sumTo, ih, Rat.natCast_add]; grind

theorem sumTo_nonneg {n : Nat} {g : Nat → Rat} (H : ∀ i, i < n → 0 ≤ g i) :
    0 ≤ sumTo n g := by
  induction n with
  | zero => exact Rat.le_refl
  | succ n ih =>
    have a := ih (fun i hi => H i (by omega))
    have b := H n (by omega)
    simp only [sumTo]
    grind

/-- Сумма неотрицательных чисел положительна, если положительно хотя бы одно из них. -/
theorem sumTo_pos {n : Nat} {g : Nat → Rat} (H : ∀ i, i < n → 0 ≤ g i)
    {k : Nat} (hk : k < n) (hpos : 0 < g k) : 0 < sumTo n g := by
  induction n with
  | zero => omega
  | succ n ih =>
    have a := sumTo_nonneg (n := n) (g := g) (fun i hi => H i (by omega))
    have b := H n (by omega)
    simp only [sumTo]
    by_cases hkn : k = n
    · subst hkn; grind
    · have c := ih (fun i hi => H i (by omega)) (by omega)
      grind

theorem sq_nonneg (r : Rat) : 0 ≤ r * r := by
  rcases Rat.le_total (a := 0) (b := r) with h | h
  · exact Rat.mul_nonneg h h
  · have := Rat.mul_nonneg (a := -r) (b := -r) (by grind) (by grind)
    grind

end Diplom
