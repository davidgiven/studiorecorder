PYTHON ?= python3

.DEFAULT_GOAL := all

VALAC ?= valac
UNCRUSTIFY ?= uncrustify
PANDOC ?= pandoc
VALA_PACKAGES = --pkg gtk4 --pkg gtk4-x11 --pkg x11 --pkg libadwaita-1 --pkg libpanel-1 --pkg gstreamer-1.0 --pkg gio-unix-2.0 --pkg posix
VALA_CAPTURE = src/VideoMode.vala src/camera-controls.vala src/capture-utils.vala src/Input.vala src/Camera.vala src/CameraControl.vala src/CameraControls.vala src/DesktopCapture.vala src/test-sources.vala
VALA_CORE = $(VALA_CAPTURE) src/Registry.vala src/AlsaDevices.vala src/AudioFormat.vala src/PipelineGraphExport.vala src/CameraControlRow.vala src/CameraControlsPanel.vala src/VideoModePanel.vala src/Preferences.vala src/RecordingOutput.vala src/PreferencesDialog.vala src/WindowGeometry.vala \
	src/RollingFramerate.vala src/VideoTrack.vala src/Recorder.vala src/RecordingWorkspace.vala src/ThumbnailImage.vala src/VideoControlsView.vala src/PortalIdentity.vala src/GlobalShortcuts.vala src/Application.vala
VALA_NATIVE = src/native.vapi src/v4l2.vapi
VALA_FLAGS = -g $(VALA_PACKAGES) -X -Isrc -X -lX11 -X -lm

.PHONY: all run test format clean
all: studio-recorder

clean:
	$(RM) -r .obj studio-recorder

format:
	$(UNCRUSTIFY) -c uncrustify.cfg -l VALA --replace --no-backup $(wildcard src/*.vala tests/*.vala)
	$(PANDOC) --from=gfm --to=gfm --wrap=auto --columns=80 README.md --output=README.md

studio-recorder: $(VALA_CORE) $(VALA_NATIVE) src/main.vala
	mkdir -p .obj/app
	$(VALAC) $(VALA_FLAGS) --directory .obj/app -o $(abspath $@) $(VALA_CORE) $(VALA_NATIVE) src/main.vala

.obj/test-unit: $(VALA_CORE) $(VALA_NATIVE) tests/FakeCameraControls.vala tests/tests.vala
	mkdir -p .obj/unit
	$(VALAC) $(VALA_FLAGS) --directory .obj/unit -o $(abspath $@) $(VALA_CORE) $(VALA_NATIVE) tests/FakeCameraControls.vala tests/tests.vala

run: all
	./studio-recorder $(ARGS)

test: all .obj/test-unit .obj/test-portal .obj/test-shortcuts
	G_DEBUG=fatal-criticals ./.obj/test-unit
	$(PYTHON) tests/check_recording.py
	$(PYTHON) tests/check_portal.py
	$(PYTHON) tests/check_shortcuts.py

.obj/test-portal: $(VALA_CAPTURE) $(VALA_NATIVE) tests/portal-test.vala
	mkdir -p .obj/portal
	$(VALAC) $(VALA_FLAGS) --directory .obj/portal -o $(abspath $@) $(VALA_CAPTURE) $(VALA_NATIVE) tests/portal-test.vala

# Optional display-dependent widget checks; run ./.obj/test-controls-ui in a desktop session.
.obj/test-controls-ui: $(VALA_CAPTURE) $(VALA_NATIVE) src/CameraControlRow.vala tests/FakeCameraControls.vala tests/control-ui-test.vala
	mkdir -p .obj/controls-ui
	$(VALAC) $(VALA_FLAGS) --directory .obj/controls-ui -o $(abspath $@) $(VALA_CAPTURE) $(VALA_NATIVE) src/CameraControlRow.vala tests/FakeCameraControls.vala tests/control-ui-test.vala

# Display-dependent integration check for source selection and stable widgets across rebuilds.
.obj/test-preview-ui: $(VALA_CORE) $(VALA_NATIVE) tests/preview-ui-test.vala
	mkdir -p .obj/preview-ui
	$(VALAC) $(VALA_FLAGS) --directory .obj/preview-ui -o $(abspath $@) $(VALA_CORE) $(VALA_NATIVE) tests/preview-ui-test.vala

.obj/test-shortcuts: src/PortalIdentity.vala src/GlobalShortcuts.vala tests/shortcuts-test.vala
	mkdir -p .obj/shortcuts
	$(VALAC) --pkg gio-unix-2.0 --pkg posix --directory .obj/shortcuts -o $(abspath $@) src/PortalIdentity.vala src/GlobalShortcuts.vala tests/shortcuts-test.vala
