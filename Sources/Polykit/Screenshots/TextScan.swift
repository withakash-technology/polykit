import AppKit
import os
import Vision

/// On-device text recognition, QR reading and detection of private details. Nothing leaves the Mac.
enum TextScan {
    private struct Scan: Codable {
        var text: String
        var secrets: [CGRect]
    }

    private static func recognize(_ image: CGImage, _ level: VNRequestTextRecognitionLevel) throws -> Scan {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        var scan = Scan(text: "", secrets: [])
        for line in request.results ?? [] {
            guard let text = line.topCandidates(1).first else { continue }
            scan.text += (scan.text.isEmpty ? "" : "\n") + text.string
            scan.secrets += secretRanges(in: text.string).map { range in
                // Without an exact box, cover the whole line rather than nothing.
                let box = (try? text.boundingBox(for: range))?.boundingBox ?? line.boundingBox
                let r = CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
                return r.insetBy(dx: -r.height * 0.25, dy: -r.height * 0.15)
            }
        }
        return scan
    }

    // MARK: Accurate recognition
    // It can block for minutes while macOS compiles its model, and then every other text request in the same
    // process blocks too. So it runs in a second copy of this program, one at a time. After 6 seconds the fast
    // level answers instead, and keeps answering until the stuck copy is done.

    nonisolated(unsafe) private static var hasHelper = false
    private static let helperQueue = DispatchQueue(label: "polykit.ocr", qos: .userInitiated)
    private static let stuck = OSAllocatedUnfairLock(initialState: false)

