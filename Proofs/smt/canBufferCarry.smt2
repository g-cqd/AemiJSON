; id: canBufferCarry
; claim: formal contract and trap-freedom proof for JSONLinesReader.canBufferCarry(carryCount:incoming:limit:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |carryCount| (_ BitVec 64))
(declare-const |incoming| (_ BitVec 64))
(declare-const |limit| (_ BitVec 64))

; obligation: canBufferCarry_non_vacuity (preconditions of `JSONLinesReader.canBufferCarry(carryCount:incoming:limit:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |carryCount| (_ bv0 64)) (bvsge |incoming| (_ bv0 64)) (bvsge |limit| (_ bv0 64)) (bvsle |carryCount| |limit|)))
(check-sat)
(pop)

; obligation: canBufferCarry_trap-freedom_1 (checked `-` does not overflow)
(push)
(assert (and (and (bvsge |carryCount| (_ bv0 64)) (bvsge |incoming| (_ bv0 64)) (bvsge |limit| (_ bv0 64)) (bvsle |carryCount| |limit|)) (not (= (bvsub ((_ sign_extend 1) |limit|) ((_ sign_extend 1) |carryCount|)) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) |limit|) ((_ sign_extend 1) |carryCount|))))))))
(check-sat)
(pop)

; obligation: canBufferCarry_ensures_1 (postcondition `implies(result, incoming <= limit - carryCount)` holds on all exit paths)
(push)
(assert (and (and (bvsge |carryCount| (_ bv0 64)) (bvsge |incoming| (_ bv0 64)) (bvsge |limit| (_ bv0 64)) (bvsle |carryCount| |limit|)) (not (=> (bvsle |incoming| (bvsub |limit| |carryCount|)) (bvsle |incoming| (bvsub |limit| |carryCount|))))))
(check-sat)
(pop)
