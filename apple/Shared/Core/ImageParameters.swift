import Foundation
import ImageIO

/// Reads the settings Stable Diffusion tools write inside a PNG, in the AUTOMATIC1111 "parameters" layout:
///
///     a lighthouse on a cliff
///     Negative prompt: blurry
///     Steps: 20, Sampler: DPM++ 2M, CFG scale: 7.0, Seed: 42, Size: 512x512, Model: sd-v1-5
///
/// This app writes the same text into every picture it saves (`GalleryStore.parametersText`), so a picture
/// that lost its JSON sidecar, or one made in another tool, can still show its details and be remixed.
///
/// Where the text sits differs: other tools add a PNG text chunk called "parameters", while this app saves
/// through ImageIO, which keeps the PNG description as XMP. Both are read here.
enum ImageParameters {
    /// The details embedded in the PNG at `url`, if it carries any
    static func metadata(at url: URL) -> ImageMetadata? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return metadata(in: data)
    }

    /// The details embedded in PNG file data, if it carries any
    static func metadata(in data: Data) -> ImageMetadata? {
        let texts = textChunks(in: data)
        // Other tools: a text chunk called "parameters" (a few use PNG's standard "Description" keyword)
        for keyword in ["parameters", "Description"] {
            if let text = texts[keyword], let metadata = parse(text) { return metadata }
        }
        // This app's own pictures: ImageIO wrote the description as XMP, and reads it back for us
        if let text = imageIODescription(in: data), let metadata = parse(text) { return metadata }
        return nil
    }

    // MARK: Parameters text

    private static let negativeMarker = "Negative prompt:"

    /// Turns parameters text into the same details a JSON sidecar gives.
    /// nil when the text has neither a settings line nor a negative prompt (so it's just some other description).
    static func parse(_ text: String) -> ImageMetadata? {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // The settings are the last line that starts with "Steps:"; everything above is the two prompts
        let settingsIndex = lines.lastIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("Steps:") }
        let body = Array(lines[..<(settingsIndex ?? lines.count)])
        let negativeIndex = body.firstIndex { $0.hasPrefix(negativeMarker) }
        guard settingsIndex != nil || negativeIndex != nil else { return nil }

        let prompt = body[..<(negativeIndex ?? body.count)].joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var negative = ""
        if let negativeIndex {
            var negativeLines = Array(body[negativeIndex...])
            negativeLines[0] = String(negativeLines[0].dropFirst(negativeMarker.count))
            negative = negativeLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let settings = settingsIndex.map { Self.settings(from: lines[$0]) } ?? [:]

        // Same keys as the sidecar, so there is one way to read details. Numbers are checked here:
        // the text comes from any file a person opens, and "nan" or 1e300 must not reach an Int conversion.
        var json: [String: Any] = ["source": "embedded"]
        if !prompt.isEmpty { json["prompt"] = prompt }
        if !negative.isEmpty { json["negativePrompt"] = negative }
        if let steps = settings["steps"].flatMap({ Int($0) }) { json["steps"] = steps }
        if let guidance = settings["cfg scale"].flatMap({ Double($0) }), guidance.isFinite { json["cfgScale"] = guidance }
        if let seed = settings["seed"].flatMap({ UInt32($0) }) { json["seed"] = Int(seed) }
        if let model = settings["model"], !model.isEmpty { json["model"] = model }
        if let controlNet = settings["controlnet"], !controlNet.isEmpty { json["controlnet"] = controlNet }
        if let sampler = settings["sampler"], !sampler.isEmpty {
            json["sampler"] = samplerName(sampler, schedule: settings["schedule type"])
        }
        if let size = settings["size"]?.lowercased().split(separator: "x"), size.count == 2,
           let width = Int(size[0]), let height = Int(size[1]) {
            json["width"] = width
            json["height"] = height
        }
        if let strength = settings["denoising strength"].flatMap({ Double($0) }), strength.isFinite {
            json["denoisingStrength"] = strength
            json["mode"] = "img2img"
        } else {
            json["mode"] = "txt2img"
        }
        return ImageMetadata(json: json)
    }

    /// `Steps: 20, Sampler: Euler a, Lora hashes: "a: 1, b: 2"` -> ["steps": "20", "sampler": "Euler a", …]
    private static func settings(from line: String) -> [String: String] {
        // Commas inside quotes belong to the value
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        for character in line {
            if character == "\"" { inQuotes.toggle() }
            if character == ",", !inQuotes {
                fields.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        fields.append(current)

        var result: [String: String] = [:]
        for field in fields {
            guard let colon = field.firstIndex(of: ":") else { continue }
            let key = field[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = field[field.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }
            if !key.isEmpty, result[key] == nil { result[key] = value }
        }
        return result
    }

    /// Other tools name samplers the way people read them ("DPM++ 2M Karras", or "DPM++ 2M" with a separate
    /// "Schedule type: Karras"); the app stores its own short names. A sampler the app doesn't have keeps its name.
    private static func samplerName(_ name: String, schedule: String?) -> String {
        func normalized(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "+" }
        }
        var wanted = normalized(name)
        if let schedule, normalized(schedule) == "karras", !wanted.hasSuffix("karras") { wanted += "karras" }
        return SamplerOption.allCases.first { normalized($0.displayName) == wanted }?.metadataName ?? name
    }

    // MARK: PNG text chunks

    /// Keyword -> text for the PNG's tEXt, zTXt and iTXt chunks. Empty for anything that isn't a PNG.
    static func textChunks(in data: Data) -> [String: String] {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard data.count > signature.count, data.prefix(signature.count).elementsEqual(signature) else { return [:] }
        var texts: [String: String] = [:]
        var offset = data.startIndex + signature.count
        // Each chunk: 4-byte length, 4-byte type, the data, 4-byte checksum
        while offset + 8 <= data.endIndex {
            let length = Int(data[offset]) << 24 | Int(data[offset + 1]) << 16 | Int(data[offset + 2]) << 8 | Int(data[offset + 3])
            let type = String(decoding: data[(offset + 4)..<(offset + 8)], as: UTF8.self)
            let start = offset + 8
            guard start + length <= data.endIndex else { break }
            let body = data[start..<(start + length)]
            switch type {
            case "tEXt":
                if let (keyword, text) = splitAtNull(body), let value = string(text) { texts[keyword] = value }
            case "zTXt":
                // keyword, 0, compression method (1 byte), compressed text
                if let (keyword, rest) = splitAtNull(body), let inflated = inflate(rest.dropFirst()), let value = string(inflated) {
                    texts[keyword] = value
                }
            case "iTXt":
                // keyword, 0, compressed? (1 byte), method (1 byte), language, 0, translated keyword, 0, text
                if let (keyword, rest) = splitAtNull(body), rest.count >= 2 {
                    let isCompressed = rest[rest.startIndex] == 1
                    if let (_, afterLanguage) = splitAtNull(rest.dropFirst(2)), let (_, text) = splitAtNull(afterLanguage) {
                        let raw = isCompressed ? inflate(text) : Data(text)
                        if let raw, let value = String(data: raw, encoding: .utf8) { texts[keyword] = value }
                    }
                }
            case "IEND":
                return texts
            default:
                break
            }
            offset = start + length + 4
        }
        return texts
    }

    /// (keyword, the bytes after the first zero byte)
    private static func splitAtNull(_ body: Data) -> (String, Data)? {
        guard let null = body.firstIndex(of: 0), let keyword = string(body[body.startIndex..<null]) else { return nil }
        return (keyword, body[(null + 1)...])
    }

    /// The standard says Latin-1, but many tools write UTF-8; pure ASCII reads the same either way
    private static func string(_ data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// PNG compresses text as a zlib stream: a 2-byte header, deflate data, a 4-byte checksum.
    /// Foundation's .zlib wants only the deflate data in the middle.
    private static func inflate(_ data: Data) -> Data? {
        guard data.count > 6 else { return nil }
        return try? (Data(data.dropFirst(2).dropLast(4)) as NSData).decompressed(using: .zlib) as Data
    }

    private static func imageIODescription(in data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let png = properties[kCGImagePropertyPNGDictionary as String] as? [String: Any] else { return nil }
        return png[kCGImagePropertyPNGDescription as String] as? String
    }
}
