import AemiMacroSupport
import SwiftSyntax
import SwiftSyntaxMacros

extension JSONCodableCodegen {
    static func memberAccessPrefix(
        of declaration: some DeclGroupSyntax,
        in context: some MacroExpansionContext
    ) -> String {
        func rank(_ modifiers: DeclModifierListSyntax) -> Int {
            for mod in modifiers {
                switch mod.name.tokenKind {
                    case .keyword(.private), .keyword(.fileprivate): return 0
                    case .keyword(.internal): return 1
                    case .keyword(.package): return 2
                    case .keyword(.public), .keyword(.open): return 3
                    default: continue
                }
            }
            return 1
        }
        var effective = rank(declaration.modifiers)
        for lexical in context.lexicalContext {
            if let grp = lexical.asProtocol((any DeclGroupSyntax).self) {
                effective = min(effective, rank(grp.modifiers))
            }
        }
        switch effective {
            case 0: return "fileprivate "
            case 2: return "package "
            case 3: return "public "
            default: return ""
        }
    }

    static func enclosingTypePrefix(of qualifiedType: String) -> String? {
        guard let dot = qualifiedType.lastIndex(of: ".") else { return nil }
        return String(qualifiedType[..<dot])
    }

    private static func isStdlibType(_ name: String) -> Bool {
        if integerTypes.contains(name) { return true }
        switch name {
            case "Bool", "String", "Double", "Float", "Data", "Date", "URL", "UUID", "Decimal": return true
            default: return false
        }
    }

    static func qualifyType(
        _ syntax: TypeSyntax,
        enclosingPrefix: String?,
        ownNestedTypes: Set<String>
    ) -> String {
        guard let prefix = enclosingPrefix else { return syntax.trimmedDescription }
        if let opt = syntax.as(OptionalTypeSyntax.self) {
            return qualifyType(opt.wrappedType, enclosingPrefix: prefix, ownNestedTypes: ownNestedTypes) + "?"
        }
        if let arr = syntax.as(ArrayTypeSyntax.self) {
            return "[" + qualifyType(arr.element, enclosingPrefix: prefix, ownNestedTypes: ownNestedTypes) + "]"
        }
        if let dict = syntax.as(DictionaryTypeSyntax.self) {
            let k = qualifyType(dict.key, enclosingPrefix: prefix, ownNestedTypes: ownNestedTypes)
            let v = qualifyType(dict.value, enclosingPrefix: prefix, ownNestedTypes: ownNestedTypes)
            return "[\(k): \(v)]"
        }
        if let id = syntax.as(IdentifierTypeSyntax.self) {
            let name = id.name.text
            if id.genericArgumentClause == nil, !isStdlibType(name), !ownNestedTypes.contains(name) {
                return "\(prefix).\(name)"
            }
        }
        return syntax.trimmedDescription
    }

    static func nestedTypeNames(in block: MemberBlockSyntax) -> Set<String> {
        var names: Set<String> = []
        for m in block.members {
            if let s = m.decl.as(StructDeclSyntax.self) { names.insert(s.name.text) }
            if let e = m.decl.as(EnumDeclSyntax.self) { names.insert(e.name.text) }
            if let c = m.decl.as(ClassDeclSyntax.self) { names.insert(c.name.text) }
            if let t = m.decl.as(TypeAliasDeclSyntax.self) { names.insert(t.name.text) }
        }
        return names
    }

    static func attributeArguments(_ attrs: AttributeListSyntax, named target: String) -> [String] {
        var result: [String] = []
        for elem in attrs {
            guard let attr = elem.as(AttributeSyntax.self) else { continue }
            let rawName = attr.attributeName.trimmedDescription
            let baseName = rawName.split(separator: ".").last.map(String.init) ?? rawName
            guard baseName == target, let args = attr.arguments?.as(LabeledExprListSyntax.self) else { continue }
            for arg in args { result.append(arg.expression.trimmedDescription) }
        }
        return result
    }

    static func stringLiteralValue(_ expr: String) -> String? {
        guard expr.count >= 2, expr.first == "\"", expr.last == "\"" else { return nil }
        return String(expr.dropFirst().dropLast())
    }
}
