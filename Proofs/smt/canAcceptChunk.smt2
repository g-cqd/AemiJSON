; id: canAcceptChunk
; claim: formal contract and trap-freedom proof for JSONLinesReader.canAcceptChunk(consumed:incoming:limit:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |consumed| (_ BitVec 64))
(declare-const |incoming| (_ BitVec 64))
(declare-const |limit| (_ BitVec 64))

; obligation: canAcceptChunk_non_vacuity (preconditions of `JSONLinesReader.canAcceptChunk(consumed:incoming:limit:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |consumed| (_ bv0 64)) (bvsge |incoming| (_ bv0 64)) (bvsge |limit| (_ bv0 64)) (bvsle |consumed| |limit|)))
(check-sat)
(pop)

; obligation: canAcceptChunk_trap-freedom_1 (checked `-` does not overflow)
(push)
(assert (and (and (bvsge |consumed| (_ bv0 64)) (bvsge |incoming| (_ bv0 64)) (bvsge |limit| (_ bv0 64)) (bvsle |consumed| |limit|)) (not (= (bvsub ((_ sign_extend 1) |limit|) ((_ sign_extend 1) |consumed|)) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) |limit|) ((_ sign_extend 1) |consumed|))))))))
(check-sat)
(pop)

; obligation: canAcceptChunk_ensures_1 (postcondition `implies(result, incoming <= limit - consumed)` holds on all exit paths)
(push)
(assert (and (and (bvsge |consumed| (_ bv0 64)) (bvsge |incoming| (_ bv0 64)) (bvsge |limit| (_ bv0 64)) (bvsle |consumed| |limit|)) (not (=> (bvsle |incoming| (bvsub |limit| |consumed|)) (bvsle |incoming| (bvsub |limit| |consumed|))))))
(check-sat)
(pop)
