# StudioRecorder design

This document describes the current implementation and identifies remaining work separately. [AGENTS.md](AGENTS.md) gives the project requirements; [README.md](README.md) covers running the application and dependencies.

## Current behavior

StudioRecorder is a local Linux multitrack recorder implemented in Vala with GTK 4, GLib, and GStreamer. Capture, decoding, conversion, scaling, hardware encoding, metering, and muxing run in native GStreamer elements. Vala coordinates devices, pipeline lifecycle, and UI updates; it does not process individual video frames or audio samples.

The application starts stopped, with live camera and screen previews and audio meters. No recording file is created until Play is pressed. A control bar between the main preview and thumbnails contains Play/Stop and prominent red PAUSED text, replaced by HH:MM:SS elapsed time during recording. Each Play creates a separate MKV using the configured output directory and filename pattern (defaulting to timestamped names in the working directory). Stop drains and closes that take before returning to live preview. Controls prevent overlapping take transitions.

The large preview displays the selected source. Clicking a thumbnail changes only the displayed source, including during recording. Each preview button has a centered resolution/target-FPS summary above the image and its source name below the image. An audio dropdown beneath the button selects a discovered input, Computer audio, or No audio. Dropdowns are enabled only while paused. Assignments survive pipeline rebuilds and are saved across application launches in `$XDG_CONFIG_HOME/studio-recorder/preferences.ini` (default `~/.config/studio-recorder/preferences.ini`). Each video source owns an extensible channel group; its `audio-source` key stores a persistent audio identity, with an empty value representing explicit No audio. Missing keys retain automatic association. Unavailable saved microphones use No audio without erasing the saved choice. Camera keys prefer `/dev/v4l/by-id`, then `/dev/v4l/by-path`, then backend node names; audio keys use ALSA card/PCM identities for hardware, retaining backend node names as migration aliases, or backend identities for non-ALSA inputs. Sources without stable metadata fall back to routing identities and may lose their match after device renumbering. X11 and Wayland Screen share one channel key. Synthetic mode does not read or write user preferences. Write failures warn and leave the live selection usable.

A default-on Record channel toggle below each thumbnail controls whether its video and selected audio appear in subsequent takes. Toggles are editable only while paused, preserve their values across rebuilds, and do not interrupt preview when changed. Their `record-enabled` preference is saved in each stable video-source group and restored before the initial preview is built. Missing or malformed values retain the default-on setting; an all-off saved configuration keeps Play disabled until a channel is enabled. X11 and Wayland Screen share the same saved inclusion choice. A large red X marks excluded thumbnails using a click-through drawing overlay bound to the channel's inclusion state. Disabled channels retain live previews and meters, including during other channels' takes, but have no encoder/frame counter or muxed video track. Their audio is recorded only if an enabled channel also selects it. Screen's toggle additionally controls the independent computer-audio track. With every channel off, Play is disabled and no empty take can be created.

The window has a traditional File/View menu bar and a permanent recording/status toolbar beneath it. File contains About and Exit; Exit uses the same take-finalizing shutdown path as window close. View contains checked Left, Right, Top, and Bottom panel-area actions backed directly by the dock's visibility properties, so docking changes keep menu state synchronized. Below the toolbar, a libpanel `PanelDock` has three movable `PanelWidget`s: Main preview and Video controls in separate center grids divided by a horizontal GtkPaned, with Sources in a full-width bottom frame. The controls divide only the preview area rather than occupying the window’s right docking area. Frames use libpanel's icon-and-text title bars and native resize dividers. The native drag source is moved from the header's separate grip button onto the entire header, keeping libpanel's docking callbacks while making the title bar draggable. The unused grip is hidden. The menu bar and toolbar remain outside the dock and accessible when panel areas are hidden. Panel arrangement is not saved across launches; controls-pane width and main-window geometry are saved. Capture pipeline rebuilds update panel contents without rebuilding the dock.

Selecting a camera probes its V4L2 device for integer, boolean, menu, and integer-menu controls. The panel uses driver names, ranges, step sizes, current values, and defaults, with a reset-to-default button to the right of each horizontal slider. Sparse menus are mapped to supported entries and display their labels. Read-only, inactive, and grabbed controls are shown disabled; mode changes refresh dependent controls. The panel scrolls vertically, and scale wheel handlers are disabled so wheel input scrolls the panel. Screen, synthetic inputs, and sources without V4L2 paths show an explanatory message.

