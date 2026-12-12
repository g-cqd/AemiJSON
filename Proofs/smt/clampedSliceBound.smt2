; id: clampedSliceBound
; claim: formal contract and trap-freedom proof for JSONPathEvaluator.clampedSliceBound(_:count:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |value| (_ BitVec 64))
(declare-const |count| (_ BitVec 64))

; obligation: clampedSliceBound_non_vacuity (preconditions of `JSONPathEvaluator.clampedSliceBound(_:count:)` are satisfiable (non-vacuous))
(push)
(assert (bvsge |count| (_ bv0 64)))
(check-sat)
(pop)

; obligation: clampedSliceBound_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (or (and (and (bvsge |count| (_ bv0 64)) (bvslt |value| (_ bv0 64))) (not (bvsge (_ bv0 64) (_ bv0 64)))) (and (and (and (bvsge |count| (_ bv0 64)) (not (bvslt |value| (_ bv0 64)))) (bvsgt |value| |count|)) (not (bvsge |count| (_ bv0 64)))) (and (and (and (bvsge |count| (_ bv0 64)) (not (bvslt |value| (_ bv0 64)))) (not (bvsgt |value| |count|))) (not (bvsge |value| (_ bv0 64))))))
(check-sat)
(pop)

; obligation: clampedSliceBound_ensures_2 (postcondition `result <= count` holds on all exit paths)
(push)
(assert (or (and (and (bvsge |count| (_ bv0 64)) (bvslt |value| (_ bv0 64))) (not (bvsle (_ bv0 64) |count|))) (and (and (and (bvsge |count| (_ bv0 64)) (not (bvslt |value| (_ bv0 64)))) (bvsgt |value| |count|)) (not (bvsle |count| |count|))) (and (and (and (bvsge |count| (_ bv0 64)) (not (bvslt |value| (_ bv0 64)))) (not (bvsgt |value| |count|))) (not (bvsle |value| |count|)))))
(check-sat)
(pop)
