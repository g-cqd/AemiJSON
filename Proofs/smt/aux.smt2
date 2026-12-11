; id: aux
; claim: formal contract and trap-freedom proof for Slot.aux(_:)
; expect: unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |s| (_ BitVec 64))

; obligation: aux_trap-freedom_1 (shift amount is within 0..<64)
(push)
(assert (and true (not (bvult (_ bv32 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: aux_trap-freedom_2 (checked conversion `Int64((s >> 32) & 0x0FFF_FFFF)` is in range)
(push)
(assert (and true (not (and (bvsge ((_ zero_extend 1) (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64))) ((_ sign_extend 1) #x8000000000000000)) (bvsle ((_ zero_extend 1) (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64))) ((_ sign_extend 1) #x7fffffffffffffff))))))
(check-sat)
(pop)

; obligation: aux_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and true (not (bvsge (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: aux_ensures_2 (postcondition `result <= 268_435_455` holds on all exit paths)
(push)
(assert (and true (not (bvsle (bvand (bvlshr |s| (_ bv32 64)) (_ bv268435455 64)) (_ bv268435455 64)))))
(check-sat)
(pop)
