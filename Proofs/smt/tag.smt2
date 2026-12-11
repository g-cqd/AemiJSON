; id: tag
; claim: formal contract and trap-freedom proof for Slot.tag(_:)
; expect: unsat unsat unsat
(set-logic QF_BV)
(declare-const |s| (_ BitVec 64))

; obligation: tag_trap-freedom_1 (shift amount is within 0..<64)
(push)
(assert (and true (not (bvult (_ bv60 64) (_ bv64 64)))))
(check-sat)
(pop)

; obligation: tag_trap-freedom_2 (checked conversion `UInt8(s >> 60)` is in range)
(push)
(assert (and true (not (and (bvsge ((_ zero_extend 1) (bvlshr |s| (_ bv60 64))) ((_ zero_extend 57) (_ bv0 8))) (bvsle ((_ zero_extend 1) (bvlshr |s| (_ bv60 64))) ((_ zero_extend 57) #xff))))))
(check-sat)
(pop)

; obligation: tag_ensures_1 (postcondition `result <= 15` holds on all exit paths)
(push)
(assert (and true (not (bvule ((_ extract 7 0) (bvlshr |s| (_ bv60 64))) (_ bv15 8)))))
(check-sat)
(pop)
