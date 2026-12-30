pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/IslandHelpers.js" as Helpers

// What takes the clock's own line for a moment: the volume and the brightness
// while their keys are pressed, and small news such as headphones that connect
// (IslandEvents.qml). It rolls in from below as the time rolls away above it,
// so nothing gets taller and an open page stays where it is. Which of the two
// goes first is in the one list of IslandHelpers.js.
Item {
    id: root

    required property string screenName
    // There is an open page under it, which keeps the clock at its width.
    property bool tight: false

    readonly property var line: Helpers.winner([
        Osd.active && Island.showsLevels(screenName) ? { kind: "level" } : null,
        IslandEvents.line !== null && Island.showsEvents(screenName) ? IslandEvents.line : null
    ].filter(item => item !== null))
    readonly property bool on: line !== null
    readonly property bool level: on && line.kind === "level"
    readonly property bool news: on && !level
    // 0 the time, 1 the line.
    readonly property real shown: Math.max(levelRoll.value, newsRoll.value)
    readonly property bool moving: levelRoll.moving || newsRoll.moving
    readonly property real travel: height * 0.6
    readonly property real wanted: !on ? 0 : pad * 2 + (level ? levels.implicitWidth : words.wanted)
    readonly property real pad: Theme.px(14)
    // Where a click on it leads.
    readonly property string panel: !on ? "" : line.kind === "charger" ? "battery"
        : level && Osd.kind === "brightness" ? "control" : level && Osd.kind === "player" ? "media" : "audio"

    function turn(steps) {
        levels.turn(steps);
    }

    clip: true

    Spring { id: levelRoll; to: root.level ? 1 : 0; near: 0.002; length: Theme.steady }
    Spring { id: newsRoll; to: root.news ? 1 : 0; near: 0.002; length: Theme.steady }

    OsdLevel {
        id: levels
        objectName: "islandLevel"
        small: true
        railWidth: root.tight ? Math.min(Theme.px(76), Math.max(0, root.width - Theme.px(80))) : Theme.px(152)
        words: !root.tight
        // Without the date the clock is too narrow for more than the number.
        blocks: !root.tight || root.width >= Theme.px(130)
        width: implicitWidth
        height: parent.height
        x: (parent.width - width) / 2 + give
        y: (1 - levelRoll.value) * root.travel
        opacity: levelRoll.value
        visible: opacity > 0
    }

    Row {
        id: words
        objectName: "islandNews"
        // Kept while it rolls away.
        property var told: null
        readonly property string glyph: told?.glyph ?? ""
        readonly property string said: told?.text ?? ""
        readonly property string more: told?.note ?? ""
        readonly property var now: root.news ? root.line : null
        onNowChanged: if (now) told = now
        readonly property real wanted: mark.width + spacing + Math.min(Theme.px(220), Math.ceil(name.implicitWidth))
            + (note.visible ? spacing + note.width : 0)

        spacing: Theme.px(8)
        x: (parent.width - width) / 2
        y: (parent.height - height) / 2 + (1 - newsRoll.value) * root.travel
        opacity: newsRoll.value
        visible: opacity > 0
        Accessible.role: Accessible.StaticText
        Accessible.name: said + " " + more

        Sym {
            id: mark
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(18)
            horizontalAlignment: Text.AlignHCenter
            name: words.glyph
            size: Theme.type(17)
            color: Theme.barTextHi
        }
        Text {
            id: name
            objectName: "islandNewsText"
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(Math.ceil(implicitWidth), Math.max(0, root.width - mark.width - words.spacing
                - (note.visible ? note.width + words.spacing : 0) - Theme.px(12)))
            text: words.said
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            color: Theme.barTextHi
        }
        Text {
            id: note
            visible: text !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: words.more
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            font.features: Theme.tabularNumberFeatures
            color: Theme.barTextDim
        }
    }
}
