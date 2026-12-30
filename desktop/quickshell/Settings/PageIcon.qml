import QtQuick
import "../Common"

// Keep each destination recognisable in the sidebar and in search results.
// White outlines on the darker end of each colour, even in a light theme.
Rectangle {
    id: tile
    required property string pageId
    required property string glyph
    property bool outlineOnly: false
    property color outlineInk: Theme.textMid
    readonly property color ink: ({
        home: "#627389", appearance: "#7846d9", wallpaper: "#0c876e",
        bar: "#3764cb", workspaces: "#7851bd", notifications: "#d33953",
        plugins: "#67788e", displays: "#286dd7", sound: "#d84b27", network: "#1178ce",
        touchpad: "#687a93", keyboard: "#625dc1", power: "#16864b",
        security: "#0d8185", accounts: "#306cbd", assistant: "#874fc5",
        applications: "#3169d7", region: "#08848f", backup: "#b86b12"
    })[pageId] || "#627389"

    implicitWidth: Theme.scaled(20, Theme.typeScale)
    implicitHeight: width
    radius: Math.round(width * 0.28)
    color: "transparent"
    gradient: outlineOnly ? null : tileGradient
    Gradient {
        id: tileGradient
        GradientStop { position: 0; color: Settings.highContrast ? Theme.textHi : Qt.lighter(tile.ink, 1.16) }
        GradientStop { position: 1; color: Settings.highContrast ? Theme.textHi : tile.ink }
    }
    border.width: outlineOnly ? 0 : 1
    border.color: Theme.hairlineSoft
    Sym {
        anchors.centerIn: parent
        size: tile.outlineOnly ? tile.width : Math.round(tile.width * 0.72)
        name: tile.glyph
        color: tile.outlineOnly ? tile.outlineInk : Settings.highContrast ? Theme.background : "white"
    }
}
