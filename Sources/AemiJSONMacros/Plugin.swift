import AemiMacroSupport
import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxMacros

@main
struct AemiJSONMacrosPlugin: CompilerPlugin {
    private static let fastCodableMacros: [any Macro.Type] = [
        JSONCodableMacro.self, JSONDecodableMacro.self, JSONEncodableMacro.self,
        CodingKeyMarkerMacro.self, CodableDefaultMarkerMacro.self, DecodableAliasMarkerMacro.self,
        CodableByMarkerMacro.self, DecodableByMarkerMacro.self, EncodableByMarkerMacro.self
    ]

    private static let schemaMacros: [any Macro.Type] = [
        SchemableMacro.self, SchemaNumberMacro.self, SchemaStringMacro.self,
        SchemaEnumMacro.self, SchemaInfoMacro.self
    ]

    var providingMacros: [any Macro.Type] { Self.fastCodableMacros + Self.schemaMacros }
}

protocol NoOpPeerMacro: PeerMacro {}

extension NoOpPeerMacro {
    static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] { [] }
}

struct CodingKeyMarkerMacro: NoOpPeerMacro {}
struct CodableDefaultMarkerMacro: NoOpPeerMacro {}
struct DecodableAliasMarkerMacro: NoOpPeerMacro {}
struct CodableByMarkerMacro: NoOpPeerMacro {}
struct DecodableByMarkerMacro: NoOpPeerMacro {}
struct EncodableByMarkerMacro: NoOpPeerMacro {}

protocol JSONFastExtensionMacro: ExtensionMacro {
    static var macroName: String { get }
    static var emitDecode: Bool { get }
    static var emitEncode: Bool { get }
}

extension JSONFastExtensionMacro {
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
            macroName: macroName,
            emitDecode: emitDecode,
            emitEncode: emitEncode,
            in: context
        )
    }
}

struct JSONCodableMacro: JSONFastExtensionMacro {
    static let macroName = "JSONCodable"
    static let emitDecode = true
    static let emitEncode = true
}

struct JSONDecodableMacro: JSONFastExtensionMacro {
    static let macroName = "JSONDecodable"
    static let emitDecode = true
    static let emitEncode = false
}

struct JSONEncodableMacro: JSONFastExtensionMacro {
    static let macroName = "JSONEncodable"
    static let emitDecode = false
    static let emitEncode = true
}
