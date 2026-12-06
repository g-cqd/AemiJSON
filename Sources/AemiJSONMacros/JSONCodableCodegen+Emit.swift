import AemiMacroSupport

extension JSONCodableCodegen {
    static func decodeStructMember(_ props: [Property], access: String) -> String {
        """
        \(access)static func __adjsonDecode(_ c: _FastDecodeCursor) throws -> Self {
                \(makeStructDecodeBody(props))
            }
        """
    }

    static func encodeStructMember(_ props: [Property], access: String) -> String {
        """
        \(access)func __adjsonEncode(into w: inout _JSONByteWriter) throws {
                w.beginObject()
                \(makeStructEncodeBody(props))
                w.endObject()
            }
        """
    }

    // Expected-order O(1) fast path when memberCount == props.count and keys arrive in declaration
    // order (verified by direct single-member `matchExpectedMember` checks), with seamless fallback
    // to the single-pass `forEachMember` walk for out-of-order, aliased, partial, or duplicate keys.
    private static func makeStructDecodeBody(_ props: [Property]) -> String {
        let ctorArgs = props.enumerated().map { idx, p in "\(argumentLabel(p)): __f_\(idx)" }.joined(separator: ", ")
        var lines = ["try c.requireObject()"]
        if props.isEmpty { return (lines + ["return Self()"]).joined(separator: "\n        ") }

        lines.append(contentsOf: props.indices.map { "var __vi_\($0) = -1" })

        // Fast path: when key count matches declaration count, probe keys in declaration order.
        if props.count >= 2 && props.count <= 32 {
            var fastLines: [String] = ["if c.memberCount == \(props.count) {", "    var __slot = c.firstMemberSlot"]
            for (idx, p) in props.enumerated() {
                let keyLit = SwiftSource.stringLiteral(p.key)
                let indent = String(repeating: " ", count: 4)
                if idx == 0 {
                    fastLines.append(
                        "\(indent)if let (__v0, __n0) = c.matchExpectedMember(at: __slot, key: \(keyLit)) {"
                    )
                    fastLines.append("\(indent)    __vi_0 = __v0; __slot = __n0")
                } else {
                    fastLines.append(
                        "\(indent)    if let (__v\(idx), __n\(idx)) = c.matchExpectedMember(at: __slot, key: \(keyLit)) {"
                    )
                    fastLines.append("\(indent)        __vi_\(idx) = __v\(idx); __slot = __n\(idx)")
                }
            }
            let innerIndent = String(repeating: " ", count: 8)
            for (idx, p) in props.enumerated() {
                fastLines.append("\(innerIndent)let __f_\(idx) = \(decodeAtExpr(p, idx))")
            }
            fastLines.append("\(innerIndent)return Self(\(ctorArgs))")
            for idx in (0 ..< props.count).reversed() {
                let closeIndent = idx == 0 ? "    " : "        "
                fastLines.append("\(closeIndent)}")
            }
            for idx in props.indices {
                fastLines.append("    __vi_\(idx) = -1")
            }
            fastLines.append("}")
            lines.append(contentsOf: fastLines)
        }

        let dispatch = props.enumerated()
            .map { idx, p in
                let keys = ([p.key] + p.aliases).map { "__k.matches(\(SwiftSource.stringLiteral($0)))" }
                    .joined(separator: " || ")
                return "\(idx == 0 ? "if" : "else if") \(keys) { __vi_\(idx) = __v }"
            }
            .joined(separator: " ")
        lines.append("c.forEachMember { __k, __v in \(dispatch) }")
        lines.append(contentsOf: props.enumerated().map { idx, p in "let __f_\(idx) = \(decodeAtExpr(p, idx))" })
        lines.append("return Self(\(ctorArgs))")
        return lines.joined(separator: "\n        ")
    }

    private static func argumentLabel(_ p: Property) -> String {
        let stripped =
            (p.name.first == "`" && p.name.last == "`" && p.name.count >= 2)
            ? String(p.name.dropFirst().dropLast()) : p.name
        guard p.name != stripped, stripped != "inout" else { return p.name }
        let isPlain = stripped.unicodeScalars.enumerated()
            .allSatisfy { offset, scalar in
                scalar == "_" || scalar.properties.isAlphabetic
                    || (offset > 0 && scalar.properties.numericType != nil)
            }
        return isPlain ? stripped : p.name
    }