Accepted readback values are saved as `v4l2-<decimal-control-id>` keys alongside audio settings in the same stable video-source group. Resetting a control saves its driver default. Unsupported, stale, read-only, inactive, and volatile saved values are skipped without deleting their preferences. `prepare-format` restores an immutable snapshot on GStreamer's already-open descriptor at startup and pipeline rebuilds, applying menu/boolean modes before numeric values. The frame-rate lock runs afterward; exposure-auto-priority remains excluded from the UI and saved overrides. GTK and preference-file access stay on the main loop. A separate nonblocking descriptor handles UI metadata and scalar reads/writes through extended-control ioctls with a legacy scalar fallback. Capture buffers and media processing remain owned by GStreamer. Button, relative-movement, execute-on-write, bitmask, integer64, string, and compound controls are not presented as sliders. Hardware errors are shown in the controls panel and rejected values are not saved. Controls are editable during preview and recording where the driver permits it; these changes do not rebuild capture pipelines.

Audio meters overlay thumbnail images. The Main preview panel title shows the selected source's negotiated resolution, audio format, channel count, sample frequency, and actual post-encoding recording FPS. Actual FPS is a ten-second rolling average of complete encoded video frames, refreshed every quarter-second. It uses available sampling time during warmup, resets for each take, and shows a dash while paused. The measurement comes from the recording branch and is independent of preview frame delivery. It measures encoder output throughput, not physical sensor synchronization or durable disk writes.

## Source and build layout

`src/` contains the Vala application and its native API declarations. `tests/` contains Vala test entry points and Python test drivers. Python is required only for the test drivers; the retired Python application and its packaging have been removed. Each major application class has a matching source filename, and small helpers remain beside their users. Application types have no custom namespace; external API declarations use `Native` and `V4L2`.

The default `make` target builds `./studio-recorder`; `make run` launches it with optional `ARGS`. Compiler working directories are `.obj/app`, `.obj/unit`, and `.obj/portal`. Test executables are `.obj/test-unit` and `.obj/test-portal`. `make test` builds and runs all test groups. `make format` formats `src/*.vala` and `tests/*.vala` with the checked-in Uncrustify configuration, then reformats `README.md` with Pandoc (GitHub-flavored Markdown, prose wrapped at 80 columns). `make clean` removes `.obj/` and the root executable, leaving recordings intact.

## Components and ownership

| Module | Current responsibility |
| --- | --- |
| `src/RecordingWorkspace.vala` | libpanel docking layout, panel frames, and area visibility. |
| `src/Application.vala` | GTK UI, transport state, audio assignment, timers, bus events, pipeline rebuilds, and shutdown. |
| `src/Input.vala`, `src/Camera.vala`, `src/Registry.vala` | Input models, source construction, PipeWire discovery, and physical camera/audio association. |
| `src/DesktopCapture.vala` | Primary-monitor capture on X11, single-monitor portal capture on Wayland, computer audio, and portal lifetime. |
| `src/Recorder.vala` | Capture/recording graph, hardware encoder selection, MKV output, track tags, and finalization. |
| `src/VideoTrack.vala`, `src/RollingFramerate.vala` | Negotiated video formats, native encoded-frame counters, and rolling FPS. |
| `src/camera-controls.vala`, `src/v4l2.vapi` | Saved-control restoration, camera frame-rate locking, and typed Linux API declarations. |
| `src/CameraControl.vala`, `src/CameraControls.vala` | Driver metadata, native scalar control probing/read/write, and restore ordering. |
| `src/CameraControlRow.vala`, `src/CameraControlsPanel.vala` | Probed slider UI, defaults, wheel handling, dependency refresh, and preference updates. |
| `src/capture-utils.vala`, `src/test-sources.vala`, `src/main.vala` | Shared element construction, explicit synthetic inputs, command-line handling, and initialization. |
| `src/native.vapi` | Direct Xlib `XInitThreads` binding. |
| `tests/tests.vala` | GLib unit and synthetic pipeline/transport checks. |
| `tests/check_recording.py` | Executes the root binary, inspects and decodes saved tracks, and checks startup/options/signals. |
| `tests/portal-test.vala`, `tests/check_portal.py` | Native portal client plus an isolated mock D-Bus service. |

The `Thumbnail` widget holder and RMS-to-meter helper stay with `Application`; `Geometry` stays with desktop capture, and `FrameSample` stays with `RollingFramerate`. Native APIs are called through VAPI declarations and existing POSIX bindings; there are no handwritten C helpers. `Registry` uses `Posix.realpath()` to resolve sysfs ancestry. See [src/README.md](src/README.md) for build and validation details.

