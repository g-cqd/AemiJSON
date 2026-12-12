; id: isActiveSliceStep
; claim: formal contract and trap-freedom proof for JSONPathEvaluator.isActiveSliceStep(_:)
; expect: unsat unsat
(set-logic QF_BV)
(declare-const |step| (_ BitVec 64))

; obligation: isActiveSliceStep_ensures_1 (postcondition `implies(result, step != 0)` holds on all exit paths)
(push)
(assert (and true (not (=> (not (= |step| (_ bv0 64))) (not (= |step| (_ bv0 64)))))))
(check-sat)
(pop)

; obligation: isActiveSliceStep_ensures_2 (postcondition `implies(step == 0, !result)` holds on all exit paths)
(push)
(assert (and true (not (=> (= |step| (_ bv0 64)) (not (not (= |step| (_ bv0 64))))))))
(check-sat)
(pop)
