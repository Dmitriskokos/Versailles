import CLinux
import Foundation
import Glibc
import Synchronization
@testable import VersaillesLinux

/// A service of the desktop or of the computer, for tests: the other end of a private D-Bus, with the objects the test names. It writes down
/// what it is asked, and answers with what the test writes, as GLib writes values. Nil refuses.
final class FakeService: @unchecked Sendable {
    typealias Answer = @Sendable (_ path: String, _ method: String, _ arguments: BusValue) -> String?
    /// The answer of a service that hangs: none at all.
    static let silence = "silence"

    /// What to give to the code under test in place of the bus of the computer.
    let bus: SessionBus
    private nonisolated(unsafe) var connection: OpaquePointer?
    private let answer: Answer
    private let asked = Mutex<[String]>([])
    var everythingAsked: [String] { asked.withLock { $0 } }

    /// - Parameter objects: what is at each path, as an XML node with its interfaces.
    init(_ objects: [(path: String, node: String)], answer: @escaping Answer) {
        self.answer = answer
        var ends: [Int32] = [-1, -1]
        socketpair(AF_UNIX, Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue), 0, &ends)
        // Each side waits for the other to say who it is.
        let server = ends[0], isReady = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var other: OpaquePointer?
        Thread.detachNewThread {
            let stream = g_socket_connection_factory_create_connection(g_socket_new_from_fd(server, nil)!)!
            let guid = g_dbus_generate_guid()
            // 2: the side that asks who the other is. 16: nothing is heard before there is who answers.
            other = UnsafeMutableRawPointer(stream).withMemoryRebound(to: GIOStream.self, capacity: 1) {
                g_dbus_connection_new_sync($0, guid, GDBusConnectionFlags(rawValue: 2 | 16), nil, nil, nil)
            }
            g_free(guid)
            isReady.signal()
        }
        bus = SessionBus(connection: ShellChannel.connect(ends[1], to: getpid()))
        isReady.wait()
        connection = other
        for object in objects { register(object.path, object.node) }
        g_dbus_connection_start_message_processing(connection)
    }

    private func register(_ path: String, _ node: String) {
        let parsed = g_dbus_node_info_new_for_xml(node, nil)!
        var table = GDBusInterfaceVTable()
        // Without its own way to read and write a property, those calls come here too.
        table.method_call = { _, _, path, _, method, values, invocation, context in
            Unmanaged<FakeService>.fromOpaque(context!).takeUnretainedValue()
                .serve(String(cString: path!), String(cString: method!), BusValue(values!), invocation!)
        }
        var index = 0
        while let interface = parsed.pointee.interfaces[index] {
            g_dbus_connection_register_object(connection, path, interface, &table, Unmanaged.passRetained(self).toOpaque(),
                                              { Unmanaged<FakeService>.fromOpaque($0!).release() }, nil)
            index += 1
        }
    }

    private func serve(_ path: String, _ method: String, _ arguments: BusValue, _ invocation: OpaquePointer) {
        asked.withLock { $0.append(method) }
        guard let text = answer(path, method, arguments) else {
            return g_dbus_method_invocation_return_dbus_error(invocation, "org.freedesktop.DBus.Error.AccessDenied", "No")
        }
        guard text != Self.silence else { return }
        g_dbus_method_invocation_return_value(invocation, g_variant_parse(nil, text, nil, nil, nil))
    }
}
