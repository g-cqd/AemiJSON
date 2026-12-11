; id: resolveArrayIndex
; claim: formal contract and trap-freedom proof for JSONPathEvaluator.resolveArrayIndex(_:count:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |idx| (_ BitVec 64))
(declare-const |count| (_ BitVec 64))

; obligation: resolveArrayIndex_non_vacuity (preconditions of `JSONPathEvaluator.resolveArrayIndex(_:count:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))))
(check-sat)
(pop)

; obligation: resolveArrayIndex_trap-freedom_1 (checked `-` does not overflow)
(push)
(assert (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (not (bvsge |idx| (_ bv0 64)))) (not (= (bvsub ((_ sign_extend 1) (_ bv0 64)) ((_ sign_extend 1) |count|)) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) (_ bv0 64)) ((_ sign_extend 1) |count|))))))))
(check-sat)
(pop)

; obligation: resolveArrayIndex_trap-freedom_2 (checked `+` does not overflow)
(push)
(assert (and (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (not (bvsge |idx| (_ bv0 64)))) (not (bvslt |idx| (bvsub (_ bv0 64) |count|)))) (not (= (bvadd ((_ sign_extend 1) |count|) ((_ sign_extend 1) |idx|)) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) |count|) ((_ sign_extend 1) |idx|))))))))
(check-sat)
(pop)

; obligation: resolveArrayIndex_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (bvsge |idx| (_ bv0 64))) (not (bvsge (ite (bvslt |idx| |count|) |idx| |count|) (_ bv0 64)))) (and (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (not (bvsge |idx| (_ bv0 64)))) (bvslt |idx| (bvsub (_ bv0 64) |count|))) (not (bvsge |count| (_ bv0 64)))) (and (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (not (bvsge |idx| (_ bv0 64)))) (not (bvslt |idx| (bvsub (_ bv0 64) |count|)))) (not (bvsge (bvadd |count| |idx|) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: resolveArrayIndex_ensures_2 (postcondition `result <= count` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (bvsge |idx| (_ bv0 64))) (not (bvsle (ite (bvslt |idx| |count|) |idx| |count|) |count|))) (and (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (not (bvsge |idx| (_ bv0 64)))) (bvslt |idx| (bvsub (_ bv0 64) |count|))) (not (bvsle |count| |count|))) (and (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (not (bvsge |idx| (_ bv0 64)))) (not (bvslt |idx| (bvsub (_ bv0 64) |count|)))) (not (bvsle (bvadd |count| |idx|) |count|)))))
(check-sat)
(pop)

; obligation: resolveArrayIndex_ensures_3 (postcondition `implies(idx >= 0 && idx < count, result == idx)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (bvsge |idx| (_ bv0 64))) (not (=> (and (bvsge |idx| (_ bv0 64)) (bvslt |idx| |count|)) (= (ite (bvslt |idx| |count|) |idx| |count|) |idx|)))) (and (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (not (bvsge |idx| (_ bv0 64)))) (bvslt |idx| (bvsub (_ bv0 64) |count|))) (not (=> (and (bvsge |idx| (_ bv0 64)) (bvslt |idx| |count|)) (= |count| |idx|)))) (and (and (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv268435455 64))) (not (bvsge |idx| (_ bv0 64)))) (not (bvslt |idx| (bvsub (_ bv0 64) |count|)))) (not (=> (and (bvsge |idx| (_ bv0 64)) (bvslt |idx| |count|)) (= (bvadd |count| |idx|) |idx|))))))
(check-sat)
(pop)
