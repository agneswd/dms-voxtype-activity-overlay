import QtQuick
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins
import qs.DCommon.Widgets
import "./dms-common"

PluginSettings {
    id: root
    pluginId: "voxtypeActivityOverlay"

    // Synced directly with VoxType's config.toml via `voxtype config get/set`.
    property bool voxtypeConfigSupported: false
    property bool outputModeReady: false
    property bool outputModeBusy: false
    property bool includeFileOutputMode: false
    property string voxtypeOutputMode: "type"
    property string previousOutputMode: "type"
    property string pendingOutputMode: ""

    readonly property var outputModeOptions: {
        const opts = [
            { label: I18n.tr("Type into focused window"), value: "type" },
            { label: I18n.tr("Copy to clipboard"), value: "clipboard" },
            { label: I18n.tr("Paste (clipboard + Ctrl+V)"), value: "paste" }
        ]
        if (includeFileOutputMode || voxtypeOutputMode === "file")
            opts.push({ label: I18n.tr("Write to file"), value: "file" })
        return opts
    }

    readonly property var outputModeLabels: {
        const labels = []
        for (let i = 0; i < outputModeOptions.length; i++)
            labels.push(outputModeOptions[i].label)
        return labels
    }

    function outputModeLabelFor(mode) {
        for (let i = 0; i < outputModeOptions.length; i++) {
            if (outputModeOptions[i].value === mode)
                return outputModeOptions[i].label
        }
        return mode
    }

    function outputModeValueFor(label) {
        for (let i = 0; i < outputModeOptions.length; i++) {
            if (outputModeOptions[i].label === label)
                return outputModeOptions[i].value
        }
        return ""
    }

    function applyOutputMode(nextMode) {
        if (!outputModeReady || outputModeBusy || !nextMode || nextMode === voxtypeOutputMode)
            return

        previousOutputMode = voxtypeOutputMode
        pendingOutputMode = nextMode
        voxtypeOutputMode = nextMode
        outputModeBusy = true
        outputModeSetter.running = true
    }

    Process {
        id: outputModeReader
        property string outputText: ""

        command: ["voxtype", "config", "get", "output.mode"]
        running: true

        stdout: StdioCollector {
            onStreamFinished: outputModeReader.outputText = text
        }

        onRunningChanged: {
            if (running)
                outputText = ""
        }

        onExited: exitCode => {
            const mode = outputText.trim()
            const known = mode === "type" || mode === "clipboard" || mode === "paste" || mode === "file"
            if (exitCode === 0 && known) {
                if (mode === "file")
                    root.includeFileOutputMode = true
                root.voxtypeOutputMode = mode
                root.voxtypeConfigSupported = true
                root.outputModeReady = true
            } else {
                root.voxtypeConfigSupported = false
                root.outputModeReady = false
            }
        }
    }

    // Live streaming sends each chunk to the output separately, so clipboard and
    // paste would keep only the last chunk. They need the whole text on stop.
    // VoxType versions without streaming_commit skip that step.
    Process {
        id: outputModeSetter
        property string stdoutText: ""
        property string stderrText: ""

        command: [
            "sh", "-c",
            "case \"$1\" in clipboard|paste) commit=on_stop ;; *) commit=live ;; esac; if voxtype config get output.streaming_commit >/dev/null 2>&1; then voxtype config set output.streaming_commit \"$commit\" >/dev/null || exit 1; fi; voxtype config set output.mode \"$1\" >/dev/null && if systemctl --user is-active --quiet voxtype.service 2>/dev/null; then if systemctl --user restart voxtype.service; then echo restarted; else echo restart-failed; fi; else echo manual; fi",
            "--",
            root.pendingOutputMode
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: outputModeSetter.stdoutText = text
        }

        stderr: StdioCollector {
            onStreamFinished: outputModeSetter.stderrText = text
        }

        onRunningChanged: {
            if (running) {
                stdoutText = ""
                stderrText = ""
            }
        }

        onExited: exitCode => {
            root.outputModeBusy = false
            if (exitCode !== 0) {
                root.voxtypeOutputMode = root.previousOutputMode
                const details = stderrText.trim() || "voxtype config set exited with code " + exitCode
                ToastService.showError(I18n.tr("Failed to update VoxType output mode"), details)
                return
            }

            const result = stdoutText.trim()
            if (result === "restart-failed") {
                const details = stderrText.trim() || I18n.tr("Restart VoxType manually to apply the new output mode.")
                ToastService.showError(I18n.tr("VoxType restart failed"), details)
            } else if (result === "manual") {
                ToastService.showInfo(
                    I18n.tr("VoxType output mode updated"),
                    I18n.tr("Restart VoxType to apply the new output mode.")
                )
            }
        }
    }

    SettingsCard {
        SectionTitle {
            text: I18n.tr("Visualizer")
            icon: "graphic_eq"
            showReset: visualizerMode.isDirty || visualizerSensitivity.isDirty || showCancelButton.isDirty
            onResetClicked: {
                visualizerMode.resetToDefault()
                visualizerSensitivity.resetToDefault()
                showCancelButton.resetToDefault()
            }
        }

        SelectionSettingPlus {
            id: visualizerMode
            settingKey: "visualizerMode"
            label: I18n.tr("Visualizer Mode")
            description: I18n.tr("Show a smooth scrolling waveform or live frequency bars while recording.")
            options: [
                { label: I18n.tr("Scrolling Waveform"), value: "waveform" },
                { label: I18n.tr("Frequency Bars"), value: "bars" }
            ]
            defaultValue: "waveform"
        }

        Separator {}

        SliderSettingPlus {
            id: visualizerSensitivity
            settingKey: "visualizerSensitivity"
            label: I18n.tr("Visualizer Sensitivity")
            description: I18n.tr("Scale how much the visualizer reacts without changing VoxType itself.")
            defaultValue: 180
            minimum: 50
            maximum: 300
            unit: "%"
            leftLabel: "50%"
            rightLabel: "300%"
        }

        Separator {}

        ToggleSettingPlus {
            id: showCancelButton
            settingKey: "showCancelButton"
            label: I18n.tr("Show Cancel Button")
            description: I18n.tr("Show a button that cancels the current recording or transcription. Hidden while text is typed live.")
            defaultValue: true
        }
    }

    SettingsCard {
        SectionTitle {
            text: I18n.tr("Transcript")
            icon: "subtitles"
            showReset: showTranscriptText.isDirty || transcriptDisplayMs.isDirty
            onResetClicked: {
                showTranscriptText.resetToDefault()
                transcriptDisplayMs.resetToDefault()
            }
        }

        ToggleSettingPlus {
            id: showTranscriptText
            settingKey: "showTranscriptText"
            label: I18n.tr("Show Final Transcript")
            description: I18n.tr("Display the final recognized text after VoxType finishes transcribing.")
            defaultValue: true
        }

        Separator { visible: showTranscriptText.value }

        SliderSettingPlus {
            id: transcriptDisplayMs
            settingKey: "transcriptDisplayMs"
            label: I18n.tr("Transcript Time on Screen")
            description: I18n.tr("Choose how long the final transcript stays visible.")
            defaultValue: 3600
            minimum: 1000
            maximum: 8000
            unit: "ms"
            leftLabel: "1 sec"
            rightLabel: "8 sec"
            visible: showTranscriptText.value
        }
    }

    SettingsCard {
        visible: root.voxtypeConfigSupported

        SectionTitle {
            text: I18n.tr("VoxType")
            icon: "keyboard"
        }

        Item {
            id: outputModeSetting
            width: parent.width
            implicitHeight: outputModeColumn.implicitHeight
            enabled: !root.outputModeBusy
            opacity: enabled ? 1 : 0.5
            Behavior on opacity { NumberAnimation { duration: Theme.shortDuration } }

            HoverHandler {
                id: outputModeHover
            }

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: -12
                anchors.rightMargin: -12
                anchors.topMargin: -6
                anchors.bottomMargin: -6
                radius: Theme.cornerRadius
                color: outputModeHover.hovered ? Theme.withAlpha(Theme.primary, 0.08) : "transparent"
                Behavior on color { ColorAnimation { duration: 150 } }
            }

            Column {
                id: outputModeColumn
                anchors.fill: parent
                spacing: Theme.spacingXS

                Item {
                    width: parent.width
                    height: 32

                    Row {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spacingXS

                        StyledText {
                            text: I18n.tr("Output Mode")
                            font.pixelSize: Theme.fontSizeLarge
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            width: Math.min(implicitWidth, parent.width - 20)
                        }

                        DIcon {
                            id: outputModeInfoIcon
                            name: "info"
                            size: 16
                            color: Theme.primary
                            anchors.verticalCenter: parent.verticalCenter
                            opacity: 0.6

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                onEntered: outputModeTooltip.show(
                                    I18n.tr("Updates output.mode in VoxType's config.toml and restarts voxtype.service if active. With streaming, Type writes as you speak; Clipboard and Paste deliver the whole text when you stop. Compositor keybinds with --type, --clipboard, or --paste still override this."),
                                    outputModeInfoIcon
                                )
                                onExited: outputModeTooltip.hide()
                            }
                        }
                    }
                }

                DDropdown {
                    id: outputModeDropdown
                    width: parent.width
                    compactMode: true
                    currentValue: root.outputModeLabelFor(root.voxtypeOutputMode)
                    options: root.outputModeLabels
                    onValueChanged: newLabel => {
                        root.applyOutputMode(root.outputModeValueFor(newLabel))
                    }
                }

                DTooltipV2 { id: outputModeTooltip }
            }
        }
    }

    SettingsCard {
        SectionTitle {
            text: I18n.tr("Appearance")
            icon: "opacity"
            showReset: pillOpacity.isDirty || transcriptOpacity.isDirty
            onResetClicked: {
                pillOpacity.resetToDefault()
                transcriptOpacity.resetToDefault()
            }
        }

        SliderSettingPlus {
            id: pillOpacity
            settingKey: "pillOpacity"
            label: I18n.tr("Pill Opacity")
            description: I18n.tr("Set the opacity of the recording pill.")
            defaultValue: 94
            minimum: 10
            maximum: 100
            unit: "%"
            leftLabel: "10%"
            rightLabel: "100%"
        }

        Separator { visible: showTranscriptText.value }

        SliderSettingPlus {
            id: transcriptOpacity
            settingKey: "transcriptOpacity"
            label: I18n.tr("Transcript Opacity")
            description: I18n.tr("Set the opacity of the final transcript bubble.")
            defaultValue: 96
            minimum: 10
            maximum: 100
            unit: "%"
            leftLabel: "10%"
            rightLabel: "100%"
            visible: showTranscriptText.value
        }
    }
}