GTK updates and transport transitions run on the main loop. Device discovery runs in a worker so waiting on desktop services does not freeze the window. GStreamer bus messages are dispatched on the main loop. An audio change defers preview reconstruction until after the dropdown notification returns, using normal GLib priority: ordinary idle priority can be starved by continuous preview redraws.

There is one pipeline per preview mode or take. Play closes the preview pipeline and opens a recording pipeline. Stop finalizes the recording pipeline, closes it, and opens a fresh preview pipeline. Changing an audio assignment also rebuilds preview. Devices are opened once per pipeline, with tees for video preview and recording; selecting a thumbnail does not reopen devices. Preview images can briefly restart during mode or audio-assignment changes.

## Discovery and audio assignment

Discovery uses the GStreamer PipeWire device provider directly. Physical V4L2 webcams are captured through `v4l2src` using their advertised device paths. This avoids the observed case where PipeWire advertises a webcam but its capture stream fails with “target not found.” Other video sources use provider-created capture elements. Physical microphones use `alsasrc` with explicit `hw:card,device` routing derived from provider PCM metadata. `/proc/asound/pcm` supplements capture devices missing from the sound server's active profile, and sysfs USB ancestry still associates microphones with cameras. Duplicate provider profiles for one hardware PCM are collapsed. ALSA card identifiers and PCM numbers form stable audio preference keys, with older provider node names retained as aliases so saved assignments continue to resolve. A successfully resolved alias is saved under the new hardware identity so later launches do not need the old provider profile. Non-ALSA virtual inputs are explicitly labeled “sound server”; these retain `pulsesrc` or provider capture rather than claiming direct hardware access. Physical webcam routing recognizes alternate V4L2 path metadata even when `device.api` is absent.

Physical audio association uses shared USB ancestry in sysfs, with PipeWire's kernel USB bus metadata as a fallback. Names alone do not establish a match. Missing or ambiguous matches default to No audio and can be resolved using the paused audio selector. The selector also offers discovered microphones that were not automatically associated with a camera. Multiple cameras can share one audio input; capture and recording deduplicate it by identity.

Current identities use provider object paths, node names, or display names as a final fallback. They support the current process but are not a complete persistent device-identity scheme. There is no hotplug reconciliation, physical-camera grouping across arbitrary duplicate capture nodes, per-source enable/Retry UI yet. Capture failures stop the application rather than silently omitting a required source.

## Screen and computer audio

Screen capture and computer audio are required inputs, including when no webcam is connected.

On X11, `xrandr --query` identifies the active primary monitor. `ximagesrc` captures its pixel rectangle, including the pointer, rather than the entire multi-monitor desktop. If only one monitor is active, it is used even without a primary flag. Multiple active monitors without a configured primary cause startup to fail. Xlib threading is initialized through the direct `XInitThreads` binding before GTK and capture start. This enables process-wide Xlib locking; GStreamer owns the capture threads, and GTK still runs on the main thread.

On Wayland, the ScreenCast portal creates a session, requests single-monitor selection, waits for user consent, and provides a PipeWire remote descriptor and stream target. The portable portal API cannot automatically identify/select the primary monitor, so the user must select it in the chooser. Multiple returned streams are rejected. The portal descriptor and session remain alive until application shutdown; cancellation, denial, or session closure fails capture. The media startup timeout does not run while the user is choosing a monitor.

Computer audio uses `pulsesrc device=@DEFAULT_MONITOR@` through PulseAudio or `pipewire-pulse`, capturing the default output monitor rather than the default microphone. While Screen is enabled for recording, computer audio remains a separate track even if its dropdown selects another microphone or No audio. Disabling Screen removes that independent track; computer audio can still be recorded if another enabled channel explicitly selects it. The dropdown determines Screen's associated meter/track metadata.

## Capture and recording graphs

Camera modes negotiate automatically. MJPEG or other compressed camera output passes through `decodebin` before the raw video tee. PipeWire video sources have a `video/x-raw` caps filter before `decodebin`: their unrestricted caps otherwise allow audio negotiation and can cause a portal stream to fail with “target not found,” followed by blocked cleanup. The current production codec is hardware H.264. Encoder factories are considered in this order: `vah264enc`, `vah264lpenc`, `nvh264enc`, `nvautogpuh264enc`, `qsvh264enc`, `vaapih264enc`, and `v4l2h264enc`. Factory availability selects a candidate; actual driver allocation and caps negotiation occur at pipeline startup. There is no automatic software fallback or retry with a different hardware backend after a startup failure.

