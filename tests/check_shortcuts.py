"""Check global shortcuts against a private portal, without desktop consent dialogs."""
import os
from pathlib import Path
import subprocess
import shutil
import sys
import time
import tempfile

if "--inside" not in sys.argv:
    raise SystemExit(subprocess.call(
        ["dbus-run-session", "--", sys.executable, __file__, "--inside"], timeout=30))

from gi.repository import Gio, GLib

BINARY = Path(__file__).resolve().parents[1] / ".obj/test-shortcuts"
BUS = "org.freedesktop.portal.Desktop"
PATH = "/org/freedesktop/portal/desktop"
IFACE = "org.freedesktop.portal.GlobalShortcuts"
XML = """<node>
<interface name="org.freedesktop.host.portal.Registry">
<method name="Register"><arg type="s" direction="in"/><arg type="a{sv}" direction="in"/></method>
</interface>
<interface name="org.freedesktop.portal.GlobalShortcuts">
<method name="ConfigureShortcuts"><arg type="o" direction="in"/><arg type="s" direction="in"/><arg type="a{sv}" direction="in"/></method>
<method name="CreateSession"><arg type="a{sv}" direction="in"/><arg type="o" direction="out"/></method>
<method name="BindShortcuts"><arg type="o" direction="in"/><arg type="a(sa{sv})" direction="in"/><arg type="s" direction="in"/><arg type="a{sv}" direction="in"/><arg type="o" direction="out"/></method>
</interface>
</node>"""
CLOSE_XML = """<node><interface name="org.freedesktop.portal.Session">
<method name="Close"/></interface><interface name="org.freedesktop.portal.Request">
<method name="Close"/></interface></node>"""
connection = Gio.bus_get_sync(Gio.BusType.SESSION, None)
connection.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                     GLib.Variant("(su)", (BUS, 0)), GLib.VariantType("(u)"), Gio.DBusCallFlags.NONE, -1, None)
scenario = ""
methods = []
registrations = []
closed = []
session = ""


def close_call(conn, sender, path, interface, method, parameters, invocation):
    """Record cleanup requests while the client keeps dispatching its main loop."""
    closed.append(interface.rsplit(".", 1)[-1])
    invocation.return_value(GLib.Variant("()", ()))


def emit_activation(sender, target, action):
    """Send an activation for either the correct or an unrelated session/action."""
    connection.emit_signal(sender, PATH, IFACE, "Activated",
                           GLib.Variant("(osta{sv})", (target, action, 1, {})))


def method_call(conn, sender, path, interface, method, parameters, invocation):
    """Validate wire arguments and deliver responses before or after method replies."""
    global session
    methods.append(method)
    values = parameters.unpack()
    if method == "Register":
        assert values == ("com.cowlark.StudioRecorder", {})
        assert metadata.exists(), "Metadata must be published before registration"
        entry = GLib.KeyFile()
        entry.load_from_file(str(metadata), GLib.KeyFileFlags.NONE)
        assert entry.get_string("Desktop Entry", "Name") == "StudioRecorder"
        assert entry.get_boolean("Desktop Entry", "NoDisplay")
        assert entry.get_boolean("Desktop Entry", "X-StudioRecorder-Generated")
        assert str(BINARY) in entry.get_string("Desktop Entry", "Exec")
        if scenario == "legacy":
            invocation.return_dbus_error("org.freedesktop.DBus.Error.UnknownMethod", "Old portal")
        else:
            invocation.return_value(GLib.Variant("()", ()))
        return
    assert methods[0] == "Register"
    if method == "ConfigureShortcuts":
        assert values == (session, "", {})
        if scenario == "configure-legacy":
            invocation.return_dbus_error("org.freedesktop.DBus.Error.UnknownMethod", "Old portal")
        elif scenario == "configure-denied":
            invocation.return_dbus_error("org.freedesktop.DBus.Error.AccessDenied", "Configuration denied")
        else:
            # Only this session's actual trigger should update the preferences label.
            conn.emit_signal(sender, PATH, IFACE, "ShortcutsChanged", GLib.Variant(
                "(oa(sa{sv}))", (session + "_other", [("toggle-recording", {"trigger_description": GLib.Variant("s", "Wrong shortcut")})])))
            conn.emit_signal(sender, PATH, IFACE, "ShortcutsChanged", GLib.Variant(
                "(oa(sa{sv}))", (session, [("toggle-recording", {"trigger_description": GLib.Variant("s", "Ctrl+Alt+R")})])))
            invocation.return_value(GLib.Variant("()", ()))
        return
    options = values[-1]
    sender_path = sender[1:].replace(".", "_")
    request_path = f"{PATH}/request/{sender_path}/{options['handle_token']}"
    registrations.append(conn.register_object(request_path, close_info.interfaces[1], close_call, None, None))
    results = {}
    response = 0
    if method == "CreateSession":
        session = f"{PATH}/session/{sender_path}/{options['session_handle_token']}"
        registrations.append(conn.register_object(session, close_info.interfaces[0], close_call, None, None))
        results["session_handle"] = GLib.Variant("s", "invalid" if scenario == "invalid" else session)
        if scenario == "denied":
            response = 1
    else:
        assert values[0] == session
        assert values[1] == [("toggle-recording", {"description": "Toggle recording", "preferred_trigger": "LOGO+r"})]
        results["shortcuts"] = GLib.Variant("a(sa{sv})", [] if scenario == "empty" else [("toggle-recording", {"trigger_description": GLib.Variant("s", "Meta+R")})])
        if scenario == "bind-denied":
            response = 2
        if scenario in ("early", "late", "closed", "legacy", "configure", "configure-legacy", "configure-denied"):
            def activate():
                emit_activation(sender, session + "_other", "toggle-recording")
                emit_activation(sender, session, "other-action")
                emit_activation(sender, session, "toggle-recording")
                if scenario == "closed":
                    conn.emit_signal(sender, session, "org.freedesktop.portal.Session", "Closed",
                                     GLib.Variant("(a{sv})", ({},)))
                    emit_activation(sender, session, "toggle-recording")
                return GLib.SOURCE_REMOVE
            GLib.timeout_add(100, activate)
    def respond():
        conn.emit_signal(sender, request_path, "org.freedesktop.portal.Request", "Response",
                         GLib.Variant("(ua{sv})", (response, results)))
        return GLib.SOURCE_REMOVE
    if not (scenario == "cancel" or (scenario == "cancel-bind" and method == "BindShortcuts")):
        if scenario == "late":
            GLib.timeout_add(25, respond)
        else:
            respond()
    invocation.return_value(GLib.Variant("(o)", (request_path,)))


