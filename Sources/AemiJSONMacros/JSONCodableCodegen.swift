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

    static func expand(
        node: AttributeSyntax,
        declaration: some DeclGroupSyntax,
        type: some TypeSyntaxProtocol,
        macroName: String,
        emitDecode: Bool,
        emitEncode: Bool,
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        let typeName = type.trimmedDescription
        let enclosingPrefix = enclosingTypePrefix(of: typeName)
        let accessPrefix = memberAccessPrefix(of: declaration, in: context)
        let conformances = [
            emitDecode ? "AemiJSONFastDecodable" : nil,
            emitEncode ? "AemiJSONFastEncodable" : nil
        ]
        .compactMap { $0 }
        .joined(separator: ", ")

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
            let decodeBody = emitDecode ? decodeStructMember(props, access: accessPrefix) : ""
            let encodeBody = emitEncode ? encodeStructMember(props, access: accessPrefix) : ""
            return [
                try ExtensionDeclSyntax(
                    """
                    extension \(raw: typeName): \(raw: conformances) {
                        \(raw: decodeBody)
                        \(raw: encodeBody)
                    }
                    """
                )
            ]
        }

        if let enumDecl = declaration.as(EnumDeclSyntax.self) {
            let cases = extractEnumCases(enumDecl, enclosingPrefix: enclosingPrefix)
            guard !cases.isEmpty else { return [] }
            let decodeBody = emitDecode ? decodeEnumMember(cases, access: accessPrefix) : ""
            let encodeBody = emitEncode ? encodeEnumMember(cases, access: accessPrefix) : ""
            return [
                try ExtensionDeclSyntax(
                    """
                    extension \(raw: typeName): \(raw: conformances) {
                        \(raw: decodeBody)
                        \(raw: encodeBody)
                    }
                    """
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

    private static func extractProperties(_ decl: StructDeclSyntax, enclosingPrefix: String?) -> [Property]? {
        let ownNested = nestedTypeNames(in: decl.memberBlock)
        var props: [Property] = []
        for member in decl.memberBlock.members {
            guard let varDecl = member.decl.as(VariableDeclSyntax.self) else { continue }
            let mods = varDecl.modifiers.map(\.name.text)
            if mods.contains("static") || mods.contains("lazy") { continue }

            let customKey = attributeArguments(varDecl.attributes, named: "CodingKey").first.flatMap(stringLiteralValue)
            let aliases = attributeArguments(varDecl.attributes, named: "DecodableAlias").compactMap(stringLiteralValue)
            let macroDefault = attributeArguments(varDecl.attributes, named: "CodableDefault").first
            let bothStrat = attributeArguments(varDecl.attributes, named: "CodableBy").first
            let decStrat = attributeArguments(varDecl.attributes, named: "DecodableBy").first ?? bothStrat
            let encStrat = attributeArguments(varDecl.attributes, named: "EncodableBy").first ?? bothStrat

            for binding in varDecl.bindings {
                if SyntaxExtract.isComputed(binding.accessorBlock) { continue }
                guard let id = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
                guard let typeSyntax = binding.typeAnnotation?.type else { return nil }
                let name = id.text
                let key = customKey ?? (id.identifier?.name ?? name)
                let defaultExpr = macroDefault ?? binding.initializer?.value.trimmedDescription
                let opt = typeSyntax.as(OptionalTypeSyntax.self)
                let baseType = qualifyType(
                    opt?.wrappedType ?? typeSyntax,
                    enclosingPrefix: enclosingPrefix,
                    ownNestedTypes: ownNested
                )
                props.append(
                    Property(
                        name: name,
                        key: key,
                        aliases: aliases,
                        type: opt != nil ? baseType + "?" : baseType,
                        isOptional: opt != nil,
                        wrapped: baseType,
                        defaultExpr: defaultExpr,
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
        for member in decl.memberBlock.members {
            guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
            let customKey = attributeArguments(caseDecl.attributes, named: "CodingKey").first
                .flatMap(stringLiteralValue)
            let aliases = attributeArguments(caseDecl.attributes, named: "DecodableAlias")
                .compactMap(stringLiteralValue)
            for element in caseDecl.elements {
                let name = element.name.text
                let key = customKey ?? name
                var params: [EnumParam] = []
                if let clause = element.parameterClause {
                    for (idx, param) in clause.parameters.enumerated() {
                        let label = param.firstName?.text
                        let encodedKey = label ?? "_\(idx)"
                        let opt = param.type.as(OptionalTypeSyntax.self)
                        let baseType = qualifyType(
                            opt?.wrappedType ?? param.type,
                            enclosingPrefix: enclosingPrefix,
                            ownNestedTypes: ownNested
                        )
                        params.append(
                            EnumParam(
                                label: label,
                                encodedKey: encodedKey,
                                type: opt != nil ? baseType + "?" : baseType,
                                isOptional: opt != nil,
                                wrapped: baseType
                            )
                        )
                    }
                }
                cases.append(EnumCase(name: name, key: key, aliases: aliases, params: params))
            }
        }
        return cases
    }
}