```text
video input -> decodebin -> raw video tee
                             |-> leaky queue -> videoconvert -> gtk4paintablesink
                             `-> queue -> videoconvert -> videoscale -> NV12
                                 -> hardware H.264 encoder -> h264parse
                                 -> AVC / AU alignment -> track tags
                                 -> native frame counter -> queue -> shared matroskamux

audio input -> hardware-supported PCM caps -> tee
            |-> queue -> track tags -> shared matroskamux (native PCM)
            `-> leaky queue -> audioconvert -> level -> fakesink (meter only)

shared matroskamux -> filesink -> one MKV per take
```

Only enabled video channels receive an encoder/writer branch in a take. Disabled channels retain their preview branch; headless mode terminates their video at a fakesink. Audio from disabled channels still feeds meters but terminates at a fakesink unless an enabled channel selects the same input or enabled Screen requires computer audio. Audio tags list only enabled camera associations.

In preview-only mode, video has no encoder/writer branch and audio terminates at `fakesink` after metering. Headless synthetic preview uses video `fakesink` elements. No file or hardware encoder is needed for preview-only mode.

Preview queues are leaky and bounded to 200 ms. Recording queues are non-leaky and bounded to two seconds. Both disable the default byte and buffer-count queue limits. Recording saturation currently applies backpressure; explicit sustained-overload detection is future work.

Native scaling allows input dimensions beyond the encoder's limits to negotiate a supported recording size. Thumbnail resolution describes capture/preview dimensions, which can differ from encoded dimensions. Efficient GPU-memory paths and optimal capture-mode selection remain future performance work.

`level` posts channel RMS/peak measurements every 50 ms. The current thumbnail bar displays the largest channel RMS mapped from -60 to 0 dBFS. The Vala `level_rms()` helper borrows the message's legacy boxed `GLib.ValueArray`, ignores non-finite readings, and clamps the meter to its display range. It processes channel statistics, not audio samples. Separate channel bars, peak hold, and clipping indicators are not implemented. The meter uses the same converted audio path as recording and applies no UI gain or downmix.

Recording FPS uses `identity` statistics after H.264 parsing with access-unit alignment, counting complete encoded frames without application per-frame callbacks. Timestamped cumulative counts feed a bounded ten-second history; the rolling window interpolates its boundary between samples when UI timing is irregular. Counter or clock resets start a new history.

## Camera frame-rate locking

The Vala `lock_framerate()` function connects the typed plugin signal before capture begins, retaining only a source-name string in the closure to avoid an ownership cycle. Kernel headers provide the actual ioctl request values and struct layouts through `src/v4l2.vapi`.

Before V4L2 format negotiation, the source's `prepare-format` callback queries `V4L2_CID_EXPOSURE_AUTO_PRIORITY` and sets it to zero when writable. This disables exposure-driven dynamic frame-rate changes while preserving the current exposure mode. The numeric control ID handles driver naming differences such as `exposure_dynamic_framerate` and `exposure_auto_priority`.

Automatic exposure can take time to settle and may make low-light images darker or noisier to fit the negotiated frame interval. Unsupported, disabled, inactive, or read-only controls produce a warning; capture continues. This is not a guarantee against USB, driver, decoder, or encoder drops, and it does not force a particular frame rate on every device.

## Output, timestamps, and metadata

Every take contains independent video tracks for enabled cameras and Screen, plus one audio track for each unique input selected by an enabled channel and the independent computer-audio track when Screen is enabled. Audio is uncompressed interleaved PCM in the capture source's negotiated format, rate, and channel count. The source is opened to READY before caps probing so float32 is selected only when actually supported, rather than merely present in a plugin template. `AudioFormat` prefers F32LE and otherwise retains the source's order of Matroska-compatible PCM formats. There is no audio converter, resampler, or encoder in the recording branch; metering converts on an independent leaky branch because `level` cannot accept packed 24-bit PCM. ALSA uses `hw:` rather than a plug/default device, and capture clock slaving uses re-timestamping rather than resampling. Unsupported native PCM fails rather than being transcoded. Computer audio and explicitly marked virtual inputs can still be converted internally by the sound server; only direct ALSA microphones have the raw-hardware guarantee.

