import Foundation

// Defines the shared wire-date contract used by API request and response models.
extension JSONEncoder {
    static let apiEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static func apiEncoderDateString(_ date: Date) -> String {
        let encoder = JSONEncoder.apiEncoder
        guard let json = try? encoder.encode(date),
              let value = String(data: json, encoding: .utf8)
        else { return "" }
        return value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
}

extension JSONDecoder {
    private static let wholeSeconds = Date.ISO8601FormatStyle()
    private static let fractionalSeconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static let apiDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let dateString = try container.decode(String.self)
            if let date = try? fractionalSeconds.parse(dateString) { return date }
            if let date = try? wholeSeconds.parse(dateString) { return date }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Cannot decode date: \(dateString)")
        }
        return decoder
    }()
}
