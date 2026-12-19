pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers

// The review of a prepared update: what people recognise first, the rest
// counted, and every detail one disclosure away. Installing stays explicit.
Item {
    id: root

    property var service: Updates
    property bool details: false
    readonly property var review: service.review
    readonly property bool update: service.deployment.changeKind === "update"
    readonly property var cybexos: review.components.find(row => row.id === "cybexos") || null
    readonly property var nixos: review.components.find(row => row.id === "nixos") || null
    readonly property string nixosRelease: nixos ? Helpers.versionParts("nixos", nixos.after).text : ""
    // Arch Linux names a mirror snapshot, not a release.
    readonly property bool archUpdates: review.components.some(row => row.id === "arch")
    readonly property var notes: Helpers.noteItems(service.deployment.notes || "", 6)
    readonly property var firmware: service.deployment.firmware || ({})
    readonly property var devices: firmware.devices || []
    readonly property bool firmwareOnly: service.deployment.scope === "firmware"
    readonly property string size: Helpers.sizeChange(review.sizeChange)
    readonly property bool onlyTools: review.components.length === 0 && review.apps.length === 0
    // The Cybex OS version this update installs, when it brings one: from
    // the review, else from the prepared record (a release prepared with
    // packages). The heading names it, so a newer release offered above
    // the review can't be mistaken for the one that installs (2026-11-24
    // review).
    readonly property var deployment: service.deployment
    readonly property string version: !update || firmwareOnly ? ""
        : cybexos ? cybexos.after
        : ["cybexos", "both"].includes(deployment.scope) && (deployment.availableVersion || "") !== ""
            && deployment.availableVersion !== deployment.installedVersion ? deployment.availableVersion : ""
    readonly property bool newerShown: service.newerRelease !== ""
        || (service.replacement !== null && service.replacement.state !== "waiting")

    function title() {
        if (!update)
            return I18n.tr("A system change is ready to apply");
        return version !== "" ? I18n.format("Cybex OS %1 is ready to install", [version])
            : I18n.tr("An update is ready to install");
    }

    function subtitle() {
        if (firmwareOnly) return I18n.tr("Device firmware updates");
        if (version !== "")
            return nixosRelease !== "" ? I18n.format("With the latest NixOS %1 updates", [nixosRelease])
                : archUpdates ? I18n.tr("With the latest Arch Linux updates")
                : I18n.tr("Desktop, settings and system tools");
        if (nixosRelease !== "")
            return I18n.format("The latest NixOS %1 updates", [nixosRelease]);
        if (archUpdates)
            return I18n.tr("The latest Arch Linux updates");
        return update ? I18n.tr("Updated apps and system components") : I18n.tr("Changes to your system configuration");
    }

    component Chip: Rectangle {
        id: chip
        property string text: ""
        property color ink: Theme.textMid
        property color fill: Theme.chip
        width: chipText.implicitWidth + Theme.scaled(16)
        height: chipText.implicitHeight + Theme.scaled(6)
        radius: height / 2
        color: fill
        Text {
            id: chipText
            anchors.centerIn: parent
            text: chip.text
            color: chip.ink
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightSemibold
            textFormat: Text.PlainText
        }
    }

    Flickable {
        id: flick
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: footer.top
        contentWidth: width
        contentHeight: column.implicitHeight + Theme.scaled(40)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        Controls.ScrollBar.vertical: Controls.ScrollBar {}

        // One centred column of at most 560 px, as on every Software Update
        // page; the window keeps its size.
        Column {
            id: column
            x: Math.round((flick.width - width) / 2)
            y: Theme.scaled(24)
            width: Math.min(flick.width - Theme.scaled(56), Theme.scaled(560))
            spacing: Theme.scaled(10)

            Row {
                width: parent.width
                spacing: Theme.scaled(16)
                Rectangle {
                    width: Theme.scaled(56)
                    height: width
                    radius: Theme.scaled(16)
                    color: Theme.chip
                    Sym {
                        anchors.centerIn: parent
                        name: "download"
                        size: Theme.scaled(28)
                        color: Theme.accentText
                    }
                }
                Column {
                    width: parent.width - Theme.scaled(72)
                    spacing: Theme.scaled(4)
                    Text {
                        objectName: "updateTitle"
                        width: parent.width
                        text: root.title()
                        color: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.heading
                        font.weight: Theme.weightSemibold
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                        Accessible.role: Accessible.Heading
                        Accessible.name: text
                    }
                    Text {
                        width: parent.width
                        text: root.subtitle()
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }
                    Flow {
                        width: parent.width
                        topPadding: Theme.scaled(6)
                        spacing: Theme.scaled(6)
                        Chip { text: root.firmwareOnly ? I18n.tr("Ready to install") : I18n.tr("Downloaded and checked"); ink: Theme.ok; fill: Theme.okBg }
                        Chip { objectName: "updateRestartChip"; visible: (!root.firmwareOnly && root.deployment.restartRequired !== false) || root.devices.some(device => device.needsReboot); text: root.devices.some(device => device.needsShutdown) ? I18n.tr("Shutdown required") : I18n.tr("Restart required"); ink: Theme.amber; fill: Theme.amberBg }
                        Chip { visible: root.size !== ""; text: I18n.format("%1 on disk", [root.size]) }
                    }
                }
            }

            // A Cybex OS release published after this update was prepared.
            // Background preparation usually prepares again by itself, so
            // the updates install together. Installing the prepared update
            // stays possible; it is replaced only once the new one is ready,
            // and an attempt that did not finish says why here.
            Rectangle {
                objectName: "updateNewerRelease"
                // Newer packages NixOS hasn't built yet need nothing from
                // the person: preparing again would only wait again.
                visible: root.newerShown
                width: parent.width
                height: Math.max(newer.implicitHeight, prepareAgain.height) + Theme.scaled(24)
                radius: Theme.chipRadius + 3
                color: Theme.cardFill
                border.width: 1
                border.color: Theme.hairlineSoft
                Column {
                    id: newer
                    x: Theme.scaled(14)
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - prepareAgain.width - Theme.scaled(40)
                    spacing: Theme.scaled(2)
                    Text {
                        width: parent.width
                        text: root.service.newerRelease !== "" ? I18n.format("Cybex OS %1 is available", [root.service.newerRelease])
                            : I18n.tr("Newer system updates are available")
                        color: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: Theme.weightSemibold
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }
                    Text {
                        objectName: "updateNewerReleaseDetail"
                        width: parent.width
                        text: {
                            const attempt = root.service.replacement;
                            if (attempt && attempt.state === "waiting")
                                return I18n.tr("It waits for NixOS to finish building packages it needs. You can install the update below now.");
                            if (attempt)
                                return I18n.format("It could not be prepared: %1 You can install the update below now.", [attempt.error]);
                            return I18n.tr("It was released after this update was prepared. Prepare again to include it.");
                        }
                        color: Theme.textDim
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        wrapMode: Text.Wrap
                        maximumLineCount: 4
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                }
                // A second choice, on the chip: Install update, in the
                // footer, stays the page's one primary action.
                UpdateButton {
                    id: prepareAgain
                    objectName: "updatePrepareAgain"
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(12)
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "download"
                    text: I18n.tr("Prepare again")
                    enabled: !root.service.runActive && !root.service.requestPending
                    onTriggered: root.service.prepareAgain()
                }
            }

            SectionTitle {
                visible: root.review.components.length > 0
                text: I18n.tr("Important changes")
            }
            ComponentChanges {
                width: parent.width
                components: root.review.components
            }

            SectionTitle {
                visible: root.devices.length > 0
                text: I18n.tr("Device firmware")
            }
            Column {
                width: parent.width
                visible: root.devices.length > 0
                spacing: Theme.scaled(8)
                Repeater {
                    model: root.devices
                    delegate: ChangeRow {
                        required property var modelData
                        required property int index
                        objectName: "updateFirmwareDevice"
                        width: parent.width
                        divider: index > 0
                        glyph: "devices"
                        title: modelData.name
                        detail: modelData.vendor || ""
                        before: modelData.from || ""
                        after: modelData.to || ""
                    }
                }
                Text {
                    width: parent.width
                    text: I18n.tr("Firmware is included when you install this update. Keep external power connected. Firmware changes cannot be undone by restoring the previous OS version.")
                    color: Theme.textMid
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
                Text {
                    visible: root.devices.some(device => device.affectsFde)
                    width: parent.width
                    text: I18n.tr("This firmware can change disk-encryption measurements. Keep your disk passphrase or recovery key available for the next boot.")
                    color: Theme.amber
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
            }
            Text {
                visible: root.firmware.state === "unavailable"
                width: parent.width
                text: I18n.tr(root.firmware.error || "")
                color: Theme.amber
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }

            SectionTitle {
                visible: root.review.apps.length > 0
                text: I18n.format("Apps · %1", [root.review.apps.length])
            }
            Grid {
                id: apps
                visible: root.review.apps.length > 0
                width: parent.width
                columns: width >= Theme.scaled(460) ? 2 : 1
                columnSpacing: Theme.scaled(8)
                rowSpacing: Theme.scaled(8)
                Repeater {
                    model: root.review.apps
                    delegate: AppTile {
                        required property var modelData
                        objectName: "updateApp"
                        width: (apps.width - apps.columnSpacing * (apps.columns - 1)) / apps.columns
                        app: modelData
                    }
                }
            }

            // A change without recognisable components or apps (a personal
            // command-line package) is listed here rather than hidden.
            SectionTitle {
                visible: root.onlyTools && root.review.tools.length > 0
                text: I18n.format("Programs · %1", [root.review.tools.length])
            }
            Rectangle {
                visible: root.onlyTools && root.review.tools.length > 0
                width: parent.width
                height: tools.implicitHeight
                radius: Theme.chipRadius + 3
                color: Theme.cardFill
                border.width: 1
                border.color: Theme.hairlineSoft
                Column {
                    id: tools
                    width: parent.width
                    Repeater {
                        model: root.onlyTools ? root.review.tools.slice(0, 20) : []
                        delegate: ChangeRow {
                            required property var modelData
                            required property int index
                            objectName: "updatePackageChange"
                            width: tools.width
                            divider: index > 0
                            glyph: "terminal-2"
                            title: modelData.name
                            before: modelData.before
                            after: modelData.after
                            kind: modelData.kind
                        }
                    }
                }
            }

            SectionTitle {
                visible: root.notes.items.length > 0
                text: root.cybexos ? I18n.format("What's new in Cybex OS %1", [root.cybexos.after]) : I18n.tr("What's new")
            }
            Rectangle {
                visible: root.notes.items.length > 0
                width: parent.width
                height: notesColumn.implicitHeight + Theme.scaled(24)
                radius: Theme.chipRadius + 3
                color: Theme.cardFill
                border.width: 1
                border.color: Theme.hairlineSoft
                Column {
                    id: notesColumn
                    x: Theme.scaled(14)
                    y: Theme.scaled(12)
                    width: parent.width - Theme.scaled(28)
                    spacing: Theme.scaled(8)
                    // Release notes are prose: at most 72 characters a line,
                    // at the prose line height (docs/updates.md).
                    FontMetrics {
                        id: noteMetrics
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                    }
                    Repeater {
                        model: root.notes.items
                        delegate: Text {
                            required property string modelData
                            width: Math.min(notesColumn.width, noteMetrics.averageCharacterWidth * 72)
                            text: "•  " + modelData
                            color: Theme.textMid
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            lineHeight: Theme.proseLineHeight
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                        }
                    }
                    Text {
                        visible: root.notes.more
                        text: I18n.tr("More changes are listed in the full release notes.")
                        color: Theme.textDim
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        textFormat: Text.PlainText
                    }
                }
            }

            Item { width: 1; height: Theme.scaled(4) }

            Rectangle {
                id: disclosure
                objectName: "updateDetailsToggle"
                signal triggered()
                onTriggered: root.details = !root.details
                width: parent.width
                height: disclosureText.implicitHeight + Theme.scaled(22)
                radius: Theme.chipRadius + 3
                color: "transparent"
                border.width: 1
                border.color: Theme.hairline
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: disclosureText.text
                Accessible.onPressAction: disclosure.triggered()
                Keys.onPressed: event => {
                    if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
                        disclosure.triggered();
                        event.accepted = true;
                    }
                }
                StateLayer {
                    anchors.fill: parent
                    radius: parent.radius
                    hovered: disclosureMouse.containsMouse
                    pressed: disclosureMouse.pressed
                    focused: disclosure.activeFocus
                }
                Sym {
                    id: disclosureGlyph
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.scaled(14)
                    anchors.verticalCenter: parent.verticalCenter
                    name: "list-details"
                    size: Theme.iconMedium
                    color: Theme.textMid
                }
                Text {
                    id: disclosureText
                    anchors.left: disclosureGlyph.right
                    anchors.leftMargin: Theme.scaled(10)
                    anchors.right: chevron.left
                    anchors.rightMargin: Theme.scaled(10)
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.review.background > 0
                        ? I18n.format("%1 background components are also updated", [root.review.background])
                        : I18n.tr("Technical details")
                    color: Theme.textMid
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
                Sym {
                    id: chevron
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(14)
                    anchors.verticalCenter: parent.verticalCenter
                    name: root.details ? "chevron-down" : "chevron-right"
                    size: Theme.iconMedium
                    color: Theme.textDim
                }
                MouseArea {
                    id: disclosureMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: disclosure.triggered()
                }
            }

            TechnicalDetails {
                visible: root.details
                width: parent.width
                service: root.service
            }
        }
    }

    // The decision, on the same column as the review: what stays safe, then
    // Install update with Later beside it. Checking again is a quiet aside
    // on the far side, away from the decision (2026-11-24 review).
    Rectangle {
        id: footer
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: footerColumn.implicitHeight + Theme.scaled(28)
        color: Theme.surfaceMenu

        Rectangle {
            anchors.top: parent.top
            width: parent.width
            height: 1
            color: Theme.hairlineSoft
        }

        Column {
            id: footerColumn
            width: column.width
            x: Math.round((parent.width - width) / 2)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(10)

            Row {
                width: parent.width
                spacing: Theme.scaled(10)
                Sym {
                    id: keepGlyph
                    anchors.verticalCenter: parent.verticalCenter
                    name: "arrow-back-up"
                    size: Theme.iconMedium
                    color: Theme.ok
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - keepGlyph.width - parent.spacing
                    objectName: "updateRequestError"
                    text: root.service.requestFailure !== "" ? root.service.requestFailure
                        : root.firmwareOnly ? I18n.tr("Keep your computer on and follow any instructions for your devices.")
                        : root.service.restartToInstall && root.update
                        ? I18n.tr("The update starts the next time you restart. Your current version is kept; if the update doesn't start properly, your computer returns to it.")
                        : I18n.tr("Your current version is kept. If the update doesn't start properly, your computer returns to it.")
                    color: root.service.requestFailure !== "" ? Theme.redText : Theme.textDim
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
            }

            Item {
                width: parent.width
                height: install.height
                // A forced check, as on the up-to-date page; a newer Cybex OS
                // release then appears above.
                UpdateButton {
                    id: check
                    objectName: "updateCheck"
                    anchors.left: parent.left
                    anchors.leftMargin: -Theme.scaled(12)
                    anchors.verticalCenter: parent.verticalCenter
                    quiet: true
                    glyph: "refresh"
                    text: root.service.busy ? I18n.tr("Checking…") : I18n.tr("Check again")
                    enabled: !root.service.busy && !root.service.requestPending
                    onTriggered: { root.service.refreshStatus(); root.service.check(true); }
                }
                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(10)
                    UpdateButton {
                        id: later
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("Later")
                        onTriggered: root.service.close()
                    }
                    UpdateButton {
                        id: install
                        objectName: "updatePrimary"
                        anchors.verticalCenter: parent.verticalCenter
                        primary: true
                        glyph: "lock"
                        enabled: root.service.actions.apply && !root.service.requestPending
                        text: root.service.requestPending ? I18n.tr("Waiting for authorisation…")
                            : root.update ? I18n.tr("Install update") : I18n.tr("Apply change")
                        onTriggered: root.service.apply()
                    }
                }
            }
        }
    }
}