    private static func decodeAtExpr(_ p: Property, _ index: Int) -> String {
        let vi = "__vi_\(index)"
        let key = SwiftSource.stringLiteral(p.key)
        if let strat = p.decodeStrategy {
            if p.isOptional {
                if let def = p.defaultExpr {
                    return "(try c.decodeIfPresentAt(\(vi), using: \(strat))) ?? (\(def))"
                }
                return "try c.decodeIfPresentAt(\(vi), using: \(strat))"
            }
            if let def = p.defaultExpr {
                return "(try c.decodeIfPresentAt(\(vi), using: \(strat))) ?? (\(def))"
            }
            return "try c.decodeAt(\(vi), \(key), using: \(strat))"
        }
        if p.isOptional {
            let optExpr = decodeOptionalExpr(p.wrapped, vi)
            if let def = p.defaultExpr { return "(\(optExpr)) ?? (\(def))" }
            return optExpr
        }
        if let def = p.defaultExpr {
            let optExpr = decodeOptionalExpr(p.wrapped, vi)
            return "(\(optExpr)) ?? (\(def))"
        }
        return decodeRequiredExpr(p.type, p.wrapped, vi, key)
    }

    private enum ScalarKind: String {
        case string = "String"
        case bool = "Bool"
        case double = "Double"
        case float = "Float"
    }

    private static func scalarMethod(_ kind: ScalarKind, optional: Bool) -> String {
        switch (kind, optional) {
            case (.string, true): "stringIfPresentAt"
            case (.bool, true): "boolIfPresentAt"
            case (.double, true): "doubleIfPresentAt"
            case (.float, true): "floatIfPresentAt"
            case (.string, false): "stringAt"
            case (.bool, false): "boolAt"
            case (.double, false): "doubleAt"
            case (.float, false): "floatAt"
        }
    }

    private static func decodeOptionalExpr(_ wrapped: String, _ vi: String) -> String {
        if integerTypes.contains(wrapped) { return "c.integerIfPresentAt(\(vi), \(wrapped).self)" }
        if let kind = ScalarKind(rawValue: wrapped) {
            return "c.\(scalarMethod(kind, optional: true))(\(vi))"
        }
        return "try c.decodeIfPresentAt(\(wrapped).self, \(vi))"
    }

    private static func decodeRequiredExpr(
        _ fullType: String,
        _ wrapped: String,
        _ vi: String,
        _ key: String
    ) -> String {
        if integerTypes.contains(wrapped) { return "try c.integerAt(\(vi), \(key), \(wrapped).self)" }
        if let kind = ScalarKind(rawValue: wrapped) {
            return "try c.\(scalarMethod(kind, optional: false))(\(vi), \(key))"
        }
        return "try c.decodeAt(\(fullType).self, \(vi), \(key))"
    }

    private static func makeStructEncodeBody(_ props: [Property]) -> String {
        guard let first = props.first else { return "" }
        var lines: [String] = []
        if first.isOptional {
            if props.count == 1 {
                let key = SwiftSource.stringLiteral(first.key)
                return "if let __v = self.\(first.name) { w.key(\(key)); \(writeValue("__v", first)) }"
            }
            lines.append("var __wrote = false")
            for (index, p) in props.enumerated() {
                let key = SwiftSource.stringLiteral(p.key)
                let comma = index == 0 ? "" : "if __wrote { w.comma() }; "
                if p.isOptional {
                    lines.append(
                        "if let __v = self.\(p.name) { \(comma)w.key(\(key)); \(writeValue("__v", p)); __wrote = true }"
                    )
                } else {
                    lines.append("\(comma)w.key(\(key)); \(writeValue("self.\(p.name)", p)); __wrote = true")
                }
            }
        } else {
            for (index, p) in props.enumerated() {
                let key = SwiftSource.stringLiteral(p.key)
                if index == 0 {
                    lines.append("w.key(\(key)); \(writeValue("self.\(p.name)", p))")
                } else if p.isOptional {
                    lines.append(
                        "if let __v = self.\(p.name) { w.comma(); w.key(\(key)); \(writeValue("__v", p)) }"
                    )
                } else {
                    lines.append("w.comma(); w.key(\(key)); \(writeValue("self.\(p.name)", p))")
                }
            }
        }
        return lines.joined(separator: "\n        ")
    }

    private static func writeValue(_ expr: String, _ p: Property) -> String {
        if let strat = p.encodeStrategy {
            return "try w.encode(\(expr), using: \(strat))"
        }
        return writeScalarOrGeneric(expr, wrapped: p.wrapped)
    }