File → Preferences edits the output directory and filename pattern, saved as `directory` and `filename-pattern` in the `recording` preferences group. Changes affect subsequent takes. `RecordingOutput` validates filename-only date patterns and reserves names, adding numeric suffixes when completed or partial takes already exist. The default pattern is `StudioRecorder_%Y-%m-%d_%H-%M-%S_%f%z_{uuid}.mkv`; fields use local time. The dialog provides a folder picker, pattern help, and a live example. The application exclusively reserves the `.mkv.partial` path and never overwrites an existing take. After EOS and pipeline closure, a hard link publishes the final name without replacing an existing file, then the temporary name is removed. The filesystem must support this operation. Failed/incomplete finalization preserves partial output; crash recovery is not guaranteed.

Stream-scoped title/comment tags identify sources, device identities, and camera/audio associations. A shared audio track lists its associated sources. User-editable track names/comments are not implemented. Some readers expose escaped values from GStreamer's Matroska tag writer; intended-editor compatibility still needs validation.

All tracks share a pipeline clock and base time. `matroskamux` uses `offset-to-zero=true` to normalize the common output timeline without independently zeroing every input. A new pipeline creates a fresh timeline for each take. There is no adjacent manifest or recovery journal. Physical sensor synchronization, measured start offsets, and long-duration audio clock drift have not been comprehensively validated.

## Lifecycle and failures

```text
Discovering / portal consent -> Preparing preview -> Paused
Paused -> Starting take -> Recording -> Finalizing -> Preparing preview -> Paused
Paused -> Changing audio -> Preparing preview -> Paused
Any state -> Exit; an active take is finalized first
```

The controller waits for pipeline PLAYING before reporting Paused or Recording. Recording elapsed time begins at that transition. Channel toggles and audio selectors are enabled only while paused; Play additionally requires at least one enabled channel; Stop is enabled while starting/recording. During finalization, new takes and assignment changes are blocked.

Stop sends EOS to the entire current recording pipeline and waits for all sinks, including the shared muxer/filesink, to finish. It then closes that pipeline and reopens preview. Closing the window, Ctrl-C, or SIGTERM follows the same finalization path but exits instead of reopening preview. Exiting while stopped creates no file.

Media startup has a 30-second timeout; finalization has a ten-second timeout. Pipeline errors, startup failures, and finalization failures return a nonzero process exit code. Synchronous startup errors are read from the GStreamer bus before cleanup flushes it, preserving the failing element and driver/debug details. Both synchronous and asynchronous errors include the video/audio input name and identity when identifiable, so a failed PipeWire microphone can be distinguished from a portal screen stream. A failed take can still produce a finalized MKV if draining succeeds. SIGKILL cannot finalize output.

## Validation to date

The current implementation has 21 automated checks: ten Vala GLib tests, four executable recording tests, and seven private-D-Bus portal scenarios. They cover camera-control metadata and sparse menus, restore ordering and stale-value rejection with a simulated driver, per-source preference round trips, channel exclusion/re-enabling, shared-audio deduplication, Screen/computer-audio inclusion, all-off rejection, stopped-only controls, RMS-to-meter conversion, the actual v4l2src callback with an invalid descriptor, primary-monitor geometry, rolling encoded FPS, paused startup, multiple takes, audio changes and recording-time locking, resistance to GLib idle starvation, output codecs/tags, decoding every track, command-line validation, SIGINT/SIGTERM finalization, and portal consent/descriptor lifetime. Recording integration uses synthetic sources and native software H.264; `ffprobe`/`ffmpeg` inspect and decode the files. Portal tests use a private D-Bus with a mock service, including the protocol’s string-typed session handle, missing or malformed session handles, responses arriving before method replies, and pending-request cancellation.

A display-dependent control-widget test additionally covers adjustment, reset, rejected-write rollback, inactive-control refresh, and wheel-handler disabling without camera hardware. Build it with `make .obj/test-controls-ui` and run `./.obj/test-controls-ui` in a desktop session. A synthetic GTK preview/record/finalize smoke test also passed. On the current Wayland desktop, a startup smoke test reached live preview readiness after correcting the portal session-handle type; recording and encoder allocation were not exercised by that check. Real X11 capture, Wayland recording, physical camera control writes, hardware encoder allocation, additional GPU backends, multi-camera limits, editor interoperability, long takes, drift, disk exhaustion, and unplug behavior still need validation of the Vala application.

