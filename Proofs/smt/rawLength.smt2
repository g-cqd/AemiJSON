; id: rawLength
; claim: formal contract and trap-freedom proof for Slot.rawLength(_:)
; expect: unsat unsat unsat
(set-logic QF_BV)
(declare-const |s| (_ BitVec 64))

; obligation: rawLength_trap-freedom_1 (shift amount is within 0..<64)
(push)
(assert (and true (not (bvult (_ bv32 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: rawLength_trap-freedom_2 (shift amount is within 0..<64)
(push)
(assert (and true (not (bvult (_ bv2 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: rawLength_ensures_1 (postcondition `result <= 67_108_863` holds on all exit paths)
(push)
(assert (and true (not (bvule (bvlshr (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64)) (_ bv2 64)) (_ bv67108863 64)))))
(check-sat)
(pop)
