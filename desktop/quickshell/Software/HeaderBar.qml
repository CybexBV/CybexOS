pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"
import "../Settings" as SettingsUi

// Back, search and the three tabs. A dot covers both kinds of updates
// without counting bundled apps as independent install decisions.
Rectangle {
    id: root

    readonly property bool updating: Software.view === "updates"
    readonly property bool backShown: Software.canGoBack || Updates.whatsNew !== null
    readonly property alias field: input
    readonly property var tabs: [
        { id: "explore", glyph: "layout-grid", label: I18n.tr("Explore") },
        { id: "installed", glyph: "stack-2", label: I18n.tr("Installed") },
        { id: "updates", glyph: "circle-arrow-up", label: I18n.tr("Updates") }
    ]

    // When the search's minimum width, the tabs and the buttons no longer fit
    // side by side, the search folds to an icon button. Activating it, typing,
    // / or Ctrl+F opens the field over the tabs; Escape or leaving the field
    // folds it again. The query stays, and with it the results.
    readonly property real searchMinimum: Theme.scaled(180)
    // A folded field leaves the middle free for the tabs. On a
    // narrow window the search stays beside Back to balance the right side.
    readonly property bool roomy: Island.styled && width >= Theme.scaled(780, Theme.typeScale)
    readonly property bool searchFolded: Island.styled || back.x + back.width + Theme.scaled(10)
        + searchMinimum + Theme.scaled(12) > tabTrack.x
    property bool searchOpen: false
    onUpdatingChanged: if (updating) searchOpen = false
    readonly property bool searchCovering: searchFolded && searchOpen
    readonly property bool fieldShown: !searchFolded || searchOpen

    function openSearch() {
        searchOpen = true;
        input.forceActiveFocus();
    }

    // SoftwareView reports every press in the window: one outside the open
    // field folds it, as leaving it by keyboard does.
    function pressedAt(scenePoint) {
        if (!searchCovering)
            return;
        const local = search.mapFromItem(null, scenePoint.x, scenePoint.y);
        if (local.x < 0 || local.y < 0 || local.x > search.width || local.y > search.height)
            searchOpen = false;
    }

    function focusSearch(text) {
        openSearch();
        if (text) {
            input.insert(input.cursorPosition, text);
            Software.search(input.text);
        }
    }

    implicitHeight: Theme.scaled(roomy ? 60 : 58)
    color: Island.styled ? "transparent" : Theme.surfaceStrong

    // Behind the controls so tabs, search and buttons keep their presses.
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.SizeAllCursor
        onPressed: (root.QsWindow.window as FloatingWindow).startSystemMove()
    }

    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: Theme.hairlineSoft
    }

    Rectangle {
        anchors.centerIn: back
        width: Theme.scaled(30)
        height: width
        radius: Theme.chipRadius
        color: Theme.dark ? "transparent" : "#161618"
        visible: !root.backShown
        Image {
            anchors.fill: parent
            source: "../assets/cybexos.svg"
            fillMode: Image.PreserveAspectFit
        }
    }

    SoftwareButton {
        id: back
        objectName: Updates.whatsNew ? "updateBack" : "softwareBack"
        x: Theme.scaled(14)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(34)
        height: Theme.scaled(34)
        quiet: true
        glyph: "chevron-left"
        opacity: root.backShown ? 1 : 0
        enabled: root.backShown
        accessibleName: I18n.tr("Back")
        onTriggered: Updates.whatsNew ? Updates.closeWhatsNew() : Software.back()
    }

    Text {
        anchors.left: back.right
        anchors.leftMargin: Theme.scaled(6)
        anchors.verticalCenter: parent.verticalCenter
        visible: root.roomy && !root.searchCovering && !root.backShown
        width: Math.max(0, tabTrack.x - x - Theme.controlSpacing)
        text: I18n.tr("Software")
        elide: Text.ElideRight
        color: Theme.textHi
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.title
        font.weight: Theme.weightBold
    }

    Rectangle {
        id: search
        objectName: "softwareSearchBox"
        readonly property real startX: back.x + back.width + Theme.scaled(10)
        readonly property real endX: (history.visible ? history.x : refresh.x) - Theme.scaled(6)
        x: root.roomy && !root.fieldShown ? endX - width : startX
        anchors.verticalCenter: parent.verticalCenter
        // Over the tabs it reaches the refresh button.
        width: !root.searchFolded
            ? Math.min(Theme.scaled(290), Math.max(root.searchMinimum, (root.width - tabTrack.width) / 2 - Theme.scaled(70)))
            : root.searchOpen ? Math.max(0, endX - startX) : Theme.scaled(36)
        height: Theme.scaled(34)
        z: root.searchCovering ? 1 : 0
        radius: Island.styled ? Theme.scaled(12) : Theme.chipRadius + 1
        color: Island.styled && !root.fieldShown ? "transparent" : Theme.chip
        // The field shows focus after a click too (a text field keeps its
        // ring, docs/shell-states.md); the folded button shows the keyboard
        // ring only.
        border.width: input.activeFocus ? Theme.focusRingWidth : Theme.focusWidth(activeFocus) || (Island.styled && !root.fieldShown ? 0 : 1)
        border.color: input.activeFocus || Theme.focusWidth(activeFocus) > 0 ? Theme.focusRing : Theme.hairlineSoft
        activeFocusOnTab: !root.fieldShown
        Accessible.role: root.fieldShown ? Accessible.Grouping : Accessible.Button
        Accessible.name: I18n.tr("Search apps and packages")
        Accessible.onPressAction: root.openSearch()
        Keys.onPressed: event => {
            if (!root.fieldShown && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space)) {
                root.openSearch();
                event.accepted = true;
            }
        }

        Behavior on width {
            enabled: root.searchFolded && !root.roomy && !Theme.reducedMotion
            NumberAnimation {
                duration: Theme.chipFadeDuration
                easing.type: Easing.OutCubic
            }
        }

        StateLayer {
            anchors.fill: parent
            radius: parent.radius
            visible: !root.fieldShown
            hovered: foldedMouse.containsMouse
            pressed: foldedMouse.pressed
            tint: Theme.textHi
            pressPoint: Qt.point(foldedMouse.mouseX, foldedMouse.mouseY)
        }
        MouseArea {
            id: foldedMouse
            anchors.fill: parent
            enabled: !root.fieldShown
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.openSearch()
        }

        Sym {
            id: glass
            x: root.fieldShown ? Theme.scaled(10) : (parent.width - width) / 2
            anchors.verticalCenter: parent.verticalCenter
            name: "search"
            size: Theme.iconMedium
            color: Theme.textDim
        }
        TextInput {
            id: input
            objectName: "softwareSearch"
            visible: root.fieldShown
            anchors.left: glass.right
            anchors.leftMargin: Theme.scaled(8)
            anchors.right: clear.visible ? clear.left : parent.right
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            text: Software.query
            color: Theme.textHi
            selectionColor: Theme.accentAlpha(0.4)
            selectedTextColor: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            clip: true
            maximumLength: 200
            activeFocusOnTab: true
            Accessible.role: Accessible.EditableText
            Accessible.name: I18n.tr("Search apps and packages")
            onTextEdited: Software.search(text)
            onActiveFocusChanged: {
                if (!activeFocus)
                    root.searchOpen = false;
            }
            Keys.onDownPressed: event => { event.accepted = false; }
            // Folded, Escape first folds the field back over the tabs and
            // returns focus to the search button; with a query it also goes
            // on to leave the search, as it does unfolded.
            Keys.onEscapePressed: event => {
                const folding = root.searchCovering;
                if (folding) {
                    root.searchOpen = false;
                    search.forceActiveFocus();
                }
                event.accepted = folding && input.text === "";
            }
            Text {
                anchors.fill: parent
                visible: input.text === ""
                verticalAlignment: Text.AlignVCenter
                text: I18n.tr("Search apps")
                color: Theme.textFaint
                font: input.font
                elide: Text.ElideRight
            }
        }
        Sym {
            id: clear
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            visible: root.fieldShown && input.text !== ""
            name: "x"
            size: Theme.iconSmall
            color: clearMouse.containsMouse ? Theme.textHi : Theme.textDim
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Clear search")
            MouseArea {
                id: clearMouse
                anchors.fill: parent
                anchors.margins: -Theme.scaled(6)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    Software.search("");
                    input.forceActiveFocus();
                }
            }
        }
    }

    Rectangle {
        id: tabTrack
        anchors.centerIn: parent
        // Covered by the open search, and out of the Tab order meanwhile.
        visible: !root.searchCovering
        width: tabRow.implicitWidth + Theme.scaled(6)
        height: Theme.scaled(36)
        radius: Theme.chipRadius + 2
        color: Island.styled ? "transparent" : Theme.chip
        border.width: Island.styled ? 0 : 1
        border.color: Theme.hairlineSoft
        Accessible.role: Accessible.PageTabList

        Row {
            id: tabRow
            anchors.centerIn: parent
            spacing: Theme.scaled(2)
            Repeater {
                id: tabRepeater
                model: root.tabs
                delegate: Rectangle {
                    id: tab
                    required property var modelData
                    required property int index
                    readonly property bool selected: Software.tab === modelData.id
                    readonly property bool dot: modelData.id === "updates" && Software.updatesPending
                    objectName: "softwareTab-" + modelData.id
                    readonly property real padding: Theme.scaled(root.roomy || !Island.styled ? 30 : 14) + (dot ? Theme.scaled(13) : 0)
                    readonly property real symbol: root.roomy ? Theme.iconMedium + Theme.scaled(7) : 0
                    // Leave room for the actions on both sides at any text scale.
                    readonly property real available: 2 * (root.roomy ? search.endX - Theme.scaled(42)
                        : search.endX) - root.width - Theme.scaled(10)
                    readonly property real wanted: label.implicitWidth + padding + symbol
                    width: Island.styled ? Math.min(wanted, Math.max(Theme.scaled(36), available / 3)) : wanted
                    height: Theme.scaled(Island.styled ? 34 : 30)
                    // Concentric with the track it sits 3 px inside.
                    radius: Island.styled ? Theme.scaled(13) : Theme.concentricRadius(tabTrack.radius, (tabTrack.height - height) / 2)
                    color: selected ? (Island.styled ? Island.appTint : Theme.segmentSelected) : tabMouse.containsMouse ? Theme.hoverFill : "transparent"
                    // The keyboard ring replaces the selected segment's edge.
                    border.width: Theme.focusWidth(tab.activeFocus) || (selected && !Island.styled ? 1 : 0)
                    border.color: Theme.focusWidth(tab.activeFocus) > 0 ? Theme.focusRing : Theme.stroke
                    activeFocusOnTab: selected
                    Accessible.role: Accessible.PageTab
                    Accessible.name: tab.dot ? I18n.tr("Updates need attention") : tab.modelData.label
                    Accessible.selected: tab.selected
                    Accessible.onPressAction: Software.selectTab(tab.modelData.id)
                    Keys.onPressed: event => {
                        const step = event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1 : 0;
                        if (step !== 0 && !(event.modifiers & Qt.AltModifier)) {
                            const next = root.tabs[Math.max(0, Math.min(root.tabs.length - 1, tab.index + step))];
                            Software.selectTab(next.id);
                            Qt.callLater(() => {
                                const item = tabRepeater.itemAt(root.tabs.indexOf(next));
                                if (item)
                                    item.forceActiveFocus();
                            });
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                            Software.selectTab(tab.modelData.id);
                            event.accepted = true;
                        }
                    }
                    Row {
                        anchors.centerIn: parent
                        spacing: Theme.scaled(7)
                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.roomy
                            name: tab.modelData.glyph
                            size: Theme.iconMedium
                            color: label.color
                        }
                        Text {
                            id: label
                            width: Math.min(implicitWidth, Math.max(0, tab.width - tab.padding - tab.symbol))
                            elide: Text.ElideRight
                            anchors.verticalCenter: parent.verticalCenter
                            text: tab.modelData.label
                            color: tab.selected ? (Island.styled ? Island.appInk : Theme.textHi) : Theme.textMid
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.navigation
                            font.weight: tab.selected ? Theme.weightSemibold : Theme.weightMedium
                            textFormat: Text.PlainText
                        }
                        Rectangle {
                            objectName: "softwareUpdatesBadge"
                            anchors.verticalCenter: parent.verticalCenter
                            visible: tab.dot
                            width: Theme.scaled(6)
                            height: width
                            radius: width / 2
                            color: Island.appAccent
                        }
                    }
                    MouseArea {
                        id: tabMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Software.selectTab(tab.modelData.id)
                    }
                }
            }
        }
    }

    SettingsUi.SettingsAction {
        id: history
        objectName: "updateHistory"
        anchors.right: refresh.left
        anchors.rightMargin: Theme.scaled(6)
        anchors.verticalCenter: parent.verticalCenter
        visible: root.updating
        compact: true
        glyph: "history"
        text: I18n.tr("Update history")
        onTriggered: Updates.openRecoveryPoints()
    }

    SoftwareButton {
        id: refresh
        objectName: root.updating ? "updateSettings" : "softwareRefresh"
        anchors.right: closeAction.left
        anchors.rightMargin: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(34)
        height: Theme.scaled(34)
        quiet: !Island.styled
        flat: Island.styled
        busy: !root.updating && Software.loading
        glyph: root.updating ? (Island.styled ? "adjustments-horizontal" : "settings") : "refresh"
        enabled: root.updating || !Software.loading
        accessibleName: root.updating ? I18n.tr("Update settings") : I18n.tr("Refresh")
        onTriggered: {
            if (root.updating) Updates.sheet = "settings";
            else Software.refresh();
        }
    }

    Rectangle {
        visible: Island.styled
        width: 1
        height: Theme.iconMedium
        anchors.verticalCenter: parent.verticalCenter
        x: refresh.x + refresh.width + Theme.scaled(4)
        color: Theme.hairline
    }

    // Closing never interrupts a change in flight; the worker owns it.
    SettingsUi.SettingsAction {
        id: closeAction
        objectName: "softwareClose"
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(10)
        anchors.verticalCenter: parent.verticalCenter
        compact: true
        glyph: "close"
        text: I18n.tr("Close")
        onTriggered: Software.close()
    }
}
