; id: rawTag
; claim: formal contract and trap-freedom proof for Slot.rawTag(_:)
; expect: unsat unsat
(set-logic QF_BV)
(declare-const |s| (_ BitVec 64))

; obligation: rawTag_trap-freedom_1 (shift amount is within 0..<64)
(push)
(assert (and true (not (bvult (_ bv60 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: rawTag_ensures_1 (postcondition `result <= 15` holds on all exit paths)
(push)
(assert (and true (not (bvule (bvlshr |s| (_ bv60 64)) (_ bv15 64)))))
(check-sat)
(pop)
