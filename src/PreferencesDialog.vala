/** Edit recording output and open the desktop chooser for the global recording shortcut. */
public class PreferencesDialog : Gtk.Window
{
    private GlobalShortcuts? shortcuts;
    private Gtk.Button change_shortcut;
    private Gtk.Entry directory;
    private Gtk.Entry pattern;
    private Gtk.Label example;
    private Gtk.Label error_label;

    /** Publish validated settings only after the user saves the dialog. */
    public signal void accepted(RecordingOutput output);

    /** Build recording output controls and the desktop-managed global shortcut editor. */
    public PreferencesDialog(Gtk.Window parent, RecordingOutput output, GlobalShortcuts? shortcuts = null)
    {
        Object(title: "Preferences", transient_for: parent, modal: true, default_width: 720, default_height: 480);
        this.shortcuts = shortcuts;

        // Keep a conventional two-column form scrollable while dialog actions remain visible.
        var content = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        child = content;
        var form = new Gtk.Grid()
        {
            column_spacing = 12,
            row_spacing = 12,
            margin_start = 24,
            margin_end = 24,
            margin_top = 24,
            margin_bottom = 24
        };
        var scroll = new Gtk.ScrolledWindow()
        {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vexpand = true,
            child = form
        };
        content.append(scroll);
        form.attach(section_heading("Recording"), 0, 0, 2, 1);

        // Align labels beside their fields and associate mnemonics with the editable controls.
        directory = new Gtk.Entry()
        {
            text = output.directory,
            hexpand = true,
            activates_default = true
        };
        var folder = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
        folder.append(directory);
        var browse = new Gtk.Button.with_mnemonic("_Browse…");
        browse.clicked.connect(() => choose_directory.begin());
        folder.append(browse);
        form.attach(field_label("Output _folder:", directory), 0, 1);
        form.attach(folder, 1, 1);
        pattern = new Gtk.Entry()
        {
            text = output.pattern,
            hexpand = true,
            activates_default = true
        };
        form.attach(field_label("_Filename pattern:", pattern), 0, 2);
        form.attach(pattern, 1, 2);

        // Keep detailed token documentation available without filling the form with instructions.
        var help = new Gtk.Expander("Filename pattern reference")
        {
            child = hint("Local time: %Y year, %y short year, %m month, %d day, %H hour, %M minute, %S second, %f microseconds, %z timezone. Use {uuid} for a unique ID and %% for %. End the filename with .mkv.")
        };
        form.attach(help, 1, 3);
        example = hint("");
        example.selectable = true;
        form.attach(field_label("Example:", example), 0, 4);
        form.attach(example, 1, 4);
        form.attach(hint("Applies to the next take. Existing filenames receive a numeric suffix."), 1, 5);

        // Present shortcut editing as a separate settings group with its current value and action.
        var keyboard_heading = section_heading("Keyboard shortcuts");
        keyboard_heading.margin_top = 12;
        form.attach(keyboard_heading, 0, 6, 2, 1);
        var shortcut_label = new Gtk.Label("Unavailable")
        {
            xalign = 0,
            hexpand = true
        };
        change_shortcut = new Gtk.Button.with_mnemonic("_Change…")
        {
            sensitive = false
        };
        if (shortcuts != null)
        {
            shortcuts.bind_property("trigger-description", shortcut_label, "label", BindingFlags.SYNC_CREATE);
            shortcuts.bind_property("configuration-ready", change_shortcut, "sensitive", BindingFlags.SYNC_CREATE);
        }
        change_shortcut.clicked.connect(() => configure_shortcut.begin());
        var shortcut_row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
        shortcut_row.append(shortcut_label);
        shortcut_row.append(change_shortcut);
        form.attach(field_label("Toggle recording:", change_shortcut), 0, 7);
        form.attach(shortcut_row, 1, 7);
        form.attach(hint("Shortcut changes are saved immediately by your desktop."), 1, 8);

        // Show validation feedback above a fixed action area, keeping Cancel and Save together.
        error_label = new Gtk.Label(null)
        {
            xalign = 0,
            wrap = true,
            visible = false,
            margin_start = 24,
            margin_end = 24,
            margin_bottom = 12
        };
        error_label.add_css_class("error");
        content.append(error_label);
        content.append(new Gtk.Separator(Gtk.Orientation.HORIZONTAL));
        var actions = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6)
        {
            halign = Gtk.Align.END,
            margin_start = 12,
            margin_end = 12,
            margin_top = 12,
            margin_bottom = 12
        };
        var cancel = new Gtk.Button.with_mnemonic("_Cancel");
        cancel.clicked.connect(() => close());
        actions.append(cancel);
        var save = new Gtk.Button.with_mnemonic("_Save");
        save.add_css_class("suggested-action");
        save.clicked.connect(save_settings);
        actions.append(save);
        content.append(actions);
        set_default_widget(save);

