; id: clampedPositiveLimit
; claim: formal contract and trap-freedom proof for JSONLinesReader.clampedPositiveLimit(_:)
; expect: unsat unsat
(set-logic QF_BV)
(declare-const |limit| (_ BitVec 64))

; obligation: clampedPositiveLimit_ensures_1 (postcondition `result >= 1` holds on all exit paths)
(push)
(assert (and true (not (bvsge (ite (bvslt |limit| (_ bv1 64)) (_ bv1 64) |limit|) (_ bv1 64)))))
(check-sat)
(pop)

; obligation: clampedPositiveLimit_ensures_2 (postcondition `implies(limit >= 1, result == limit)` holds on all exit paths)
(push)
(assert (and true (not (=> (bvsge |limit| (_ bv1 64)) (= (ite (bvslt |limit| (_ bv1 64)) (_ bv1 64) |limit|) |limit|)))))
(check-sat)
(pop)
