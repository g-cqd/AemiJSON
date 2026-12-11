; id: rawFlags
; claim: formal contract and trap-freedom proof for Slot.rawFlags(_:)
; expect: unsat unsat
(set-logic QF_BV)
(declare-const |s| (_ BitVec 64))

; obligation: rawFlags_trap-freedom_1 (shift amount is within 0..<64)
(push)
(assert (and true (not (bvult (_ bv32 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: rawFlags_ensures_1 (postcondition `result <= 3` holds on all exit paths)
(push)
(assert (and true (not (bvule (bvand (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64)) (_ bv3 64)) (_ bv3 64)))))
(check-sat)
(pop)
