import QtQuick
import QtQuick.Effects
import Quickshell.Hyprland
import Quickshell.Widgets
import "../Common"
import "../Common/OverviewHelpers.js" as OverviewHelpers
import "../Common/WindowCommands.js" as WindowCommands

// A window in the overview: a large picture that follows it, with its app and
// title below. It glides from the window's real place as the overview opens,
// and back onto it when it is chosen.
Item {
    id: root

    required property string modelData
    required property int index
    // The overview (OverviewView.qml), and where its previews are laid out.
    required property var view
    required property Item area

    readonly property string address: modelData
    readonly property var toplevel: view.toplevelByAddress[address] ?? null
    readonly property var info: view.windowFor(address)
    readonly property bool minimized: info !== null && info.minimized
    readonly property var card: view.preview.cards[index] ?? null
    readonly property bool chosen: view.selected === address
    readonly property bool dragged: view.dragAddress === address
    readonly property bool launching: view.launchAddress === address
    // Where the window really is, in the overview's coordinates.
    readonly property var target: OverviewHelpers.screenRect(info, view.output)
    readonly property bool entering: target !== null && !view.searching
        && view.awayProgress > 0 && info !== null && info.workspaceId === view.openedWorkspaceId
    readonly property real progress: launching ? view.launchProgress : entering ? view.awayProgress : 0
    readonly property var motion: OverviewHelpers.glide(card ? {
        x: area.x + card.x, y: area.y + card.y, width: card.width, height: card.height } : null, target, progress)
    readonly property int captionHeight: view.captionHeight

    visible: card !== null
    x: card ? card.x : 0
    y: card ? card.y : 0
    z: launching ? 10 : chosen ? 2 : 1
    width: card ? card.width : 0
    height: card ? card.height + captionHeight : 0
    // A preview sitting on its own window stays solid; the rest arrive and
    // leave with the overview.
    opacity: (launching || (entering && picture.hasContent) ? 1 : view.presence) * (dragged ? 0.35 : 1)
    objectName: "preview-" + address

    Accessible.role: Accessible.Button
    Accessible.name: I18n.format("%1, workspace %2", [
        info ? info.title || info.appClass : I18n.tr("Window"), info ? info.workspaceName : ""])
    Accessible.onPressAction: view.activateWindow(address)

    Item {
        id: frame

        width: root.width
        height: root.card ? root.card.height : 0
        // Scale about the top-left, then move: the frame lands exactly on
        // `target` at progress 1 (OverviewHelpers.glide).
        transform: [
            Scale {
                xScale: root.motion.xScale
                yScale: root.motion.yScale
            },
            Translate {
                x: root.motion.x
                y: root.motion.y
            }
        ]

        // Without a picture it would show through.
        RectangularShadow {
            visible: picture.hasContent
            anchors.fill: parent
            anchors.topMargin: Theme.scaled(16)
            anchors.leftMargin: Theme.scaled(8)
            anchors.rightMargin: anchors.leftMargin
            radius: picture.radius
            blur: Theme.scaled(34)
            color: Qt.rgba(0, 0, 0, (Theme.dark ? 0.6 : 0.46) * (1 - root.progress))
        }

        WindowPicture {
            id: picture
            anchors.fill: parent
            // As round as the window it glides from and to, at any size.
            radius: Theme.panelRadius / root.motion.xScale
            zoom: root.progress > 0 && root.target ? root.target.width / Math.max(1, root.width) : 1
            ground: Theme.controlTile
            toplevel: root.minimized ? null : root.toplevel
            // The closing fade and the glide show the last frame.
            live: (Overview.open || Overview.swiping) && !root.minimized
            icon: root.view.iconFor(root.info ? root.info.appClass : "")
            iconSize: Theme.scaled(56)
        }

        Rectangle {
            anchors.fill: parent
            radius: picture.radius
            color: "transparent"
            opacity: 1 - root.progress
            border.width: 1
            border.color: Theme.stroke
        }

        Rectangle {
            readonly property real edge: 2.5

            anchors.fill: parent
            anchors.margins: -edge
            visible: root.chosen && root.progress === 0
            radius: picture.radius + edge
            color: "transparent"
            border.width: edge
            border.color: Theme.selectedMark
        }
    }

    // The app and the window's title under the preview.
    Row {
        id: caption

        anchors.horizontalCenter: parent.horizontalCenter
        y: frame.height + Theme.scaled(8)
        width: Math.min(implicitWidth, root.width)
        spacing: Theme.scaled(7)
        opacity: 1 - root.progress

        IconImage {
            id: mark
            anchors.verticalCenter: parent.verticalCenter
            implicitSize: Theme.scaled(20)
            source: root.view.iconFor(root.info ? root.info.appClass : "")
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Math.max(0, root.width - mark.width - caption.spacing
                - (note.visible ? note.implicitWidth + caption.spacing : 0)))
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: root.info ? root.info.title || root.view.appNameFor(root.info.appClass) : ""
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
        }

        // What its picture can't say: that it is put away, and which
        // workspace a window that was searched for is on.
        Text {
            id: note
            anchors.verticalCenter: parent.verticalCenter
            visible: text !== ""
            text: !root.info ? "" : [root.minimized ? I18n.tr("Minimized") : "",
                root.view.searching ? root.info.workspaceName : ""].filter(part => part !== "").join(" · ")
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.features: Theme.tabularNumberFeatures
            color: Theme.textMid
        }
    }

    MouseArea {
        property point pressAt: Qt.point(0, 0)
        // Set once a press turns into a drag, so the click that ends it does
        // not also focus.
        property bool dragging: false

        anchors.fill: parent
        enabled: Overview.open
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        hoverEnabled: true
        preventStealing: true
        cursorShape: root.dragged ? Qt.ClosedHandCursor : Qt.PointingHandCursor
        onEntered: {
            if (root.view.dragAddress === "") {
                root.view.selectedTileIndex = -1;
                root.view.selected = root.address;
            }
        }
        onPressed: mouse => {
            if (mouse.button === Qt.MiddleButton) {
                const cmd = WindowCommands.closeWindow(root.address);
                if (cmd !== "")
                    Hyprland.dispatch(cmd);
                return;
            }
            pressAt = Qt.point(mouse.x, mouse.y);
            dragging = false;
        }
        onPositionChanged: mouse => {
            if (!pressed)
                return;
            const point = mapToItem(root.view, mouse.x, mouse.y);
            if (!dragging && Math.hypot(mouse.x - pressAt.x, mouse.y - pressAt.y) > Theme.scaled(8)) {
                dragging = true;
                root.view.beginDrag(root.address, point);
            } else if (dragging) {
                root.view.dragPoint = point;
            }
        }
        onReleased: {
            if (dragging)
                root.view.finishDrag();
        }
        onCanceled: {
            if (dragging)
                root.view.dragAddress = "";
            dragging = false;
        }
        onClicked: {
            if (!dragging)
                root.view.activateWindow(root.address);
        }
    }

    WindowControls {
        id: controls

        // What a control did leaves the keys with the search field.
        function done() {
            root.view.takeKeys();
        }

        visible: root.chosen && !root.dragged && root.progress === 0 && Overview.open
            && root.width > width + Theme.scaled(16) && frame.height > height + Theme.scaled(16)
        anchors.right: frame.right
        anchors.top: frame.top
        anchors.margins: Theme.scaled(8)
        away: root.minimized
        canMinimize: DesktopWorkspaces.canMinimize(root.address)
        onMinimize: { root.view.minimizeSelected(); done(); }
        onMaximize: { root.view.maximizeSelected(); done(); }
        onClose: { root.view.closeSelected(); done(); }
    }
}
