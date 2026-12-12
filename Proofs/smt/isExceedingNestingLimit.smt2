; id: isExceedingNestingLimit
; claim: formal contract and trap-freedom proof for JSONNesting.isExceedingNestingLimit(deepest:limit:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |deepest| (_ BitVec 64))
(declare-const |limit| (_ BitVec 64))

; obligation: isExceedingNestingLimit_non_vacuity (preconditions of `JSONNesting.isExceedingNestingLimit(deepest:limit:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |deepest| (_ bv0 64)) (bvsge |limit| (_ bv0 64))))
(check-sat)
(pop)

; obligation: isExceedingNestingLimit_ensures_1 (postcondition `implies(result, deepest > limit)` holds on all exit paths)
(push)
(assert (and (and (bvsge |deepest| (_ bv0 64)) (bvsge |limit| (_ bv0 64))) (not (=> (bvsgt |deepest| |limit|) (bvsgt |deepest| |limit|)))))
(check-sat)
(pop)

; obligation: isExceedingNestingLimit_ensures_2 (postcondition `implies(deepest <= limit, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |deepest| (_ bv0 64)) (bvsge |limit| (_ bv0 64))) (not (=> (bvsle |deepest| |limit|) (not (bvsgt |deepest| |limit|))))))
(check-sat)
(pop)