Historical hardware tests of the retired Python implementation exercised a C920 webcam, NVIDIA H.264, primary-monitor capture, webcam and stereo computer audio, multiple takes, and audio switching on X11; a Wayland startup test with an HP Wide Vision HD camera reached preview readiness. Those results informed the architecture but do not validate the current Vala implementation.

## Future work

- H.265 selection and tested encoder adapters/fallback among usable hardware backends.
- Additional channel preferences, stronger physical device identities where backend metadata is unstable, and editable track names/comments.
- Per-source enable/Retry controls, hotplug reconciliation, richer source health, and audio-only meter cards.
- Continuous capture with recording branches attached/detached at safe boundaries, replacing full pipeline rebuilds. Recording-only EOS must then avoid ending preview.
- Destination/free-space preflight, disk-use estimates, sustained-backpressure diagnostics, and recoverable session state.
- Per-channel meters, peak hold, clipping indicators, and stale-value handling on device failures.
- Measured synchronization guarantees, explicit common capture boundaries, and long-duration drift validation.

## Technical references

- [ScreenCast portal](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.ScreenCast.html): consent, stream selection, and remote descriptors.
- [ximagesrc](https://gstreamer.freedesktop.org/documentation/ximagesrc/): X11 capture rectangles and threading.
- [gtk4paintablesink](https://gstreamer.freedesktop.org/documentation/gtk4/index.html): GTK rendering.
- [matroskamux](https://gstreamer.freedesktop.org/documentation/matroska/matroskamux.html): video/native PCM formats and muxing.
- [identity](https://gstreamer.freedesktop.org/documentation/coreelements/identity.html): native encoded-buffer counters.
- [V4L2 camera controls](https://docs.kernel.org/userspace-api/media/v4l/ext-ctrls-camera.html): exposure and dynamic frame-rate control.
- [Matroska tags](https://www.matroska.org/technical/tagging.html) and [tag precedence](https://www.matroska.org/technical/tags-precedence.html): track identification and reader compatibility.

## Capture format selection

`VideoMode` queries the native capture source in READY before preview startup.
Normalized caps supply discrete camera dimensions and rational frame rates;
continuous frame-rate ranges also offer supported common rates. Continuous size
ranges currently use the backend's fixated size. `VideoModePanel` presents
resolution and dependent frame-rate selectors above scalar camera controls.
Changes are paused-only and rebuild preview capture, retaining channel settings.
Camera caps are applied before decoding. Screen dimensions come from X11 geometry
or the portal's optional size metadata; native, half, and quarter sizes are
implemented with GStreamer videoscale/videorate before preview and recording split.
Without portal size metadata, the first negotiated preview supplies native
screen dimensions. V4L2 `VIDIOC_G_FMT` and `VIDIOC_G_PARM` supply the camera's
current dimensions and exact reciprocal frame interval before capture starts.
Backends without those queries use the first negotiated preview format. Until
then the selectors remain empty and disabled, with a waiting message.

Preferences store `video-width`, `video-height`, `video-rate-numerator`, and
`video-rate-denominator` in the existing stable source group. A supported saved
mode overrides the probed current mode; missing, malformed, or unavailable saved
modes retain the current setting without erasing the saved preference. Audio
and scalar-control saves preserve these keys. Synthetic mode does not access
user preferences. The UI has no Automatic entry. Physical camera mode changes
and scaled screen recordings still require hardware validation.

Preview rebuilds retain the selected source identity and rebind existing
thumbnail widgets to replacement tracks when the source list is unchanged.
Audio selectors, record toggles, camera controls, focus, and scroll positions
remain in place. Before closing capture, native immutable paintable snapshots
hold the last main-preview and thumbnail frames until the replacement sinks
have image dimensions. Format labels remain visible until new caps are ready.
Thumbnail clicks resolve stable source identities against the current recorder,
so callbacks do not retain retired video tracks. When sources change, selection
is resolved across the complete new source list before falling back to its first
entry.

`make .obj/test-preview-ui` builds a display-dependent GTK regression. Run
`GTK_A11Y=none G_DEBUG=fatal-criticals ./.obj/test-preview-ui` in a desktop session.
It uses synthetic media to check selection, widget identity, and retained preview
images across resolution, FPS, audio, and take transitions. This does not
validate physical device restart latency or seamless capture.

Thumbnail cards use a fixed 192 × 108 (16:9) native image viewport inside a
216-pixel-wide card. `ThumbnailImage` fixes measurement and allocation so
source resolution or aspect ratio cannot resize the strip. GTK contains the
video in that viewport, while the meter and exclusion X share its bounds.
Source names, format summaries, and selected audio names ellipsize on a single
line; full source and audio names remain available as tooltips.

`VideoControlsView` gives the camera-control scroller a stable default width of
20em, calculated from the GTK font and Pango resolution, or its saved width in
logical pixels. A public `GtkPaned` separates the preview and controls grids.
Before the first rendered allocation it restores the end-pane width, accounting
for frame decoration and the handle. Position changes update the desired end
width; allocation changes translate that width back into a start-relative
position. This keeps window resizing and camera-format changes from resizing
the controls pane, while allowing manual divider adjustments. Native GTK still
handles vertical scrolling and widget rendering.

`WindowGeometry` tracks normal window size, maximized/fullscreen state, controls
width, and optional X11 client coordinates. The shared preferences file stores
these keys in the `window` group. Startup loads validated values before showing
the window; graceful shutdown samples final bounds and saves them without
changing channel groups. Maximized and fullscreen allocations do not overwrite
the last normal window dimensions. Hidden controls retain their last sampled
width. Synthetic runs use no user preferences; GUI restart tests explicitly
inject a temporary preferences file.

X11 placement uses the native GDK X11 surface and Xlib bindings, requesting
client coordinates with StaticGravity through
[EWMH _NET_MOVERESIZE_WINDOW](https://specifications.freedesktop.org/wm/latest/ar01s04.html).
Restoration runs after the initial GTK resize transaction and only on the first
map. Coordinates outside the current X11 screen are left to the window manager.
Wayland retains size, display state, and controls width, but its compositor owns
window placement; X11 coordinates are preserved without being applied there.
The X11 backend bindings are deprecated in newer GTK releases but are used only
when the active native surface is X11.

The display-dependent restart regression changes the real divider, resizes and
moves a synthetic application's window, closes it, and launches it again. It
checks actual restored controls width, window size, and X11 coordinates across
both launches. Preference checks cover defaults, malformed geometry, display
state, and preservation of channel settings. Wayland compositor placement is
not asserted by these checks.

The toolbar transport status uses a homogeneous GtkStack to measure Paused,
Starting, Finalizing, and elapsed time at their actual large, bold monospace
font size. A hidden six-digit-hours sample reserves stable space as the timer
changes. Labels do not ellipsize: base-font character limits underestimate the
space needed by enlarged markup. The GTK recording regression checks toolbar
and status dimensions through transitions and verifies the visible text fits
without ellipsizing or clipping.

Native audio checks record and decode synthetic S16LE, packed S24LE, S32LE, and
F32LE sources with 44.1/48/88.2/96 kHz rates and mono/stereo/four-channel layouts.
They verify saved codecs, rate/channel preservation, float32 preference when
both integer and float capture are available, working meters for packed 24-bit,
unsupported-format rejection, ALSA metadata mapping, kernel capture discovery,
and migration from older audio preference identities. These are synthetic
checks, not physical microphone validation. Direct ALSA access can be exclusive;
a device already owned by PipeWire or another client must be released, and the
application does not suspend clients or fall back to software-converted audio.
Multiple hardware clocks, drift, and physical capture still require validation.
See the [ALSA hw plugin documentation](https://www.alsa-project.org/alsa-doc/alsa-lib/pcm_plugins.html)
for the distinction between raw hardware and conversion plugins.

The main preview title includes negotiated video resolution and the selected
input's capture PCM format, channel count, and sample frequency in Hz. Audio
caps are read before the tee and meter conversion, so packed 24-bit and other
native formats are reported accurately. The title uses
`Main preview - RESOLUTION - FORMAT x CHANNELS x FREQUENCY - RECORDINGFPS`. Pending
negotiation is shown explicitly rather than guessed from caps templates.

Tools provides a live pipeline export via `Gst.Debug.bin_to_dot_data(ALL)`.
`PipelineGraphExport` keeps the native DOT snapshot and asynchronously runs
Graphviz to render a size-bounded PNG in memory. GTK embeds that static diagram
in a serialized texture render node, which `gtk4-node-editor` can read. This is
a rendered view of the GStreamer graph, not an editable mapping of pipeline
elements to GSK nodes; the DOT companion preserves native topology. Both files
use exclusive creation with timestamp/UUID names in the working directory.
Graphviz rendering has a 15-second deadline and is cancelled on exit. Failures
are reported in the toolbar without stopping an active take, and a DOT snapshot
remains usable if rendering fails or Graphviz is missing. The display-dependent
regression activates the Tools action during live capture, then checks GTK
render-node deserialization and the native graph while recording transitions
continue.

GTK's [node editor](https://docs.gtk.org/gtk4/gtk4-node-editor.html) consumes
render-node files; [Gsk.RenderNode serialization](https://docs.gtk.org/gsk4/method.RenderNode.write_to_file.html)
provides that format.

The Matroska muxer uses `streamable=true` and keeps `offset-to-zero=true`.
Streaming output has an unknown-length Segment and omits final Duration,
SeekHead, and Cues indexing. Clean Stop still sends EOS to drain encoders and
queues, then closes and publishes the `.mkv` name; this is clean take completion,
not a required container-index finalization step. Abrupt process death leaves
`.mkv.partial` with whatever media reached the sink. It does not guarantee
survival of buffered data or power loss. Executable checks parse EBML headers,
measure actual packet spans rather than relying on a duration header, and kill
a synthetic recording before remuxing and decoding all five tracks.

Packet timestamps remain relative to the take. Matroska DateUTC identifies
segment creation and is not defined as a precise first-frame UTC anchor.
GStreamer can add a cluster timestamp offset, but Unix-epoch packet PTS is not
SMPTE source timecode and does not establish Resolve timeline placement. A
UTC-to-media clock mapping, frame-rate-aware source timecode/date, and a verified
Resolve import representation are separate work; none is implied by enabling
streamable output.

## Global recording shortcut

`GlobalShortcuts` owns a separate session-D-Bus connection and an XDG
GlobalShortcuts portal session for `toggle-recording`. Startup registers the host
application ID `com.cowlark.StudioRecorder` before creating the session;
older portals without the host Registry interface continue without registration.
`PortalIdentity` creates hidden per-user desktop metadata automatically before
registration in `$XDG_DATA_HOME/applications` (default
`~/.local/share/applications`). No installation command or repository data file
is required. Existing custom or packaged entries are preserved. Only metadata
marked as generated by StudioRecorder is refreshed, so moving the binary updates
its executable path on the next run. The metadata persists across exits for
stable portal identity; it does not add a visible launcher. A write failure only
disables shortcut setup, leaving capture and the recording buttons usable.

BindShortcuts requests Meta+R as `LOGO+r`, following the XDG shortcuts syntax.
The desktop controls approval and the final binding and may offer another trigger.
Only Activated signals for this session and action reach the application main
loop. Paused starts a take through Play; Recording stops through the usual EOS
finalization path. Preparation, starting, finalization, shutdown, and all-channels-off
states cannot start overlapping takes. Shortcut setup is independent of capture:
missing support, denial, or session closure warns without stopping capture. Exit
cancels pending consent requests and closes the shortcut session. Synthetic and
headless application runs skip shortcut registration to avoid consent dialogs.

`tests/check_shortcuts.py` runs a private mock portal against the real Vala client.
It checks automatic metadata creation, custom and packaged entry preservation,
executable relocation and quoting, the host identity, Meta+R wire syntax, early and delayed responses,
activation filtering, legacy registration fallback, denial, empty bindings,
invalid session handles, cancellation during both requests, and session cleanup.
The synthetic transport checks exercise repeated toggles through two finalized
takes and rejection with all channels disabled. These checks do not validate a
real desktop backend's consent dialog, key binding, or delivery while unfocused.

File → Preferences displays the actual global recording shortcut and a Change
button. Change opens the desktop's shortcut configuration dialog through
GlobalShortcuts.ConfigureShortcuts (interface version 2). The desktop saves
changes immediately, independently of the recording output form's Save/Cancel
buttons. ShortcutsChanged notifications update the displayed trigger, including
changes made in desktop settings. Unsupported configuration requests and other
errors appear in Preferences; version-one backends retain their existing binding
and direct users to desktop keyboard settings. Configuration does not rebuild
capture or interrupt a take. Mock tests cover reconfiguration, display updates,
session filtering, unsupported configuration, and denied requests. The real
backend's configuration dialog and persistence still require desktop validation.

Preferences uses a resizable two-column form grouped into Recording and Keyboard
shortcuts. Labels align beside their controls, the filename example stays under
the pattern, and detailed pattern tokens are available in an expander. The form
scrolls independently of the fixed Cancel/Save action area. Field mnemonics,
Enter to save from the output entries, and Escape to cancel support keyboard use.
