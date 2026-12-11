; id: rawLow
; claim: formal contract and trap-freedom proof for Slot.rawLow(_:)
; expect: unsat
(set-logic QF_BV)
(declare-const |s| (_ BitVec 64))

; obligation: rawLow_ensures_1 (postcondition `result <= 4_294_967_295` holds on all exit paths)
(push)
(assert (and true (not (bvule (bvand |s| (_ bv4294967295 64)) (_ bv4294967295 64)))))
(check-sat)
(pop)