# Each subprocess sees only disposable metadata directories, never the user's entries.
with tempfile.TemporaryDirectory(prefix="studio-metadata-") as root:
    user_data = Path(root) / "user"
    system_data = Path(root) / "system"
    environment = dict(os.environ, XDG_DATA_HOME=str(user_data), XDG_DATA_DIRS=str(system_data), GIO_USE_VFS="local")
    desktop_name = "com.cowlark.StudioRecorder.desktop"
    user_entry = user_data / "applications" / desktop_name
    system_entry = system_data / "applications" / desktop_name
    user_entry.parent.mkdir(parents=True)
    system_entry.parent.mkdir(parents=True)
    custom = f"[Desktop Entry]\nType=Application\nName=Custom StudioRecorder\nExec={BINARY}\n"
    system_entry.write_text(custom)
    subprocess.run([str(BINARY), "metadata"], env=environment, check=True)
    assert not user_entry.exists()
    assert system_entry.read_text() == custom
    system_entry.unlink()
    user_entry.write_text(custom)
    subprocess.run([str(BINARY), "metadata"], env=environment, check=True)
    assert user_entry.read_text() == custom
    user_entry.unlink()
    subprocess.run([str(BINARY), "metadata"], env=environment, check=True)
    assert "NoDisplay=true" in user_entry.read_text()
    # A moved executable must refresh generated metadata and quote special characters safely.
    moved = Path(root) / 'recorder space " $ ` \\'
    shutil.copy2(BINARY, moved)
    subprocess.run([str(moved), "metadata"], env=environment, check=True)
    entry = GLib.KeyFile()
    entry.load_from_file(str(user_entry), GLib.KeyFileFlags.NONE)
    quoted = str(moved).replace("\\", "\\\\").replace('"', '\\"').replace("`", "\\`").replace("$", "\\$").replace("%", "%%")
    assert entry.get_string("Desktop Entry", "Exec") == f'"{quoted}"'
    if shutil.which("desktop-file-validate"):
        subprocess.run(["desktop-file-validate", str(user_entry)], check=True)
    print("portal metadata creation, preservation, relocation, and quoting: ok", flush=True)

close_info = Gio.DBusNodeInfo.new_for_xml(CLOSE_XML)
info = Gio.DBusNodeInfo.new_for_xml(XML)
for interface in info.interfaces:
    connection.register_object(PATH, interface, method_call, None, None)
for scenario in ("early", "late", "legacy", "denied", "bind-denied", "empty", "invalid", "cancel", "cancel-bind", "closed", "configure", "configure-legacy", "configure-denied"):
    methods.clear()
    closed.clear()
    data_directory = tempfile.TemporaryDirectory(prefix="studio-shortcut-metadata-")
    metadata = Path(data_directory.name) / "applications/com.cowlark.StudioRecorder.desktop"
    process = subprocess.Popen([str(BINARY), scenario], env=dict(os.environ, G_DEBUG="fatal-criticals",
                               XDG_DATA_HOME=data_directory.name, XDG_DATA_DIRS=data_directory.name, GIO_USE_VFS="local"),
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    loop = GLib.MainLoop()
    deadline = time.monotonic() + 5

    def poll():
        """Bound each child without blocking the mock D-Bus service."""
        if time.monotonic() > deadline:
            process.kill()
        if process.poll() is not None:
            loop.quit()
            return GLib.SOURCE_REMOVE
        return GLib.SOURCE_CONTINUE

    GLib.timeout_add(20, poll)
    loop.run()
    output = process.communicate()[0].decode()
    assert process.returncode == 0, f"{scenario}: {output}"
    assert "Session" in closed, (scenario, closed)
    if scenario.startswith("configure"):
        assert methods == ["Register", "CreateSession", "BindShortcuts", "ConfigureShortcuts"]
    if scenario in ("cancel", "cancel-bind"):
        assert "Request" in closed
    for registration in registrations:
        connection.unregister_object(registration)
    registrations.clear()
    if shutil.which("desktop-file-validate"):
        subprocess.run(["desktop-file-validate", str(metadata)], check=True)
    data_directory.cleanup()
    print(f"global shortcuts {scenario}: ok", flush=True)