    /// Call this first in main.swift. In the second copy it reads an image, prints the result and exits.
    /// Without this call only the fast level is used.
    static func runHelperIfAsked() {
        guard CommandLine.arguments.dropFirst().first == "--ocr" else { hasHelper = true; return }
        guard let source = CGImageSourceCreateWithData(FileHandle.standardInput.readDataToEndOfFile() as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let result = try? JSONEncoder().encode(recognize(image, .accurate)) else { exit(1) }
        FileHandle.standardOutput.write(result)
        exit(0)
    }

    private static func askHelper(_ image: CGImage) throws -> Scan {
        guard let png = Output.png(Shot(image: image, scale: 1)) else { throw CocoaError(.fileWriteUnknown) }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = Bundle.main.executableURL
        process.arguments = ["--ocr"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) // A crashed helper must not end the app.
        try process.run()
        try? input.fileHandleForWriting.write(contentsOf: png)
        try? input.fileHandleForWriting.close()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return try JSONDecoder().decode(Scan.self, from: result)
    }

    private static func scan(_ image: CGImage) async throws -> Scan {
        try await withCheckedThrowingContinuation { done in
            let fast = { @Sendable in done.resume(with: Result { try recognize(image, .fast) }) }
            let background = DispatchQueue.global(qos: .userInitiated)
            guard hasHelper, !stuck.withLock({ $0 }) else { return background.async(execute: fast) }

            nonisolated(unsafe) var answered = false // Guarded by the lock.
            helperQueue.async {
                let late = stuck.withLock { _ in answered }
                let result = late ? nil : try? askHelper(image)
                let first = stuck.withLock { isStuck in
                    isStuck = false
                    defer { answered = true }
                    return !answered
                }
                guard first else { return }
                if let result { done.resume(returning: result) } else { fast() }
            }
            background.asyncAfter(deadline: .now() + 6) {
                let first = stuck.withLock { isStuck in
                    guard !answered else { return false }
                    answered = true
                    isStuck = true
                    return true
                }
                if first { fast() }
            }
        }
    }

    static func text(in image: CGImage) async -> String { (try? await scan(image))?.text ?? "" }

    static func codes(in image: CGImage) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let request = VNDetectBarcodesRequest()
            try? VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap(\.payloadStringValue)
        }.value
    }

    /// Areas holding private details, in pixels from the top left.
    static func secretAreas(in image: CGImage) async -> [CGRect] { await findSecrets(in: image) ?? [] }

    /// The same, but nil when the image couldn't be read, which isn't the same as finding nothing.
    static func findSecrets(in image: CGImage) async -> [CGRect]? { try? await scan(image).secrets }

    private static let patterns: [NSRegularExpression] = [
        #"[A-Z0-9._%+\-]+\s?@\s?[A-Z0-9\-]+(\.[A-Z0-9\-]+)*\.[A-Z]{2,}"#,                     // email
        #"\b(sk|pk|rk)[-_][A-Z0-9_\-]{12,}"#,                                                 // OpenAI, Anthropic, Stripe
        #"\b(gh[pousr]_|github_pat_|glpat-|xox[abprs]-|AIza|hf_|npm_)[A-Z0-9_\-]{10,}"#,
        #"\b(AKIA|ASIA)[A-Z0-9]{12,}"#,                                                       // AWS
        #"\beyJ[A-Z0-9_\-]{8,}\.[A-Z0-9_\-]+(\.[A-Z0-9_\-]+)?"#,                              // JWT
        #"\b(?=[A-Z0-9_\-]*[0-9])(?=[A-Z0-9_\-]*[A-Z])[A-Z0-9_\-]{32,}\b"#,                   // long random token
        #"(?<=password|passwd|secret|token|(api|access|secret|private)[ _\-]?key)["']?\s*[:=]\s*\S+"#,
        // Phones: Bangladeshi, international, 3-3-4, and other national numbers that start with 0 (but not dates).
        #"(?<!\w)(\+?88[ \-]?)?\(?0\)?[ \-]?1[ \-]?[3-9]([ \-]?\d){8}(?!\w)"#,
        #"(?<!\w)\+\(?\d([ \-().]{0,3}\d){8,14}(?!\w)"#,
        #"(?<!\w)(?<!\d[.\-])(1[ \-.]|1(?=\())?(\(\d{3}\) ?|\d{3}[ \-.])\d{3}[ \-.]\d{4}(?!\w|[.\-]\d)"#,
        #"(?<!\w)(?<!\d[.,:/\-])(?!\d\d[ \-]\d\d[ \-]\d{4}\b)\(?0\d([ \-()]{0,2}\d){7,13}(?!\w)"#,
    ].map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    /// Shapes a card number can have. The first digit and the checksum rule out most other numbers.
    private static let cards: [NSRegularExpression] = [
        #"(?<!\w)(?<!\d\.)[2-6]\d{12,18}(?!\w)"#,
        #"(?<!\w)(?<!\d\.)[2-6]\d{3}([ \-])\d{4}\1\d{4}\1\d{4}(?!\w)"#,
        #"(?<!\w)(?<!\d\.)[2-6]\d{3}([ \-])\d{4}\1\d{4}\1\d{4}\1\d{3}(?!\w)"#,
        #"(?<!\w)(?<!\d\.)3\d{3}([ \-])\d{6}\1\d{4,5}(?!\w)"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    static func secretRanges(in text: String) -> [Range<String.Index>] {
        func find(_ list: [NSRegularExpression]) -> [Range<String.Index>] {
            let all = NSRange(text.startIndex..., in: text)
            return list.flatMap { $0.matches(in: text, range: all) }.compactMap { Range($0.range, in: text) }
        }
        let found = (find(patterns) + find(cards).filter { passesChecksum(text[$0]) }).sorted { $0.lowerBound < $1.lowerBound }
        // Several patterns can match the same text. Join those into one range.
        return found.reduce(into: []) { merged, next in
            if let last = merged.last, next.lowerBound < last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, next.upperBound)
            } else {
                merged.append(next)
            }
        }
    }

    private static func passesChecksum(_ s: Substring) -> Bool {
        let sum = s.compactMap(\.wholeNumberValue).reversed().enumerated().reduce(0) { total, item in
            guard item.offset % 2 == 1 else { return total + item.element }
            let doubled = item.element * 2
            return total + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum % 10 == 0
    }
}