    private static func writeScalarOrGeneric(_ expr: String, wrapped: String) -> String {
        if integerTypes.contains(wrapped) { return "w.integer(\(expr))" }
        switch ScalarKind(rawValue: wrapped) {
            case .string: return "w.string(\(expr))"
            case .bool: return "w.bool(\(expr))"
            case .double: return "try w.double(\(expr))"
            case .float: return "try w.float(\(expr))"
            case nil: return "try w.encode(\(expr))"
        }
    }

    // MARK: - Enum decode/encode emission

    static func decodeEnumMember(_ cases: [EnumCase], access: String) -> String {
        var branches: [String] = []
        for (idx, c) in cases.enumerated() {
            let cond = ([c.key] + c.aliases).map { "__caseKey.matches(\(SwiftSource.stringLiteral($0)))" }
                .joined(separator: " || ")
            let head = idx == 0 ? "if \(cond) {" : "} else if \(cond) {"
            if c.params.isEmpty {
                branches.append("\(head)\n            try __payload.requireObject()\n            return .\(c.name)")
            } else {
                var bodyLines = ["try __payload.requireObject()"]
                bodyLines.append(contentsOf: c.params.indices.map { "var __vi_\($0) = -1" })
                let dispatch = c.params.enumerated()
                    .map { pIdx, param in
                        "\(pIdx == 0 ? "if" : "else if") __k.matches(\(SwiftSource.stringLiteral(param.encodedKey))) { __vi_\(pIdx) = __v }"
                    }
                    .joined(separator: " ")
                bodyLines.append("__payload.forEachMember { __k, __v in \(dispatch) }")
                for (pIdx, param) in c.params.enumerated() {
                    let keyLit = SwiftSource.stringLiteral(param.encodedKey)
                    let expr =
                        param.isOptional
                        ? decodeOptionalExpr(param.wrapped, "__vi_\(pIdx)")
                        : decodeRequiredExpr(param.type, param.wrapped, "__vi_\(pIdx)", keyLit)
                    bodyLines.append("let __p_\(pIdx) = \(expr)")
                }
                let args = c.params.enumerated()
                    .map { pIdx, param in
                        if let lbl = param.label { return "\(lbl): __p_\(pIdx)" }
                        return "__p_\(pIdx)"
                    }
                    .joined(separator: ", ")
                bodyLines.append("return .\(c.name)(\(args))")
                branches.append("\(head)\n            " + bodyLines.joined(separator: "\n            "))
            }
        }
        branches.append("} else {\n            throw c.unknownEnumCase(__caseKey)\n        }")
        return """
            \(access)static func __adjsonDecode(_ c: _FastDecodeCursor) throws -> Self {
                    let (__caseKey, __payload) = try c.singleEnumCase()
                    \(branches.joined(separator: "\n        "))
                }
            """
    }

    static func encodeEnumMember(_ cases: [EnumCase], access: String) -> String {
        var arms: [String] = []
        for c in cases {
            let keyLit = SwiftSource.stringLiteral(c.key)
            if c.params.isEmpty {
                arms.append("case .\(c.name): w.key(\(keyLit)); w.beginObject(); w.endObject()")
            } else {
                let bindings = c.params.indices.map { "let __p_\($0)" }.joined(separator: ", ")
                var stmts = ["w.key(\(keyLit))", "w.beginObject()"]
                let firstOpt = c.params[0].isOptional
                if firstOpt && c.params.count > 1 { stmts.append("var __wrote = false") }
                for (pIdx, param) in c.params.enumerated() {
                    let pKey = SwiftSource.stringLiteral(param.encodedKey)
                    let comma = pIdx == 0 ? "" : (firstOpt ? "if __wrote { w.comma() }; " : "w.comma(); ")
                    let mark = firstOpt && c.params.count > 1 ? "; __wrote = true" : ""
                    let valExpr = param.isOptional ? "__v" : "__p_\(pIdx)"
                    let body = "\(comma)w.key(\(pKey)); \(writeScalarOrGeneric(valExpr, wrapped: param.wrapped))\(mark)"
                    stmts.append(param.isOptional ? "if let __v = __p_\(pIdx) { \(body) }" : body)
                }
                stmts.append("w.endObject()")
                arms.append("case .\(c.name)(\(bindings)):\n            " + stmts.joined(separator: "\n            "))
            }
        }
        return """
            \(access)func __adjsonEncode(into w: inout _JSONByteWriter) throws {
                    w.beginObject()
                    switch self {
                    \(arms.joined(separator: "\n        "))
                    }
                    w.endObject()
                }
            """
    }
}
