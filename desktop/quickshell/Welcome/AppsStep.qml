pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Software" as Store

// Two rows of apps, each standing on its rule: the browser and the password
// manager. A beam of light stands on the one chosen, as on the installer's
// Apps screen; the others wait in the dark.
//
// Installed choices apply straight away. Let both downloads share a single
// approval, so choosing the browser cannot lock out the password manager.
Item {
    id: root
    readonly property bool ready: Software.loaded && DefaultApplications.loaded
    readonly property bool offline: NetworkStatus.known && !EthernetState.connected && !WifiState.connected && !NetworkStatus.online
    readonly property var downloads: [browsers, managers].filter(group => group.download)
        .map(group => ({ role: group.job, row: group.download }))
    readonly property bool systemChange: downloads.some(choice => choice.row.source !== "flathub")
    readonly property bool blocked: systemChange && (Software.blockReason !== "" || Software.flowActive || Software.queue.length > 0)
        || (Software.flathubBusy && downloads.some(choice => choice.row.source === "flathub"))
    readonly property string problem: DefaultApplications.error || Software.loadError
    readonly property bool canContinue: !DefaultApplications.busy && (!downloads.length || (!offline && !blocked && ready))
    function proceed() {
        if (!canContinue) return;
        if (downloads.length) {
            if (!Software.installDefaults(downloads)) return;
            browsers.draft = "";
            managers.draft = "";
            return;
        }
        Welcome.move(1);
    }

    KioskIntro {
        title: I18n.tr("Choose your apps.")
        lead: I18n.tr("Your shortcuts follow your choices. You can change them later in Settings.")
    }

    component Choices: Item {
        id: group
        required property string job
        property string draft: ""
        // Stable or Nightly, for a browser that has both; "" as it is.
        property string channel: ""
        readonly property var rows: root.ready ? Software.roleChoices(job) : []
        readonly property var roleState: DefaultApplications.roles[job] || ({})
        readonly property var chosenRow: {
            const row = draft !== "" ? rows.find(entry => entry.option.id === draft)
                : rows.find(entry => Helpers.roleDesktops(entry.option).includes(roleState.pending || roleState.effective));
            return row ? Helpers.channelRow(row, channel, Software.channelOf(row.option)) : null;
        }
        readonly property var download: chosenRow && !chosenRow.ready && (draft !== "" || chosenRow.replaces) ? chosenRow : null
        readonly property string selected: download ? download.desktop : roleState.pending || roleState.effective || ""
        x: Kiosk.px(56)
        width: Kiosk.px(1168)
        height: Kiosk.px(172)
        Accessible.role: Accessible.Grouping
        Accessible.name: title.text
        KioskText {
            id: title
            size: 17
            tone: "fog"
            text: Software.roleWord(group.job, "label")
            Accessible.role: Accessible.Heading
        }
        // Ardia's two channels, beside the row's name while it is the choice.
        Row {
            anchors.right: parent.right
            y: -Kiosk.px(14)
            spacing: Kiosk.px(26)
            visible: !!group.chosenRow && !!group.chosenRow.channel
            KioskText {
                anchors.verticalCenter: parent.verticalCenter
                text: group.chosenRow && group.chosenRow.channel === "nightly"
                    ? I18n.tr("Newest fixes first, less tested. Going back waits until Stable has caught up.")
                    : I18n.tr("Tested releases, for most people.")
                size: 15
                tone: "fog"
            }
            KioskSegmented {
                objectName: "browserChannel"
                label: I18n.tr("Release channel")
                enabled: !Software.queueFrozen
                opacity: enabled ? 1 : 0.45
                current: group.chosenRow ? group.chosenRow.channel || "" : ""
                model: [{ value: "stable", label: I18n.tr("Stable") }, { value: "nightly", label: I18n.tr("Nightly") }]
                onPicked: value => {
                    group.channel = value;
                    if (group.download) Software.requestCheck(group.download.option.attribute);
                }
            }
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: Kiosk.hair
            color: Kiosk.line
        }
        Row {
            anchors.bottom: parent.bottom
            Repeater {
                model: group.rows
                delegate: Item {
                    id: tile
                    required property var modelData
                    readonly property var option: modelData.option
                    readonly property var ids: Helpers.roleDesktops(option)
                    readonly property bool chosen: ids.includes(group.selected)
                    readonly property bool pending: ids.includes(group.roleState.pending)
                    readonly property string detail: pending ? I18n.tr("Pending")
                        : option.id === "none" ? ""
                        : ids.includes(group.roleState.system) ? I18n.tr("Recommended")
                        : modelData.ready ? I18n.tr("Installed")
                        : modelData.source === "flathub" ? I18n.tr("From Flathub")
                        : modelData.source === "vendor" ? I18n.tr("From the maker")
                        : Helpers.size(option.downloadBytes) || I18n.tr("Open source")
                    signal clicked()
                    objectName: "choose-" + option.id
                    width: Math.min(Kiosk.px(146), group.width / group.rows.length)
                    height: Kiosk.px(146)
                    activeFocusOnTab: true
                    Accessible.role: Accessible.RadioButton
                    Accessible.checkable: true
                    Accessible.checked: chosen
                    Accessible.name: option.name
                    Accessible.description: detail
                    Accessible.onPressAction: tile.clicked()
                    onClicked: {
                        if (chosen) return;
                        group.draft = modelData.ready ? "" : option.id;
                        group.channel = "";
                        if (modelData.ready)
                            Software.useDefault(group.job, option.id);
                        else if (option.attribute && modelData.source !== "flathub")
                            Software.requestCheck(option.attribute);
                    }
                    Keys.onPressed: event => {
                        if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
                            if (!event.isAutoRepeat) tile.clicked();
                            event.accepted = true;
                        }
                    }
                    KioskBeam { anchors.fill: parent; lit: tile.chosen }
                    KioskFocusRing { visible: tile.activeFocus; gap: -3; baseRadius: Kiosk.px(17) }
                    MouseArea {
                        id: mouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: tile.clicked()
                    }
                    Item {
                        id: icon
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: Kiosk.px(16)
                        width: Kiosk.px(54)
                        height: width
                        opacity: tile.chosen || mouse.containsMouse ? 1 : 0.55
                        Behavior on opacity { NumberAnimation { duration: Theme.panelFadeDuration } }
                        Store.RoleIcon {
                            visible: !tile.option.glyph
                            option: tile.option
                            desktop: tile.modelData.desktop
                            size: parent.width
                        }
                        KioskIcon {
                            anchors.centerIn: parent
                            visible: !!tile.option.glyph
                            name: tile.option.glyph || ""
                            designSize: 34
                            color: Kiosk.ink
                        }
                    }
                    KioskText {
                        y: Kiosk.px(82)
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: tile.option.name
                        size: 17
                        font.weight: Font.Bold
                        color: tile.chosen || mouse.containsMouse ? Kiosk.ink : Kiosk.unchosenHover
                        elide: Text.ElideRight
                        Accessible.ignored: true
                    }
                    KioskText {
                        y: Kiosk.px(107)
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: tile.detail
                        size: 15
                        tone: tile.chosen ? "ink" : "fog"
                        elide: Text.ElideRight
                        Accessible.ignored: true
                    }
                }
            }
        }
    }

    Choices { id: browsers; job: "browser"; y: Kiosk.px(248); visible: root.ready }
    Choices { id: managers; job: "password"; y: Kiosk.px(434); visible: root.ready }
    Column {
        visible: !root.ready
        x: Kiosk.px(56)
        y: Kiosk.px(270)
        spacing: Kiosk.px(20)
        KioskText {
            text: root.problem || I18n.tr("Checking available apps…")
            size: 20
            tone: root.problem ? "amber" : "fog"
        }
        KioskButton {
            visible: root.problem !== ""
            small: true
            text: I18n.tr("Retry")
            onClicked: Software.refresh()
        }
    }
    KioskFooter {
        nextEnabled: root.canContinue
        nextText: root.downloads.length ? I18n.tr("Install and use") : I18n.tr("Continue")
        onNext: root.proceed()
        KioskLink {
            visible: root.blocked || Welcome.appsPending || Software.flowError !== "" || Software.flathubStartError !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: Welcome.appsPending && Software.setupWait === "confirm" ? I18n.tr("Confirm the installation in Software…")
                : I18n.tr("Review installation in Software…")
            tone: Welcome.appsPending && Software.setupWait === "confirm" ? "amber" : "ink"
            onClicked: Welcome.showSoftware()
        }
        KioskText {
            visible: !root.blocked && !Welcome.appsPending && Software.flowError === "" && Software.flathubStartError === ""
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            text: root.ready && root.problem ? root.problem
                : root.offline ? I18n.tr("You’re offline. Installed apps are ready to use.")
                : root.systemChange && OsBase.arch ? I18n.tr("System apps will be ready after you restart.")
                : root.systemChange ? I18n.tr("Confirm the installation in Software when the download finishes.")
                : root.downloads.length ? I18n.tr("Flathub installs these apps for your account only.")
                : I18n.tr("Keep your current choices or pick another app.")
            tone: root.problem || root.offline ? "amber" : "fog"
            size: 17
            wrapMode: Text.WordWrap
        }
    }
}
