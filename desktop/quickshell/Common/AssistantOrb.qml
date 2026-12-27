pragma ComponentBehavior: Bound
import QtQuick

// Still frames of VoiceOrb. The menubar and the titles never run a clock
// or a shader. Size the layout to the glass, leaving its light room outside.
Item {
    id: root

    enum Mode { Ready, Listening, Thinking }
    property int mode: AssistantOrb.Ready

    width: Theme.scaled(27)
    height: width

    Image {
        anchors.centerIn: parent
        width: root.width * 2
        height: width
        mipmap: true
        source: root.mode === AssistantOrb.Listening ? "../assets/ask-listening.png"
            : root.mode === AssistantOrb.Thinking ? "../assets/ask-thinking.png"
            : "../assets/ask-ready.png"
    }
}
