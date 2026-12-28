import CLinux
import Foundation
import Glibc
import Synchronization
import VersaillesCore
@testable import VersaillesLinux

/// A program on the accessibility bus: a window with many labels, on a private way. It answers one question at a time, in the order
/// they came, a moment each, and counts them.
final class FakeProgram: Sendable {
    struct Count: Sendable { var asked = 0, answered = 0 }

    /// For `AccessibilityBus(way:)`.
    let way: SessionBus
    let window = Accessible(program: ":1.9", path: "/a/window")
    /// Not in the window: what something else asks about while the window is read.
    let other = Accessible(program: ":1.9", path: "/a/other")
    private let labels: Int
    /// The labels are inside boxes of this many; nil: in the window itself.
    private let group: Int?
    /// What each thing is called, by its path.
    private let name: @Sendable (String) -> String
    /// The ones that never answer, and the ones that say they are not there.
    private let silent: Set<String>, gone: Set<String>
    private let pace: useconds_t
    private let count = Mutex(Count())
    private let inTurn = DispatchQueue(label: "fake.program")
    private let heard: @Sendable (_ method: String, Count) -> Void
    /// The address of the web page a thing is, by its path; nil: it is no page.
    private let address: @Sendable (String) -> String?

    var counted: Count { count.withLock { $0 } }

    /// - Parameter pace: what each answer takes, in microseconds.
    /// - Parameter heard: told of each question once it is answered.
    init(labels: Int, inGroupsOf group: Int? = nil, pace: useconds_t = 1_000, silent: Set<String> = [], gone: Set<String> = [],
         heard: @escaping @Sendable (_ method: String, Count) -> Void = { _, _ in },
         name: @escaping @Sendable (String) -> String = { _ in "Label" },
         address: @escaping @Sendable (String) -> String? = { _ in nil }) {
        (self.labels, self.heard, self.address) = (labels, heard, address)
        (self.group, self.pace, self.silent, self.gone, self.name) = (group, pace, silent, gone, name)
        var ends: [Int32] = [-1, -1]
        socketpair(AF_UNIX, Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue), 0, &ends)
        // Each side waits for the other to say who it is.
        let server = ends[0], isReady = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var other: OpaquePointer?
        Thread.detachNewThread {
            let socket = g_socket_new_from_fd(server, nil)!
            let stream = g_socket_connection_factory_create_connection(socket)!
            let guid = g_dbus_generate_guid()
            // 2: the side that asks who the other is. 16: nothing is heard before there is who answers.
            other = UnsafeMutableRawPointer(stream).withMemoryRebound(to: GIOStream.self, capacity: 1) {
                g_dbus_connection_new_sync($0, guid, GDBusConnectionFlags(rawValue: 2 | 16), nil, nil, nil)
            }
            g_free(guid)
            isReady.signal()
        }
        way = SessionBus(connection: ShellChannel.connect(ends[1], to: getpid()))
        isReady.wait()
        g_dbus_connection_add_filter(other, { connection, message, isIncoming, context in
            guard isIncoming != 0, let message, g_dbus_message_get_message_type(message) == G_DBUS_MESSAGE_TYPE_METHOD_CALL else { return message }
            Unmanaged<FakeProgram>.fromOpaque(context!).takeUnretainedValue().take(message, on: connection!)
            return nil
        }, Unmanaged.passRetained(self).toOpaque(), { Unmanaged<FakeProgram>.fromOpaque($0!).release() })
        g_dbus_connection_start_message_processing(other)
    }

    private func take(_ message: OpaquePointer, on connection: OpaquePointer) {
        count.withLock { $0.asked += 1 }
        nonisolated(unsafe) let (message, connection) = (message, connection)
        inTurn.async {
            let path = String(cString: g_dbus_message_get_path(message))
            guard !self.silent.contains(path) else { return g_object_unref(UnsafeMutableRawPointer(message)) }
            usleep(self.pace)
            let method = String(cString: g_dbus_message_get_member(message))
            let reply: OpaquePointer
            if !self.gone.contains(path), let text = self.answer(method, at: path) {
                reply = g_dbus_message_new_method_reply(message)
                g_dbus_message_set_body(reply, g_variant_parse(nil, text, nil, nil, nil))
            } else {
                reply = g_dbus_message_new_method_error_literal(message, "org.freedesktop.DBus.Error.UnknownMethod", "No")
            }
            let counted = self.count.withLock { $0.answered += 1; return $0 }
            g_dbus_connection_send_message(connection, reply, GDBusSendMessageFlags(rawValue: 0), nil, nil)
            g_object_unref(UnsafeMutableRawPointer(reply))
            g_object_unref(UnsafeMutableRawPointer(message))
            self.heard(method, counted)
        }
    }

    private func answer(_ method: String, at path: String) -> String? {
        let isWindow = path == window.path
        switch method {
        // Showing and visible.
        case "GetState": return "([uint32 \(1 << 25 | 1 << 30), 0],)"
        case "GetRole": return "(uint32 \(isWindow ? AccessibleKind.frame : address(path) != nil ? AccessibleKind.webDocument : path.hasPrefix("/g/") ? 39 : 29),)"
        case "GetInterfaces": return "(['org.a11y.atspi.Accessible'],)"
        case "GetExtents": return "((0, 0, 100, 100),)"
        case "GetChildren":
            let paths: [String]
            if let group, isWindow {
                paths = (0..<(labels + group - 1) / group).map { "/g/\($0)" }
            } else if let group, path.hasPrefix("/g/"), let box = Int(path.dropFirst(3)) {
                paths = (box * group..<min(labels, (box + 1) * group)).map { "/a/\($0)" }
            } else {
                paths = isWindow ? (0..<labels).map { "/a/\($0)" } : []
            }
            guard !paths.isEmpty else { return "(@a(so) [],)" }
            return "([" + paths.map { "('\(window.program)', objectpath '\($0)')" }.joined(separator: ", ") + "],)"
        case "GetAttributeValue": return address(path).map { "('\($0)',)" }
        case "Get": return "(<'\(name(path))'>,)"
        default: return nil
        }
    }
}
