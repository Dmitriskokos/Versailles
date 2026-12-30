import Foundation
import VersaillesRuntime
import WinSDK

/// Version 10 of the optional native recognizer. Each utterance owns its decoder.
/// Load only the library next to this executable. No microphone data goes through a web endpoint.
final class TinyRussianASR: ParakeetTranscribing, @unchecked Sendable {
    private typealias Handle = UnsafeMutableRawPointer
    private typealias Text = UnsafePointer<CChar>
    private typealias Version = @convention(c) () -> UInt32
    private typealias Load = @convention(c) (Text, Text, UnsafeMutablePointer<CChar>?, Int) -> Handle?
    private typealias Threads = @convention(c) (Handle, UInt32) -> Void
    private typealias Create = @convention(c) (Handle, Text, UInt32, UnsafeMutablePointer<CChar>?, Int) -> Handle?
    private typealias Context = @convention(c) (Handle, Text?, Text?, Text?, Float) -> Void
    private typealias Push = @convention(c) (Handle, UnsafePointer<Float>?, Int) -> Void
    private typealias Next = @convention(c) (Handle) -> Text?
    private typealias Action = @convention(c) (Handle) -> Void
    private let library: HMODULE
    private let model: Handle
    private let create: Create
    private let context: Context
    private let push: Push
    private let finish: Action
    private let next: Next
    private let releaseFile: Action
    private let releaseModel: Action
    private struct Word: Decodable { let text: String; let join: Bool? }
    enum Failure: Error { case create, invalidInput }

    static let shared: TinyRussianASR? = {
        guard ConfiguredProvider.basaltSession, let exe = Bundle.main.executableURL else { return nil }
        return TinyRussianASR(folder: exe.deletingLastPathComponent())
    }()

    init?(folder: URL) {
        let dll = folder.appendingPathComponent("tinyasr.dll").path
        guard let lib = dll.withCString(encodedAs: UTF16.self, { LoadLibraryExW($0, nil, DWORD(LOAD_LIBRARY_SEARCH_SYSTEM32)) }) else { return nil }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            guard let address = name.withCString({ GetProcAddress(lib, $0) }) else { return nil }
            return unsafeBitCast(address, to: T.self)
        }
        let net = folder.appendingPathComponent("en-ru-uk.tzf").path
        let vad = folder.appendingPathComponent("silero_vad.onnx").path
        guard let version = symbol("tinyasr_version", Version.self), version() == 10,
              let load = symbol("tinyasr_load_file", Load.self),
              let threads = symbol("tinyasr_set_threads", Threads.self),
              let create = symbol("tinyasr_file_new", Create.self),
              let context = symbol("tinyasr_file_set_context", Context.self),
              let push = symbol("tinyasr_file_push", Push.self),
              let finish = symbol("tinyasr_file_finish", Action.self),
              let next = symbol("tinyasr_file_next", Next.self),
              let release = symbol("tinyasr_file_free", Action.self),
              let free = symbol("tinyasr_free", Action.self),
              let model = net.withCString({ a in vad.withCString { b in load(a, b, nil, 0) } }) else {
            FreeLibrary(lib)
            return nil
        }
        threads(model, 4)
        library = lib
        self.model = model
        self.create = create
        self.context = context
        self.push = push
        self.finish = finish
        self.next = next
        releaseFile = release
        releaseModel = free
    }

    deinit {
        releaseModel(model)
        FreeLibrary(library)
    }

    func transcribe(_ samples: [Float]) async throws -> (text: String, confidence: Double?) {
        try Task.checkCancellation()
        guard !samples.isEmpty else { return ("", nil) }
        guard samples.allSatisfy({ $0.isFinite }) else { throw Failure.invalidInput }
        guard let file = "ru".withCString({ create(model, $0, 4, nil, 0) }) else { throw Failure.create }
        defer { releaseFile(file) }
        "Джарвис".withCString { context(file, $0, nil, nil, 1.5) }
        var text = ""
        func drain() throws {
            while let pointer = next(file) {
                try Task.checkCancellation()
                let bytes = Data(bytes: pointer, count: Int(strlen(pointer)))
                for word in try JSONDecoder().decode([Word].self, from: bytes) {
                    if !text.isEmpty && word.join != true { text += " " }
                    text += word.text
                }
            }
        }
        for start in stride(from: 0, to: samples.count, by: 16000) {
            try Task.checkCancellation()
            samples.withUnsafeBufferPointer { b in
                push(file, b.baseAddress?.advanced(by: start), min(16000, b.count - start))
            }
            try drain()
        }
        finish(file)
        try drain()
        return (text, nil)
    }
}
