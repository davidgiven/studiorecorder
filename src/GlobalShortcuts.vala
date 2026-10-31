/** Own the portal session for a desktop-wide recording toggle, independently of capture. */
public class GlobalShortcuts : GLib.Object
{
    private const string BUS = "org.freedesktop.portal.Desktop";
    private const string PATH = "/org/freedesktop/portal/desktop";
    private const string INTERFACE = "org.freedesktop.portal.GlobalShortcuts";
    private DBusConnection? connection;
    private string? session;
    private string? pending_request;
    private Cancellable cancellable = new Cancellable();
    private uint response_subscription;
    private uint closed_subscription;
    private uint activated_subscription;
    private bool closed;
    private bool bound;

    /** Dispatch one portal activation on the GTK main context. */
    public signal void activated();

    /** Report session loss without interrupting capture or recording. */
    public signal void unavailable(string message);

    /** Create a session and ask the desktop to bind Meta+R using the XDG LOGO modifier. */
    public async void prepare() throws Error
    {
        // Host portals discover this metadata independently of the running process.
        PortalIdentity.ensure();

        // A private connection registers identity before other capture portals can use it.
        string address = BusType.SESSION.get_address_sync(cancellable);
        connection = yield new DBusConnection.for_address(
            /* address= */ address,
            /* flags= */ DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION,
            /* observer= */ null,
            /* cancellable= */ cancellable);
        try
        {
            yield connection.call(
                /* bus_name= */ BUS,
                /* object_path= */ PATH,
                /* interface_name= */ "org.freedesktop.host.portal.Registry",
                /* method_name= */ "Register",
                /* parameters= */ new Variant("(s@a{sv})", PortalIdentity.APP_ID, new VariantBuilder(new VariantType("a{sv}")).end()),
                /* reply_type= */ new VariantType("()"),
                /* flags= */ DBusCallFlags.NONE,
                /* timeout_msec= */ 10000,
                /* cancellable= */ cancellable);
        }
        catch (DBusError error)
        {
            // Older portals predate host registration and identify applications themselves.
            if (!(error is DBusError.UNKNOWN_METHOD) && !(error is DBusError.UNKNOWN_INTERFACE))
                throw error;
        }
        // Session ownership is independent of the screen-sharing session.
        string sender = connection.get_unique_name().substring(1).replace(".", "_");
        session = PATH + "/session/" + sender + "/studio_" + Uuid.string_random().replace("-", "");
        Variant created = yield request("CreateSession");
        Variant? handle = created.lookup_value("session_handle", new VariantType("s"));
        if (handle == null || !Variant.is_object_path(handle.get_string()))
            throw new IOError.INVALID_DATA("Global shortcuts portal returned an invalid session path.");
        session = handle.get_string();

        // Match both the session and action ID before forwarding an activation.
        activated_subscription = connection.signal_subscribe(
            /* sender= */ BUS,
            /* interface_name= */ INTERFACE,
            /* member= */ "Activated",
            /* object_path= */ PATH,
            /* arg0= */ null,
            /* flags= */ DBusSignalFlags.NONE,
            /* callback= */ (conn, sender_name, path, iface, name, parameters) =>
            {
                if (!closed && bound && parameters.get_child_value(0).get_string() == session &&
                    parameters.get_child_value(1).get_string() == "toggle-recording")
                    activated();
            });
        closed_subscription = connection.signal_subscribe(
            /* sender= */ BUS,
            /* interface_name= */ "org.freedesktop.portal.Session",
            /* member= */ "Closed",
            /* object_path= */ session,
            /* arg0= */ null,
            /* flags= */ DBusSignalFlags.NONE,
            /* callback= */ () =>
            {
                if (!closed)
                {
                    close();
                    unavailable("Global recording shortcut session was closed.");
                }
            });

        // A successful request may still omit the requested shortcut.
        Variant result = yield request("BindShortcuts");
        Variant? shortcuts = result.lookup_value("shortcuts", new VariantType("a(sa{sv})"));
        if (shortcuts != null)
            for (size_t i = 0; i < shortcuts.n_children(); i++)
                if (shortcuts.get_child_value(i).get_child_value(0).get_string() == "toggle-recording")
                    bound = true;
        if (!bound)
            throw new IOError.FAILED("The desktop did not bind the recording shortcut.");
    }

