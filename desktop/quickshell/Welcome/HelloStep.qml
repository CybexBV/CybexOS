pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "../Common"
import "../Common/KeybindEditor.js" as Editor

// Hello, in the composition of the installer's first screen: one very large
// line, what the guide is for, and the X at the right. Under it stands what
// the installer already set, read from the live backends, so nothing is asked
// twice: every value opens the place to change it, an installer-style sheet,
// or Settings for the network, for which the guide steps aside. What comes
// next stands on the line of steps.
//
// With the assistant on this system, the last line says where to find
// Ask Cybex once the guide is done, with its shortcut as the keybindings
// have it. Nothing on the step moves.
Item {
    id: root
    readonly property var region: SystemSettings.region.snapshot
    readonly property var layouts: (SystemSettings.input.snapshot.keyboard || {}).layouts || []
    readonly property var catalog: SystemSettings.input.snapshot.catalog || []
    readonly property bool online: EthernetState.connected || WifiState.connected || NetworkStatus.online
    property string hostName: ""
    // xkb's own descriptions ("English (US)"); a layout missing from the
    // catalog keeps its code.
    function layoutName(entry) {
        const layout = root.catalog.find(choice => choice.value === entry.layout);
        const variant = layout && entry.variant ? (layout.variants || []).find(choice => choice.value === entry.variant) : null;
        return variant ? variant.label : layout ? layout.label : entry.layout + (entry.variant ? " · " + entry.variant : "");
    }
    function city(zone) { return String(zone || "").split("/").pop().replace(/_/g, " "); }
    // `missing` marks a value the backends could not read: it is not lit like
    // the ones the installer set.
    readonly property var rows: [
        {label: I18n.tr("Language"), value: region.locale ? I18n.localeName(region.locale) : I18n.tr("Not available"),
            sheet: "language", missing: !region.locale},
        {label: I18n.tr("Keyboard"), value: layouts.map(entry => root.layoutName(entry)).join(", ") || I18n.tr("Not available"),
            sheet: "keyboard", missing: layouts.length === 0},
        {label: I18n.tr("Time zone"), value: region.timezone ? root.city(region.timezone) + " · "
                + Qt.formatTime(clock.date, Settings.timeFormat) : I18n.tr("Not available"),
            sheet: "timezone", missing: !region.timezone},
        {label: I18n.tr("Network"), value: EthernetState.connected ? I18n.tr("Ethernet · connected")
                : WifiState.connected ? I18n.format("%1 · connected", [WifiState.name]) : online ? I18n.tr("Connected") : I18n.tr("Not connected"),
            note: online ? "" : I18n.tr("You can explore offline, too."), settings: "network", warn: !online}
    ]
    Claim { active: root.visible; onClaimed: EthernetState.acquire(); onReleased: EthernetState.release() }
    SystemClock { id: clock; precision: SystemClock.Minutes; enabled: root.visible }
    Connections {
        target: WallClock
        enabled: root.visible

        function onJumped() {
            WallClock.resync(clock);
        }
    }

    // ---- Ask Cybex -------------------------------------------------------------
    // One read for the keycaps, once on screen; the default key until it arrives.
    Claim { active: root.visible && Assistant.available && !Keybindings.loaded; onClaimed: Keybindings.refresh() }
    readonly property var assistantKeys: Keybindings.loaded ? Keybindings.keysFor("shell.assistant") : ["SUPER + I"]
    readonly property var shortcutParts: assistantKeys.length > 0 ? Editor.display(assistantKeys[0]) : []
    readonly property string shortcut: shortcutParts.join(" + ")
    // Tap to type, hold to talk when dictation can listen; without a key,
    // the launcher still takes a question.
    readonly property string askHint: root.shortcut === "" ? I18n.tr("Type a question in the launcher.")
        : Assistant.voiceAvailable ? I18n.tr("Tap to type. Hold to talk.") : I18n.tr("Tap to type a question.")
    FileView {
        path: "/etc/hostname"
        printErrors: false
        blockLoading: true
        onLoaded: root.hostName = text().trim()
    }

    KioskArt { anchors.fill: parent; name: "start" }
    KioskHeading {
        x: Kiosk.px(56)
        y: Kiosk.px(108)
        width: Kiosk.px(590)
        text: I18n.tr("Welcome\nhome.")
        size: 128
    }
    Column {
        x: Kiosk.px(56)
        y: Kiosk.px(346)
        width: Kiosk.px(584)
        KioskText {
            width: parent.width
            text: I18n.format("%1, a few quick steps make this desktop yours. Each choice applies the moment you pick it.", [Welcome.firstName])
            size: 20
            wrapMode: Text.WordWrap
        }
        Item { width: 1; height: Kiosk.px(12) }
        Repeater {
            model: root.rows
            delegate: KioskFact {
                id: row
                required property var modelData
                label: modelData.label
                designColumn: 156
                KioskLink {
                    id: value
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, parent.width)
                    text: row.modelData.value
                    size: 19
                    tone: row.modelData.warn ? "amber" : "ink"
                    opacity: row.modelData.missing ? 0.7 : 1
                    elide: Text.ElideRight
                    Accessible.name: I18n.format("%1: %2. Change", [row.modelData.label, row.modelData.value])
                    onClicked: {
                        if (row.modelData.sheet) {
                            Welcome.openSheet(row.modelData.sheet);
                        } else {
                            Welcome.stepAside(false);
                            Settings.showPanel(row.modelData.settings);
                        }
                    }
                }
                KioskText {
                    visible: text !== ""
                    anchors.left: value.right
                    anchors.leftMargin: Kiosk.px(16)
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.note || ""
                    tone: "fog"
                    elide: Text.ElideRight
                }
            }
        }
        KioskFact {
            id: askCard
            objectName: "helloAskCybex"
            // Read as one: the name, its keys and how to use it.
            readonly property string plainText: [I18n.tr("Ask Cybex"), root.shortcut, root.askHint]
                .filter(part => part !== "").join(". ") // i18n: untranslated (separator)
            visible: Assistant.available
            label: I18n.tr("Ask Cybex")
            designColumn: 156
            Accessible.role: Accessible.StaticText
            Accessible.name: plainText
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Kiosk.px(4)
                Repeater {
                    model: root.shortcutParts
                    delegate: Row {
                        id: part
                        required property string modelData
                        required property int index
                        spacing: Kiosk.px(4)
                        KioskText { anchors.verticalCenter: parent.verticalCenter; visible: part.index > 0; text: "+"; size: 13; tone: "faint" } // i18n: untranslated (key separator)
                        KioskKeycap { anchors.verticalCenter: parent.verticalCenter; small: true; text: part.modelData }
                    }
                }
                KioskText {
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: root.shortcut !== "" ? Kiosk.px(12) : 0
                    text: root.askHint
                    tone: "fog"
                    Accessible.ignored: true
                }
            }
        }
    }
    Row {
        x: Kiosk.px(56)
        y: Kiosk.px(622)
        height: Kiosk.px(68)
        spacing: Kiosk.px(30)
        KioskButton {
            kind: "primary"
            text: I18n.tr("Get started")
            icon: "chevron_right"
            iconRight: true
            onClicked: Welcome.move(1)
        }
        KioskLink {
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Not now")
            size: 19
            onClicked: Welcome.dismiss()
        }
        KioskText {
            anchors.verticalCenter: parent.verticalCenter
            width: Kiosk.px(640) - parent.x - x
            text: I18n.tr("About 5 minutes. Everything here is also in Settings.")
            size: 15
            tone: "fog"
            wrapMode: Text.WordWrap
        }
    }
    // Where Back stands on the other steps: whose computer this is.
    KioskText {
        anchors.right: parent.right
        anchors.rightMargin: Kiosk.px(56)
        y: Kiosk.px(736)
        width: Kiosk.px(330)
        height: Kiosk.px(44)
        horizontalAlignment: Text.AlignRight
        verticalAlignment: Text.AlignVCenter
        text: [Welcome.userName, root.hostName, I18n.format("Cybex OS %1", [Welcome.version])]
            .filter(part => part !== "").join(" · ") // i18n: untranslated (separator)
        tone: "faint"
        elide: Text.ElideLeft
    }
}
