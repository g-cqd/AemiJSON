; id: rawAux
; claim: formal contract and trap-freedom proof for Slot.rawAux(_:)
; expect: unsat unsat
(set-logic QF_BV)
(declare-const |s| (_ BitVec 64))

; obligation: rawAux_trap-freedom_1 (shift amount is within 0..<64)
(push)
(assert (and true (not (bvult (_ bv32 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: rawAux_ensures_1 (postcondition `result <= 268_435_455` holds on all exit paths)
(push)
(assert (and true (not (bvule (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64)) (_ bv268435455 64)))))
(check-sat)
(pop)
