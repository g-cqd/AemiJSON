import AemiMacroSupport
import SwiftCompilerPlugin
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

@main
struct AemiJSONMacrosPlugin: CompilerPlugin {
    let providingMacros: [any Macro.Type] = [
        JSONCodableMacro.self,
        JSONDecodableMacro.self,
        JSONEncodableMacro.self,
        CodingKeyMarkerMacro.self,
        CodableDefaultMarkerMacro.self,
        DecodableAliasMarkerMacro.self,
        CodableByMarkerMacro.self,
        DecodableByMarkerMacro.self,
        EncodableByMarkerMacro.self,
        SchemableMacro.self,
        SchemaNumberMacro.self,
        SchemaStringMacro.self,
        SchemaEnumMacro.self,
        SchemaInfoMacro.self
    ]
}

struct CodingKeyMarkerMacro: PeerMacro {
    static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] { [] }
}

struct CodableDefaultMarkerMacro: PeerMacro {
    static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] { [] }
}

struct DecodableAliasMarkerMacro: PeerMacro {
    static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] { [] }
}

struct CodableByMarkerMacro: PeerMacro {
    static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] { [] }
}

struct DecodableByMarkerMacro: PeerMacro {
    static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] { [] }
}

struct EncodableByMarkerMacro: PeerMacro {
    static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] { [] }
}

struct JSONCodableMacro: ExtensionMacro {
    static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        try JSONCodableCodegen.expand(
            node: node,
            declaration: declaration,
            type: type,
            macroName: "JSONCodable",
            emitDecode: true,
            emitEncode: true,
            in: context
        )
    }
}

struct JSONDecodableMacro: ExtensionMacro {
    static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        try JSONCodableCodegen.expand(
            node: node,
            declaration: declaration,
            type: type,
            macroName: "JSONDecodable",
            emitDecode: true,
            emitEncode: false,
            in: context
        )
    }
}

struct JSONEncodableMacro: ExtensionMacro {
    static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        try JSONCodableCodegen.expand(
            node: node,
            declaration: declaration,
            type: type,
            macroName: "JSONEncodable",
            emitDecode: false,
            emitEncode: true,
            in: context
        )
    }
}
