import AemiMacroSupport
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

enum JSONCodableCodegen {
    struct Property {
        let name: String
        let key: String
        let aliases: [String]
        let type: String
        let isOptional: Bool
        let wrapped: String
        let defaultExpr: String?
        let decodeStrategy: String?
        let encodeStrategy: String?
    }

    struct EnumParam {
        let label: String?
        let encodedKey: String
        let type: String
        let isOptional: Bool
        let wrapped: String
    }

    struct EnumCase {
        let name: String
        let key: String
        let aliases: [String]
        let params: [EnumParam]
    }

    /// Which macro is expanding and which halves of the fast path it emits.
    struct Variant {
        let macroName: String
        let emitDecode: Bool
        let emitEncode: Bool
    }

    static func expand(
        node: AttributeSyntax,
        declaration: some DeclGroupSyntax,
        type: some TypeSyntaxProtocol,
        variant: Variant,
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        let macroName = variant.macroName
        let emitDecode = variant.emitDecode
        let emitEncode = variant.emitEncode
        let typeName = type.trimmedDescription
        let enclosingPrefix = enclosingTypePrefix(of: typeName)
        let accessPrefix = memberAccessPrefix(of: declaration, in: context)
        let conformances = [
            emitDecode ? "AemiJSONFastDecodable" : nil,
            emitEncode ? "AemiJSONFastEncodable" : nil
        ]
        .compactMap { $0 }
        .joined(separator: ", ")

        let bodies: (decode: String, encode: String)?
        if let structDecl = declaration.as(StructDeclSyntax.self) {
            if SyntaxExtract.declaresCodingKeys(structDecl) {
                context.diagnose(
                    SyntaxExtract.note(
                        node,
                        macroName,
                        "@\(macroName) skips types with custom CodingKeys; use @CodingKey or keep standard Codable"
                    )
                )
                return []
            }
            guard let props = extractProperties(structDecl, enclosingPrefix: enclosingPrefix) else {
                context.diagnose(
                    SyntaxExtract.note(
                        node,
                        macroName,
                        "@\(macroName) needs explicit property types; keeping standard Codable"
                    )
                )
                return []
            }
            bodies = (
                emitDecode ? decodeStructMember(props, access: accessPrefix) : "",
                emitEncode ? encodeStructMember(props, access: accessPrefix) : ""
            )
        } else if let enumDecl = declaration.as(EnumDeclSyntax.self) {
            let cases = extractEnumCases(enumDecl, enclosingPrefix: enclosingPrefix)
            guard !cases.isEmpty else { return [] }
            bodies = (
                emitDecode ? decodeEnumMember(cases, access: accessPrefix) : "",
                emitEncode ? encodeEnumMember(cases, access: accessPrefix) : ""
            )
        } else {
            bodies = nil
        }

        if let bodies {
            return [
                try buildExtension(
                    typeName: typeName,
                    conformances: conformances,
                    decodeBody: bodies.decode,
                    encodeBody: bodies.encode
                )
            ]
        }

        context.diagnose(
            SyntaxExtract.note(
                node,
                macroName,
                "@\(macroName) only supports structs and enums; keeping standard Codable"
            )
        )
        return []
    }

    private static func buildExtension(
        typeName: String,
        conformances: String,
        decodeBody: String,
        encodeBody: String
    ) throws -> ExtensionDeclSyntax {
        try ExtensionDeclSyntax(
            """
            extension \(raw: typeName): \(raw: conformances) {
                \(raw: decodeBody)
                \(raw: encodeBody)
            }
            """
        )
    }

    private static func codingKeyAndAliases(_ attrs: AttributeListSyntax) -> (key: String?, aliases: [String]) {
        (
            attributeArguments(attrs, named: "CodingKey").first.flatMap(stringLiteralValue),
            attributeArguments(attrs, named: "DecodableAlias").compactMap(stringLiteralValue)
        )
    }

    private static func resolveType(
        _ syntax: TypeSyntax,
        enclosingPrefix: String?,
        ownNested: Set<String>
    ) -> (full: String, wrapped: String, isOptional: Bool) {
        let opt = syntax.as(OptionalTypeSyntax.self)
        let base = qualifyType(opt?.wrappedType ?? syntax, enclosingPrefix: enclosingPrefix, ownNestedTypes: ownNested)
        return (opt != nil ? base + "?" : base, base, opt != nil)
    }

    private static func extractProperties(_ decl: StructDeclSyntax, enclosingPrefix: String?) -> [Property]? {
        let ownNested = nestedTypeNames(in: decl.memberBlock)
        var props: [Property] = []
        for varDecl in decl.memberBlock.members.compactMap({ $0.decl.as(VariableDeclSyntax.self) }) {
            let mods = varDecl.modifiers.map(\.name.text)
            if mods.contains("static") || mods.contains("lazy") { continue }
            let (customKey, aliases) = codingKeyAndAliases(varDecl.attributes)
            let macroDefault = attributeArguments(varDecl.attributes, named: "CodableDefault").first
            let bothStrat = attributeArguments(varDecl.attributes, named: "CodableBy").first
            let decStrat = attributeArguments(varDecl.attributes, named: "DecodableBy").first ?? bothStrat
            let encStrat = attributeArguments(varDecl.attributes, named: "EncodableBy").first ?? bothStrat

            for binding in varDecl.bindings where !SyntaxExtract.isComputed(binding.accessorBlock) {
                guard let id = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
                guard let typeSyntax = binding.typeAnnotation?.type else { return nil }
                let resolved = resolveType(typeSyntax, enclosingPrefix: enclosingPrefix, ownNested: ownNested)
                props.append(
                    Property(
                        name: id.text,
                        key: customKey ?? (id.identifier?.name ?? id.text),
                        aliases: aliases,
                        type: resolved.full,
                        isOptional: resolved.isOptional,
                        wrapped: resolved.wrapped,
                        defaultExpr: macroDefault ?? binding.initializer?.value.trimmedDescription,
                        decodeStrategy: decStrat,
                        encodeStrategy: encStrat
                    )
                )
            }
        }
        return props
    }

    private static func extractEnumCases(_ decl: EnumDeclSyntax, enclosingPrefix: String?) -> [EnumCase] {
        let ownNested = nestedTypeNames(in: decl.memberBlock)
        var cases: [EnumCase] = []
        for caseDecl in decl.memberBlock.members.compactMap({ $0.decl.as(EnumCaseDeclSyntax.self) }) {
            let (customKey, aliases) = codingKeyAndAliases(caseDecl.attributes)
            for element in caseDecl.elements {
                let params: [EnumParam] = (element.parameterClause?.parameters ?? []).enumerated()
                    .map { idx, param in
                        let label = param.firstName?.text
                        let resolved = resolveType(param.type, enclosingPrefix: enclosingPrefix, ownNested: ownNested)
                        return EnumParam(
                            label: label,
                            encodedKey: label ?? "_\(idx)",
                            type: resolved.full,
                            isOptional: resolved.isOptional,
                            wrapped: resolved.wrapped
                        )
                    }
                cases.append(
                    EnumCase(
                        name: element.name.text,
                        key: customKey ?? element.name.text,
                        aliases: aliases,
                        params: params
                    )
                )
            }
        }
        return cases
    }
}
