/** Exercise shortcut consent, activation filtering, and cancellation on a private bus. */
int main(string[] args)
{
    // Metadata-only checks run without a desktop or D-Bus connection.
    if (args[1] == "metadata")
    {
        try
        {
            PortalIdentity.ensure();
            assert(new DesktopAppInfo(PortalIdentity.APP_ID + ".desktop") != null);
            return 0;
        }
        catch (Error error)
        {
            stderr.printf("%s\n", error.message);
            return 1;
        }
    }
    var loop = new MainLoop();
    var shortcuts = new GlobalShortcuts();
    string scenario = args[1];
    int activations = 0;
    bool prepared = false;
    bool unavailable = false;
    bool completed = false;
    bool configured = false;
    shortcuts.activated.connect(
        () => { activations++;
        });
    shortcuts.unavailable.connect(
        () => { unavailable = true;
        });

    // Withhold a response to check cancellation after the method has returned.
    if (scenario == "cancel" || scenario == "cancel-bind")
        Timeout.add(
            /* interval= */ 150,
            /* function= */ () =>
            {
                shortcuts.close();
                return Source.REMOVE;
            });
    shortcuts.prepare.begin(
        /* callback= */ (object, result) =>
        {
            try
            {
                shortcuts.prepare.end(result);
                assert(scenario == "early" || scenario == "late" || scenario == "closed" || scenario == "legacy" || scenario.has_prefix("configure"));
                prepared = true;
                assert(shortcuts.configuration_ready);
                assert(shortcuts.trigger_description == "Meta+R");
                if (scenario.has_prefix("configure"))
                    shortcuts.configure.begin(
                        /* callback= */ (object, result) =>
                        {
                            try
                            {
                                shortcuts.configure.end(result);
                                assert(scenario == "configure");
                            }
                            catch (Error error)
                            {
                                if (scenario == "configure-legacy")
                                    assert(error is IOError.NOT_SUPPORTED);
                                else
                                {
                                    assert(scenario == "configure-denied");
                                    assert(error is DBusError.ACCESS_DENIED);
                                }
                            }
                            configured = true;
                        });
            }
            catch (Error error)
            {
                if (scenario == "cancel" || scenario == "cancel-bind")
                    assert(error is IOError.CANCELLED);
                else if (scenario == "denied" || scenario == "bind-denied")
                    assert(error.message.contains("cancelled or denied"));
                else if (scenario == "invalid")
                    assert(error is IOError.INVALID_DATA);
                else if (scenario == "empty")
                    assert(error.message.contains("did not bind"));
                else
                    GLib.error("Unexpected shortcut failure: %s", error.message);
                shortcuts.close();
            }
            completed = true;
        });

    // Allow signals after binding, then keep dispatching until queued Close calls arrive.
    Timeout.add(
        /* interval= */ 600,
        /* function= */ () =>
        {
            assert(completed);
            assert(activations == (prepared ? 1 : 0));
            assert(unavailable == (scenario == "closed"));
            if (scenario.has_prefix("configure"))
            {
                assert(configured);
                assert(shortcuts.trigger_description == (scenario == "configure" ? "Ctrl+Alt+R" : "Meta+R"));
            }
            shortcuts.close();
            assert(!shortcuts.configuration_ready);
            assert(shortcuts.trigger_description == "Unavailable");
            shortcuts.close();
            Timeout.add(
                /* interval= */ 100,
                /* function= */ () =>
                {
                    loop.quit();
                    return Source.REMOVE;
                });
            return Source.REMOVE;
        });
    loop.run();
    return 0;
}
