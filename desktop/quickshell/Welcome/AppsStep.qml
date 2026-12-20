pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Software" as Store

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

    Column {
        x: Kiosk.px(64)
        y: Kiosk.px(34)
        width: parent.width - Kiosk.px(128)
        spacing: Kiosk.px(8)
        KioskText {
            text: I18n.tr("Choose your apps.")
            size: 40
            font.weight: Font.Bold
            font.letterSpacing: -Kiosk.px(1)
            Accessible.role: Accessible.Heading
        }
        KioskText {
            width: parent.width
            text: I18n.tr("Your shortcuts follow your choices. You can change them later in Settings.")
            size: 19
            tone: "fog"
            wrapMode: Text.WordWrap
        }
    }

    component Choices: KioskCard {
        id: group
        required property string job
        required property int columns
        property string draft: ""
        readonly property var rows: root.ready ? Software.roleChoices(job) : []
        readonly property var roleState: DefaultApplications.roles[job] || ({})
        readonly property var download: rows.find(row => row.option.id === draft && !row.ready) || null
        readonly property string selected: download ? download.desktop : roleState.pending || roleState.effective || ""
        height: Kiosk.px(446)
        KioskText {
            x: Kiosk.px(24)
            y: Kiosk.px(22)
            size: 22
            font.weight: Font.Bold
            text: Software.roleWord(group.job, "label")
            Accessible.role: Accessible.Heading
        }
        Grid {
            id: grid
            width: parent.width - Kiosk.px(40)
            x: Kiosk.px(20)
            y: Kiosk.px(72)
            columns: group.columns
            spacing: Kiosk.px(10)
            Repeater {
                model: group.rows
                delegate: Rectangle {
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
                    width: (grid.width - grid.spacing * (grid.columns - 1)) / grid.columns
                    height: Kiosk.px(group.columns === 2 ? 80 : 62)
                    radius: Kiosk.px(12)
                    color: chosen ? Kiosk.accentTint : mouse.containsMouse ? Kiosk.card2 : "transparent"
                    border.width: Math.max(1, Kiosk.px(1))
                    border.color: chosen ? Kiosk.accentLine : Kiosk.line2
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
                    KioskFocusRing { visible: tile.activeFocus; baseRadius: tile.radius }
                    MouseArea {
                        id: mouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: tile.clicked()
                    }
                    Store.RoleIcon {
                        id: icon
                        x: Kiosk.px(16)
                        anchors.verticalCenter: parent.verticalCenter
                        option: tile.option
                        desktop: tile.modelData.desktop
                        size: Kiosk.px(34)
                    }
                    Column {
                        anchors.left: icon.right
                        anchors.leftMargin: Kiosk.px(13)
                        anchors.right: radio.left
                        anchors.rightMargin: Kiosk.px(8)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Kiosk.px(2)
                        KioskText {
                            width: parent.width
                            text: tile.option.name
                            size: 17
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        KioskText {
                            width: parent.width
                            visible: tile.detail !== ""
                            text: tile.detail
                            size: 14
                            tone: tile.chosen ? "accent" : "fog"
                            elide: Text.ElideRight
                        }
                    }
                    KioskRadio {
                        id: radio
                        anchors.right: parent.right
                        anchors.rightMargin: Kiosk.px(16)
                        anchors.verticalCenter: parent.verticalCenter
                        checked: tile.chosen
                    }
                }
            }
        }
    }

    Row {
        x: Kiosk.px(64)
        y: Kiosk.px(148)
        spacing: Kiosk.px(24)
        visible: root.ready
        Choices { id: browsers; job: "browser"; columns: 2; width: Kiosk.px(680) }
        Choices { id: managers; job: "password"; columns: 1; width: Kiosk.px(448) }
    }
    Column {
        visible: !root.ready
        anchors.centerIn: parent
        spacing: Kiosk.px(16)
        KioskText {
            text: root.problem || I18n.tr("Checking available apps…")
            tone: root.problem ? "amber" : "fog"
        }
        KioskButton {
            visible: root.problem !== ""
            anchors.horizontalCenter: parent.horizontalCenter
            text: I18n.tr("Retry")
            onClicked: Software.refresh()
        }
    }
    KioskFooter {
        width: parent.width
        anchors.bottom: parent.bottom
        nextEnabled: root.canContinue
        nextText: root.downloads.length ? I18n.tr("Install and use") : I18n.tr("Continue")
        onNext: root.proceed()
        KioskLink {
            visible: root.blocked || Welcome.appsPending || Software.flowError !== "" || Software.flathubStartError !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Review installation in Software…")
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
            size: 15
            wrapMode: Text.WordWrap
        }
    }
}
