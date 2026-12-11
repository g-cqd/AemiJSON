; id: updateDeepestNesting
; claim: formal contract and trap-freedom proof for JSONNesting.updateDeepestNesting(depth:deepest:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |depth| (_ BitVec 64))
(declare-const |deepest| (_ BitVec 64))

; obligation: updateDeepestNesting_non_vacuity (preconditions of `JSONNesting.updateDeepestNesting(depth:deepest:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |depth| (_ bv0 64)) (bvsge |deepest| (_ bv0 64))))
(check-sat)
(pop)

; obligation: updateDeepestNesting_ensures_1 (postcondition `result >= depth` holds on all exit paths)
(push)
(assert (and (and (bvsge |depth| (_ bv0 64)) (bvsge |deepest| (_ bv0 64))) (not (bvsge (ite (bvsgt |depth| |deepest|) |depth| |deepest|) |depth|))))
(check-sat)
(pop)

; obligation: updateDeepestNesting_ensures_2 (postcondition `result >= deepest` holds on all exit paths)
(push)
(assert (and (and (bvsge |depth| (_ bv0 64)) (bvsge |deepest| (_ bv0 64))) (not (bvsge (ite (bvsgt |depth| |deepest|) |depth| |deepest|) |deepest|))))
(check-sat)
(pop)