        // Escape dismisses the form without saving output settings, just like Cancel.
        var keys = new Gtk.EventControllerKey();
        keys.key_pressed.connect(
            /* handler= */ (keyval, keycode, state) =>
            {
                if (keyval != Gdk.Key.Escape)
                    return false;
                close();
                return true;
            });
        ((Gtk.Widget) this).add_controller(keys);

        // Keep the filename example current without writing preferences before Save.
        pattern.changed.connect(update_example);
        update_example();
    }

    /** Create a section title spanning both form columns. */
    private static Gtk.Label section_heading(string text)
    {
        var label = new Gtk.Label(text) { xalign = 0 };
        label.add_css_class("heading");
        return label;
    }

    /** Align a field label to the control and expose its mnemonic target to GTK. */
    private static Gtk.Label field_label(string text, Gtk.Widget control)
    {
        return new Gtk.Label.with_mnemonic(text)
        {
            halign = Gtk.Align.END,
            valign = Gtk.Align.CENTER,
            mnemonic_widget = control
        };
    }

    /** Keep supporting text visually subordinate and wrapped inside the control column. */
    private static Gtk.Label hint(string text)
    {
        var label = new Gtk.Label(text)
        {
            xalign = 0,
            wrap = true,
            max_width_chars = 60
        };
        label.add_css_class("dim-label");
        return label;
    }

    /** Open the desktop shortcut editor and report unsupported or failed requests in this dialog. */
    private async void configure_shortcut()
    {
        if (shortcuts == null)
            return;
        change_shortcut.sensitive = false;
        error_label.visible = false;
        try
        {
            yield shortcuts.configure();
        }
        catch (Error error)
        {
            error_label.label = error.message;
            error_label.visible = true;
        }
        finally
        {
            change_shortcut.sensitive = shortcuts.configuration_ready;
        }
    }

    /** Snapshot entry values without altering the active take's settings. */
    private RecordingOutput edited_output()
    {
        var output = new RecordingOutput();
        output.directory = directory.text.strip();
        output.pattern = pattern.text;
        return output;
    }

    /** Render a fresh local-time filename or the reason its pattern is invalid. */
    private void update_example()
    {
        try
        {
            example.label = edited_output().filename(new DateTime.now_local(), "example-uuid");
        }
        catch (Error error)
        {
            example.label = error.message;
        }
    }

    /** Let the desktop's native folder picker fill the directory entry. */
    private async void choose_directory()
    {
        var chooser = new Gtk.FileDialog()
        {
            title = "Choose output directory"
        };
        if (Path.is_absolute(directory.text))
            chooser.initial_folder = File.new_for_path(directory.text);
        try
        {
            var folder = yield chooser.select_folder(this, null);
            string? path = folder.get_path();
            if (path != null)
                directory.text = path;
        }
        catch (Error error)
        {
            // Cancellation leaves the editable destination unchanged.
            if (!(error is Gtk.DialogError.DISMISSED))
            {
                error_label.label = error.message;
                error_label.visible = true;
            }
        }
    }

    /** Validate both fields before notifying the application and closing the dialog. */
    private void save_settings()
    {
        try
        {
            var output = edited_output();
            output.validate();
            accepted(output);
            close();
        }
        catch (Error error)
        {
            error_label.label = error.message;
            error_label.visible = true;
        }
    }
}
