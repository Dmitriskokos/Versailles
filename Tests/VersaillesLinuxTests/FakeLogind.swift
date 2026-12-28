import CLinux
import Foundation
import Glibc
import Synchronization
@testable import VersaillesLinux

/// `logind`, for tests: the other end of a private way, answering in the shapes of the real one. The id of the session begins with a
/// digit, so its path carries the escape `logind` gives it, and `User.Display` is the pair `(so)`. It plays the bus too, for GLib
/// only hears a program by its name on a bus.
final class FakeLogind: @unchecked Sendable {
    static let root = "/org/freedesktop/login1", user = root + "/user/_1000"
    /// Of the session "2518".
    static let session = root + "/session/_32518"
    static let someoneElses = root + "/session/_32600"
    private static let owner = ":1.2"

    struct State {
        var locked = false, active = true
        /// Whether the user is shown a session yet.
        var isShown = true
        /// False: every question about the session is refused.
        var answers = true
    }

    private(set) var way: SessionBus!
    private nonisolated(unsafe) var connection: OpaquePointer?
    private let state: Mutex<State>

    init(_ initial: State = State()) {
        state = Mutex(initial)
        // Starts the loop that answers.
        _ = SessionBus(connection: nil)
        var ends: [Int32] = [-1, -1]
        socketpair(AF_UNIX, Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue), 0, &ends)
        let server = ends[0], isReady = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let guid = g_dbus_generate_guid()
            // 2: the side that asks who the other is. 16: nothing is heard before there is who answers.
            self.connection = Self.connection(over: server, guid: guid, flags: 2 | 16)
            g_free(guid)
            self.listen()
            isReady.signal()
        }
        // 1: the side that says who it is. 8: to a bus, which it greets before anything.
        way = SessionBus(connection: Self.connection(over: ends[1], guid: nil, flags: 1 | 8))
        isReady.wait()
    }

    private static func connection(over end: Int32, guid: UnsafeMutablePointer<gchar>?, flags: UInt32) -> OpaquePointer? {
        let socket = g_socket_new_from_fd(end, nil)!
        let stream = g_socket_connection_factory_create_connection(socket)!
        defer {
            g_object_unref(UnsafeMutableRawPointer(stream))
            g_object_unref(UnsafeMutableRawPointer(socket))
        }
        return UnsafeMutableRawPointer(stream).withMemoryRebound(to: GIOStream.self, capacity: 1) {
            g_dbus_connection_new_sync($0, guid, GDBusConnectionFlags(rawValue: flags), nil, nil, nil)
        }
    }

    func change(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }

    private func listen() {
        let node = g_dbus_node_info_new_for_xml("""
            <node>
              <interface name="org.freedesktop.DBus">
                <method name="Hello"><arg type="s" direction="out"/></method>
                <method name="AddMatch"><arg type="s" direction="in"/></method>
                <method name="RemoveMatch"><arg type="s" direction="in"/></method>
                <method name="GetNameOwner"><arg type="s" direction="in"/><arg type="s" direction="out"/></method>
              </interface>
              <interface name="org.freedesktop.login1.Manager">
                <method name="GetUser"><arg type="u" direction="in"/><arg type="o" direction="out"/></method>
                <method name="GetSession"><arg type="s" direction="in"/><arg type="o" direction="out"/></method>
                <method name="GetSessionByPID"><arg type="u" direction="in"/><arg type="o" direction="out"/></method>
              </interface>
              <interface name="org.freedesktop.login1.User"><property name="Display" type="(so)" access="read"/></interface>
              <interface name="org.freedesktop.login1.Session">
                <property name="LockedHint" type="b" access="read"/>
                <property name="Active" type="b" access="read"/>
              </interface>
            </node>
            """, nil)
        var table = GDBusInterfaceVTable()
        // With no `get_property`, the questions about the properties come here too.
        table.method_call = { _, _, path, _, method, values, invocation, context in
            Unmanaged<FakeLogind>.fromOpaque(context!).takeUnretainedValue()
                .serve(String(cString: path!), String(cString: method!), BusValue(values!), invocation!)
        }
        let login = "org.freedesktop.login1."
        for (path, name) in [("/org/freedesktop/DBus", "org.freedesktop.DBus"), (Self.root, login + "Manager"), (Self.user, login + "User"),
                             (Self.session, login + "Session")] {
            g_dbus_connection_register_object(connection, path, g_dbus_node_info_lookup_interface(node, name), &table,
                                              Unmanaged.passRetained(self).toOpaque(), { Unmanaged<FakeLogind>.fromOpaque($0!).release() }, nil)
        }
        g_dbus_connection_start_message_processing(connection)
    }

    private func serve(_ path: String, _ method: String, _ values: BusValue, _ invocation: OpaquePointer) {
        let now = state.withLock { $0 }
        func answer(_ type: String, _ text: String) {
            g_dbus_method_invocation_return_value(invocation, g_variant_parse(g_variant_type_new(type), text, nil, nil, nil))
        }
        func refuse() { g_dbus_method_invocation_return_dbus_error(invocation, "org.freedesktop.login1.NoSessionForPID", "No") }
        switch method {
        case "Hello": answer("(s)", "(':1.1',)")
        case "AddMatch", "RemoveMatch": g_dbus_method_invocation_return_value(invocation, nil)
        case "GetNameOwner": answer("(s)", "('\(Self.owner)',)")
        case "GetUser": answer("(o)", "(objectpath '\(Self.user)',)")
        case "GetSession" where values[0]?.text == "2518": answer("(o)", "(objectpath '\(Self.session)',)")
        // A process of the systemd of the user is in no session.
        case "GetSession", "GetSessionByPID": refuse()
        case "Get" where path == Self.user:
            answer("(v)", now.isShown ? "(<('2518', objectpath '\(Self.session)')>,)" : "(<('', objectpath '/')>,)")
        case "GetAll" where now.answers: answer("(a{sv})", "({'LockedHint': <\(now.locked)>, 'Active': <\(now.active)>},)")
        default: refuse()
        }
    }

    private func emit(_ path: String, _ interface: String, _ member: String, _ type: String, _ text: String?) {
        let message = g_dbus_message_new_signal(path, interface, member)!
        defer { g_object_unref(UnsafeMutableRawPointer(message)) }
        g_dbus_message_set_sender(message, Self.owner)
        if let text { g_dbus_message_set_body(message, g_variant_parse(g_variant_type_new(type), text, nil, nil, nil)) }
        g_dbus_connection_send_message(connection, message, GDBusSendMessageFlags(rawValue: 0), nil, nil)
    }

    /// `loginctl lock-session` and `unlock-session`: a request, told by the session.
    func tell(_ member: String, from path: String = FakeLogind.session) {
        emit(path, "org.freedesktop.login1.Session", member, "", nil)
    }

    func sleeps(_ isGoing: Bool) {
        emit(Self.root, "org.freedesktop.login1.Manager", "PrepareForSleep", "(b)", "(\(isGoing),)")
    }

    /// What GNOME (`LockedHint`) and the seat (`Active`) change, and how `logind` says it.
    func set(locked: Bool? = nil, active: Bool? = nil) {
        state.withLock {
            $0.locked = locked ?? $0.locked
            $0.active = active ?? $0.active
        }
        let changed = [locked.map { "'LockedHint': <\($0)>" }, active.map { "'Active': <\($0)>" }].compactMap { $0 }.joined(separator: ", ")
        emit(Self.session, "org.freedesktop.DBus.Properties", "PropertiesChanged", "(sa{sv}as)",
             "('org.freedesktop.login1.Session', {\(changed)}, @as [])")
    }

    /// The session is ready and shown to its user.
    func shows() {
        state.withLock { $0.isShown = true }
        emit(Self.user, "org.freedesktop.DBus.Properties", "PropertiesChanged", "(sa{sv}as)",
             "('org.freedesktop.login1.User', {'Display': <('2518', objectpath '\(Self.session)')>}, @as [])")
    }
}
