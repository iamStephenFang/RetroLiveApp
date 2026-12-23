import Foundation

// The app's localization layer is irrelevant to protocol validation on macOS.
enum L10n {
    static func format(_ key: String, _ arguments: CVarArg...) -> String { key }
}

guard CommandLine.arguments.count == 2,
      let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])) else {
    exit(64)
}
do {
    _ = try ManifestParser().parse(data)
} catch ManifestParserError.unsupportedSchemaVersion {
    exit(2)
} catch {
    exit(1)
}