    /** Await a portal response without losing signals that arrive before the method reply. */
    private async Variant request(string method) throws Error
    {
        string token = "studio_" + Uuid.string_random().replace("-", "");
        string sender = connection.get_unique_name().substring(1).replace(".", "_");
        pending_request = PATH + "/request/" + sender + "/" + token;
        Variant? response = null;
        bool waiting = false;
        SourceFunc resume = request.callback;

        // Listen before invoking the method because portal responses may arrive first.
        response_subscription = connection.signal_subscribe(
            /* sender= */ BUS,
            /* interface_name= */ "org.freedesktop.portal.Request",
            /* member= */ "Response",
            /* object_path= */ pending_request,
            /* arg0= */ null,
            /* flags= */ DBusSignalFlags.NONE,
            /* callback= */ (conn, sender_name, path, iface, name, parameters) =>
            {
                response = parameters;
                if (waiting)
                {
                    waiting = false;
                    resume();
                }
            });

        // Wake a suspended request on cancellation without disconnecting inside its own handler.
        ulong cancel_handler = cancellable.cancelled.connect(
            /* handler= */ () =>
            {
                if (waiting)
                {
                    waiting = false;

                    // Disconnecting a cancellable handler from inside itself can deadlock.
                    Idle.add(
                        /* function= */ () =>
                        {
                            resume();
                            return Source.REMOVE;
                        });
                }
            });
        try
        {
            // Both methods share request options but bind also names the session and shortcut.
            var builder = new VariantBuilder(new VariantType("a{sv}"));
            builder.add("{sv}", "handle_token", new Variant.string(token));
            Variant parameters;
            if (method == "CreateSession")
            {
                builder.add("{sv}", "session_handle_token", new Variant.string(session.substring(session.last_index_of("/") + 1)));
                parameters = new Variant("(@a{sv})", builder.end());
            }
            else
            {
                var properties = new VariantBuilder(new VariantType("a{sv}"));
                properties.add("{sv}", "description", new Variant.string("Toggle recording"));
                properties.add("{sv}", "preferred_trigger", new Variant.string("LOGO+r"));
                var shortcuts = new VariantBuilder(new VariantType("a(sa{sv})"));
                shortcuts.add("(s@a{sv})", "toggle-recording", properties.end());
                parameters = new Variant("(o@a(sa{sv})s@a{sv})", session, shortcuts.end(), "", builder.end());
            }

            // Wait for both the method reply and the separate consent response.
            yield connection.call(
                /* bus_name= */ BUS,
                /* object_path= */ PATH,
                /* interface_name= */ INTERFACE,
                /* method_name= */ method,
                /* parameters= */ parameters,
                /* reply_type= */ new VariantType ("(o)"),
                /* flags= */ DBusCallFlags.NONE,
                /* timeout_msec= */ 10000,
                /* cancellable= */ cancellable);
            if (response == null && !cancellable.is_cancelled())
            {
                waiting = true;
                yield;
            }
            if (closed || cancellable.is_cancelled())
                throw new IOError.CANCELLED("Global shortcut setup cancelled.");

            // A denied or cancelled response must never enable the shortcut.
            uint code = response.get_child_value(0).get_uint32();
            if (code != 0)
                throw new IOError.PERMISSION_DENIED("Global shortcut setup was cancelled or denied.");
            return response.get_child_value(1);
        }
        finally
        {
            // Every completion path releases the request signal handlers.
            cancellable.disconnect(cancel_handler);
            if (response_subscription != 0)
            {
                connection.signal_unsubscribe(response_subscription);
                response_subscription = 0;
            }
            pending_request = null;
        }
    }

    /** Cancel pending consent requests, close the shortcut session, and disconnect activation. */
    public void close()
    {
        if (closed)
            return;
        closed = true;

        // Disconnect activation before cancelling setup or closing the session.
        bound = false;
        if (connection != null && activated_subscription != 0)
        {
            connection.signal_unsubscribe(activated_subscription);
            activated_subscription = 0;
        }

        // Send Close before cancelling pending operations, while request paths are available.
        if (connection != null)
        {
            if (closed_subscription != 0)
                connection.signal_unsubscribe(closed_subscription);
            if (pending_request != null)
                connection.call.begin(
                    /* bus_name= */ BUS,
                    /* object_path= */ pending_request,
                    /* interface_name= */ "org.freedesktop.portal.Request",
                    /* method_name= */ "Close",
                    /* parameters= */ null,
                    /* reply_type= */ null,
                    /* flags= */ DBusCallFlags.NONE,
                    /* timeout_msec= */ 1000,
                    /* cancellable= */ null);
            if (session != null)
                connection.call.begin(
                    /* bus_name= */ BUS,
                    /* object_path= */ session,
                    /* interface_name= */ "org.freedesktop.portal.Session",
                    /* method_name= */ "Close",
                    /* parameters= */ null,
                    /* reply_type= */ null,
                    /* flags= */ DBusCallFlags.NONE,
                    /* timeout_msec= */ 1000,
                    /* cancellable= */ null);
        }

        // Resume a waiting setup coroutine so its subscriptions can be released.
        cancellable.cancel();
    }
}
