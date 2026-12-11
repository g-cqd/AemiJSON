; id: length
; claim: formal contract and trap-freedom proof for Slot.length(_:)
; expect: unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |s| (_ BitVec 64))

; obligation: length_trap-freedom_1 (shift amount is within 0..<64)
(push)
(assert (and true (not (bvult (_ bv32 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: length_trap-freedom_2 (shift amount is within 0..<64)
(push)
(assert (and true (not (bvult (_ bv2 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: length_trap-freedom_3 (checked conversion `Int64(((s >> 32) & 0x0FFF_FFFF) >> 2)` is in range)
(push)
(assert (and true (not (and (bvsge ((_ zero_extend 1) (bvlshr (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64)) (_ bv2 64))) ((_ sign_extend 1) #x8000000000000000)) (bvsle ((_ zero_extend 1) (bvlshr (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64)) (_ bv2 64))) ((_ sign_extend 1) #x7fffffffffffffff))))))
(check-sat)
(pop)

; obligation: length_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and true (not (bvsge (bvlshr (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64)) (_ bv2 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: length_ensures_2 (postcondition `result <= 67_108_863` holds on all exit paths)
(push)
(assert (and true (not (bvsle (bvlshr (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64)) (_ bv2 64)) (_ bv67108863 64)))))
(check-sat)
(pop)
