import QtQuick
import "../Common"

// The installer's X at the right of Hello and Ready ("start": its red arm
// lit, "done": all of it), over the whole canvas, with the shade the
// installer lays under the words, the line and the top bar
// (installer/kiosk/src/art.rs, shade()). The other steps have none.
Item {
    id: root
    property string name: "start"
    Accessible.ignored: true
    Image {
        anchors.fill: parent
        source: "../assets/x-" + root.name + ".webp"
        asynchronous: true
        smooth: true
        mipmap: true
        opacity: status === Image.Ready ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.panelFadeDuration } }
    }
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0; color: "#99000000" }
            GradientStop { position: 0.17; color: "#00000000" }
            GradientStop { position: 0.83; color: "#00000000" }
            GradientStop { position: 0.89; color: "#33000000" }
            GradientStop { position: 0.905; color: "#ab000000" }
            GradientStop { position: 1; color: "#de000000" }
        }
    }
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#ff000000" }
            GradientStop { position: 0.1; color: "#ff000000" }
            GradientStop { position: 0.3; color: "#00000000" }
        }
    }
    // Beside a wider screen's canvas the picture fades into the black.
    Rectangle {
        visible: Kiosk.margin > Kiosk.px(10)
        anchors.right: parent.right
        width: Kiosk.px(60)
        height: parent.height
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#00000000" }
            GradientStop { position: 1; color: "#ff000000" }
        }
    }
}
