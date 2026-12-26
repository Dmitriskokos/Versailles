import CWinNative
import Foundation

/// What runs the voices, downloaded with them. Nil: the file is not the one this app knows, and nothing of it ran.
enum VoiceEngine {
    static func onnxruntime(in folder: URL) -> UnsafeMutableRawPointer? { library("libonnxruntime.so", in: folder) }

    /// It is made over the other one, and finds it already loaded.
    static func sherpa(in folder: URL) -> UnsafeMutableRawPointer? {
        onnxruntime(in: folder) == nil ? nil : library("libsherpa-onnx-c-api.so", in: folder)
    }

    private static func library(_ name: String, in folder: URL) -> UnsafeMutableRawPointer? {
        let library = WindowsVoiceModel.engineParts[name].flatMap { versailles_linux_library(nativePath(folder), name, $0) }
        if library == nil { WindowsTrace.log("voice engine: \(name) is not the one this app knows") }
        return library
    }
}

/// The recognizers and the voices of this computer.
enum LinuxSpeech {
    /// Why nothing was heard or said, and what to do, in the language of the person. Nil: the session says it in its own words.
    static func whyItFailed(_ error: any Error) -> String? { nil }
}
