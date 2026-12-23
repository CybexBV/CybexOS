import QtQuick
import "../Common"

// What the guide leaves on screen while it steps aside: the mark, where the
// person was, Resume and a close button, on one black pill.
Rectangle {
    id: root
    readonly property var names: ({apps: I18n.tr("Apps"), connect: I18n.tr("Connect"), wallpaper: I18n.tr("Wallpaper"),
        style: I18n.tr("Style"), shortcuts: I18n.tr("Shortcuts")})
    // The steps of the guide's line, which leaves Connect out when there is
    // nothing to connect.
    readonly property var numbered: Welcome.steps.filter(id => id in root.names)
    readonly property int number: root.numbered.indexOf(Welcome.step) + 1
    readonly property string where: Welcome.step === "hello" ? I18n.tr("Hello") : Welcome.step === "finish" ? I18n.tr("Ready")
        : root.number > 0 ? I18n.format("%1, step %2 of %3", [root.names[Welcome.step], root.number, root.numbered.length]) : ""
    width: row.implicitWidth + Kiosk.px(32)
    height: Kiosk.px(60)
    radius: height / 2
    color: Kiosk.card
    border.width: Kiosk.hair
    border.color: Kiosk.line2
    Accessible.role: Accessible.Grouping
    Accessible.name: I18n.tr("Welcome guide")
    Row {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        x: Kiosk.px(22)
        spacing: Kiosk.px(14)
        Image {
            anchors.verticalCenter: parent.verticalCenter
            height: Kiosk.px(20)
            width: height
            source: "../assets/cybexos.svg"
            sourceSize.height: Math.ceil(height * 2)
            fillMode: Image.PreserveAspectFit
        }
        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: Kiosk.px(9)
            KioskText { text: I18n.tr("Welcome guide"); size: 16; font.weight: Font.Bold }
            KioskText { visible: text !== ""; text: root.where; size: 16; tone: "fog" }
        }
        KioskButton {
            anchors.verticalCenter: parent.verticalCenter
            small: true
            kind: "primary"
            text: I18n.tr("Resume")
            onClicked: Welcome.resume()
        }
        KioskChip {
            anchors.verticalCenter: parent.verticalCenter
            icon: "close"
            Accessible.name: I18n.tr("Close welcome guide")
            onClicked: Welcome.dismiss()
        }
    }
}
